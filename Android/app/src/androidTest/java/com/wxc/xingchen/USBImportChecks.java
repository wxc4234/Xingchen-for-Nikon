package com.wxc.xingchen;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.PointF;
import android.mtp.MtpConstants;
import android.mtp.MtpObjectInfo;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.function.IntFunction;
import java.io.*;
import java.nio.file.Files;
import java.util.function.Consumer;
import static com.wxc.xingchen.QualityCheck.check;

final class USBImportChecks {
    private static void catalog() throws IOException {
        IntFunction<MtpObjectInfo> info=handle->new MtpObjectInfo.Builder()
            .setObjectHandle(handle).setStorageId(4).setCompressedSize(handle<3 ? 0 : 2048)
            .setFormat(handle<3 ? MtpConstants.FORMAT_ASSOCIATION : MtpConstants.FORMAT_EXIF_JPEG)
            .setParent(handle==2 ? 1 : handle==3 ? 2 : 0)
            .setDateCreated(1000L*handle)
            .setName(handle==1 ? "DCIM" : handle==2 ? "100NIKON" : handle+".JPG").build();
        for(int mode=0;mode<3;mode++) {
            final int layout=mode;
            List<Integer> calls=new ArrayList<>();
            List<CableImport.Entry> found=CableImport.catalog(new int[]{4},(storage,parent)->{
                check(storage==4 && !calls.contains(parent),"no directory traversal loop");
                calls.add(parent);
                if(parent==0 && layout==0) return new int[]{1,2,3,4,4};
                if(parent==0 && layout==1) return null;
                if(parent==1) return new int[]{2};
                if(parent==2) return new int[]{1,3,3};
                return new int[]{1,4};
            },info,()->false,count->{});
            check(found.size()==2 && found.get(0).handle==4 && found.get(1).handle==3,"mixed root and nested photos");
            check(calls.equals(layout==0 ? Arrays.asList(0) : layout==1 ? Arrays.asList(0,-1,1,2) :
                Arrays.asList(0,1,2)),"flat, explicit root and DCIM enumeration");
        }
        try {
            CableImport.catalog(new int[]{4},(storage,parent)->new int[]{1},info,()->true,count->{});
            throw new AssertionError("directory cancellation");
        } catch(InterruptedIOException expected) {}
    }

    static void run(Context ctx,Consumer<String> log) throws Exception {
        catalog();
        log.accept("Flat, root-only, nested, repeated and cyclic MTP entries verified");
        try(TemporaryLibrary sandbox=new TemporaryLibrary(ctx)) {
            Library lib=sandbox.library;
            check(CableImport.supported("X.NEF") && CableImport.supported("X.MOV") &&
                !CableImport.supported("X.XMP"),"format support");
            File tmp=new File(lib.inbox,"sample.tmp");
            try(InputStream stream=ctx.getAssets().open("Portrait.jpg")) {Files.copy(stream,tmp.toPath());}
            CableImport.Entry valid=new CableImport.Entry(1,4,"DSC_7.JPG",tmp.length(),1);
            CableImport.Entry invalid=new CableImport.Entry(2,4,"DSC_8.JPG",tmp.length()+1,1);
            try {CableImport.accept(tmp,invalid,lib,()->false);throw new AssertionError("truncated input");}
            catch(IOException expected) {check(lib.all().isEmpty(),"no incomplete record");}
            try {CableImport.accept(tmp,valid,lib,()->true);throw new AssertionError("canceled");}
            catch(InterruptedIOException expected) {check(lib.all().isEmpty(),"cancel no changes");}
            check(CableImport.accept(tmp,valid,lib,()->false),"new photo");
            Shot photo=lib.all().get(0);
            check(photo.file.length()==valid.size && photo.thumb.length()>0,"photo and thumbnail");
            Files.copy(photo.file.toPath(),tmp.toPath());
            check(!CableImport.accept(tmp,valid,lib,()->false) && lib.all().size()==1,"duplicate photo");
            photo.stars=4;
            photo.liked=true;
            photo.edit.turns=1;
            photo.edit.knobs[0]=26;
            photo.edit.text="保留签名";
            lib.save(photo);
            Files.write(photo.file.toPath(),new byte[]{1,2,3});
            check(CableImport.accept(tmp,valid,lib,()->false),"repair a truncated original");
            check(photo.file.length()==valid.size && lib.all().size()==1,"repair does not add a second photo");
            Files.deleteIfExists(tmp.toPath());
            Files.delete(photo.file.toPath());
            Library reopened=new Library(sandbox);
            reopened.load();
            try(InputStream stream=ctx.getAssets().open("Portrait.jpg")) {
                Shot restored=reopened.receive(stream,"copied.jpg",-1,"camera-key");
                check(photo.id.equals(restored.id) && "camera-key".equals(restored.remote) &&
                    restored.stars==4 && restored.liked && restored.edit.turns==1 &&
                    restored.edit.knobs[0]==26 && "保留签名".equals(restored.edit.text),"keep photo edits after relaunch");
                check(restored.file.length()==valid.size && restored.thumb.isFile(),"recovered original");
            }
            Library verification=new Library(sandbox);
            verification.load();
            check(verification.all().size()==1 && verification.remote("camera-key").stars==4,"restored record persisted");
            log.accept("Truncated and missing copies repaired; crop, exposure, signature, rating and favorite retained");
            File source=new File(ctx.getExternalFilesDir("fixtures"),"Clip.mp4");
            if(source.exists()) {
                Files.copy(source.toPath(),tmp.toPath());
                CableImport.Entry clip=new CableImport.Entry(9,4,"X.mp4",tmp.length(),1);
                check(CableImport.accept(tmp,clip,lib,()->false),"video accepted");
                check(lib.movies.all().get(0).file.length()==source.length(),"video length");
                log.accept("Video from a temporary USB stream, original length verified");
            }
            File raw=new File(ctx.getExternalFilesDir("fixtures"),"DSC_0060_DX_Lossless.NEF");
            if(raw.isFile()) rawRoundTrip(raw,log,ctx);
            else log.accept("NEF fixture unavailable");
            log.accept("USB import validation, cancellation, metadata, thumbnail, duplicate and truncation passed");
        }
    }

    // 从机身下载完成的临时文件开始，模拟器不模拟 MTP 硬件。
    private static void rawRoundTrip(File raw, Consumer<String> log, Context ctx) throws Exception {
        try (TemporaryLibrary source=new TemporaryLibrary(ctx);
             TemporaryLibrary restored=new TemporaryLibrary(ctx)) {
            File tmp=new File(source.library.inbox,"camera.tmp");
            Files.copy(raw.toPath(),tmp.toPath());
            CableImport.Entry original=new CableImport.Entry(100,4,raw.getName(),raw.length(),1);
            check(CableImport.accept(tmp,original,source.library,()->false),"USB NEF");
            Shot photo=source.library.all().get(0);
            check(photo.raw && !photo.archived && photo.width==5568,"native RAW");
            Edit edit=photo.edit;
            edit.raw[0]=26;
            edit.smart=new SmartLook("暖调",false,75,true,false,
                new double[]{1,4,5},new double[3],new double[3],1.08);
            edit.turns=1;
            edit.vertical=16;
            edit.horizontal=-9;
            edit.pro=new ProColor();
            edit.pro.values[4]=-24;
            edit.pro.values[25]=7;
            edit.pro.values[39]=20;
            Films films=new Films(source);
            Engine engine=new Engine(films);
            Bitmap before=engine.export(photo,edit,810);
            edit.local=new LocalEdits();
            LocalEdits.Layer radial=new LocalEdits.Layer(LocalEdits.RADIAL);
            radial.ev=63;
            edit.local.layers.add(radial);
            LocalEdits.Layer brush=new LocalEdits.Layer(LocalEdits.BRUSH);
            brush.ev=-52;
            LocalEdits.Stroke stroke=new LocalEdits.Stroke(false,160);
            stroke.points.add(new PointF(.5f,.32f));
            stroke.points.add(new PointF(.83f,.38f));
            brush.strokes.add(stroke);
            edit.local.layers.add(brush);
            edit.local.fixes.add(new LocalEdits.Fix(.2f,.2f,.26f,.2f,24));
            Bitmap after=engine.export(photo,edit,810);
            check(!before.sameAs(after),"NEF local plus smart and pro");
            before.recycle();
            after.recycle();
            source.library.save(photo);
            File backup=new File(source.getCacheDir(),"raw.starbackup");
            try (OutputStream out=new BufferedOutputStream(new FileOutputStream(backup))) {
                new LibraryArchive(source.library,films,source.getSharedPreferences("star",0),()->false,s->{}).write(out);
            }
            Films target=new Films(restored);
            try (InputStream input=new BufferedInputStream(new FileInputStream(backup))) {
                new LibraryArchive(restored.library,target,restored.getSharedPreferences("star",0),()->false,s->{}).restore(input);
            }
            Library reopened=new Library(restored);
            reopened.load();
            Shot value=reopened.get(photo.id);
            check(value!=null && value.file.length()==raw.length() && value.edit.previewKey().equals(edit.previewKey()),"restored RAW recipe");
            check(java.util.Arrays.equals(Files.readAllBytes(raw.toPath()),Files.readAllBytes(value.file.toPath())),"source unchanged");
            File jpg=new File(restored.getCacheDir(),"full.jpg");
            Bitmap full=new Engine(target).export(value,value.edit,0);
            try (OutputStream out=new BufferedOutputStream(new FileOutputStream(jpg))) {
                check(full.compress(Bitmap.CompressFormat.JPEG,96,out),"JPEG");
            } finally { full.recycle(); }
            BitmapFactory.Options opt=new BitmapFactory.Options();
            opt.inJustDecodeBounds=true;
            BitmapFactory.decodeFile(jpg.getPath(),opt);
            check(opt.outWidth==3712 && opt.outHeight==5568,"full rotated RAW export");
            log.accept("NEF USB staging, edited archive restore, original unchanged, rotated JPEG "+opt.outWidth+"x"+opt.outHeight);
        }
    }
}

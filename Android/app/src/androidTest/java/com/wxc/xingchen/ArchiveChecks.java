package com.wxc.xingchen;

import android.content.*;
import android.graphics.Bitmap;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;
import java.util.function.Consumer;
import static com.wxc.xingchen.QualityCheck.check;

final class ArchiveChecks {
    private static final String CUBE="LUT_3D_SIZE 2\n0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n";

    static void run(Context ctx,Consumer<String> log) throws Exception {
        try(TemporaryLibrary original=new TemporaryLibrary(ctx);
            TemporaryLibrary restored=new TemporaryLibrary(ctx);
            TemporaryLibrary damaged=new TemporaryLibrary(ctx)) {
            Library source=original.library, dest=restored.library, bad=damaged.library;
            Films films=new Films(original), target=new Films(restored);
            String key=films.install("自测.cube",new ByteArrayInputStream(CUBE.getBytes(StandardCharsets.UTF_8)));
            target.install("自测.cube",new ByteArrayInputStream(CUBE.replace("0 0 0","0.1 0 0").getBytes(StandardCharsets.UTF_8)));
            SharedPreferences before=original.getSharedPreferences("star",0);
            SharedPreferences after=restored.getSharedPreferences("star",0);
            SmartLook look=new SmartLook("日落",true,63,true,false,new double[]{1,4,8},new double[3],new double[3],1);
            new SmartShelf(before).save(look,look.name,null);
            Shot p=source.sample(1);
            p.stars=5;p.liked=true;p.group="测试相簿";
            p.edit.smart=look;p.edit.pro=new ProColor();p.edit.pro.values[3]=12;p.edit.vertical=20;
            p.edit.film=key;p.edit.local=new LocalEdits();
            LocalEdits.Layer layer=new LocalEdits.Layer(LocalEdits.RADIAL);
            layer.ev=42;layer.radius=70;
            p.edit.local.layers.add(layer);
            p.edit.local.fixes.add(new LocalEdits.Fix(.25f,.32f,.6f,.1f,16));
            source.save(p);
            Edit preset=new Edit();
            preset.paste(p.edit,true,false);
            before.edit().putString("look-秋日",preset.json().toString()).putString("unrelated","must-not-be-in-archive").commit();
            File movie=new File(ctx.getExternalFilesDir("fixtures"),"Clip.mp4");
            if(movie.exists()) try(InputStream file=new FileInputStream(movie)) {
                source.movies.receive(file,"Clip.mp4","",()->false);
            }
            ByteArrayOutputStream archive=new ByteArrayOutputStream();
            new LibraryArchive(source,films,before,()->false,s->{}).write(archive);
            byte[] data=archive.toByteArray();
            check(!new String(data,StandardCharsets.ISO_8859_1).contains("must-not-be-in-archive"),"non-library settings excluded");
            LibraryArchive good=new LibraryArchive(dest,target,after,()->false,s->{});
            log.accept(good.restore(new ByteArrayInputStream(data)));
            Library reopened=new Library(restored);
            reopened.load();
            Shot value=reopened.get(p.id);
            check(value!=null && value.liked && value.stars==5 && value.group.equals(p.group),"ratings and album");
            check(Arrays.equals(Files.readAllBytes(p.file.toPath()),Files.readAllBytes(value.file.toPath())),"same photo");
            check(value.edit.local.fixes.size()==1 && value.edit.local.layers.get(0).ev==42 && value.edit.vertical==20
                && value.edit.pro.values[3]==12 && look.samePalette(value.edit.smart),"complete edit");
            check(value.edit.film.equals(key+" 2") && target.custom().size()==2 && target.lut(value.edit.film)!=null,"LUT conflict remap");
            check(new SmartShelf(after).all().size()==1 && after.getString("look-秋日","").contains(key+" 2"),"personal filter and preset");
            if(movie.exists()) check(reopened.movies.all().size()==1 && reopened.movies.all().get(0).file.length()==movie.length(),"movie roundtrip");
            Shot current=dest.get(p.id);
            current.stars=2;current.edit.knobs[0]=40;dest.save(current);
            log.accept(good.restore(new ByteArrayInputStream(data)));
            check(dest.all().size()==1 && dest.get(p.id).stars==2 && dest.get(p.id).edit.knobs[0]==40 &&
                target.custom().size()==2 && new SmartShelf(after).all().size()==1,"non-destructive duplicate");
            Files.write(current.file.toPath(),new byte[]{1,2});
            if(movie.exists()) {
                MovieStore.Clip old=dest.movies.all().get(0);
                // 第一张照片补全后，第二个同名目标类型异常时要撤回刚才的替换。
                Files.delete(old.file.toPath());
                check(old.file.mkdir(),"simulate a target conflict");
                try {good.restore(new ByteArrayInputStream(data));throw new AssertionError("target conflict");}
                catch(IOException expected) {
                    check(old.file.isDirectory() && Arrays.equals(Files.readAllBytes(current.file.toPath()),new byte[]{1,2}),
                        "rollback partial repair after target conflict");
                }
                Files.delete(old.file.toPath());
            }
            Library reload=new Library(restored);
            reload.load();
            String fixed=new LibraryArchive(reload,target,after,()->false,s->{}).restore(new ByteArrayInputStream(data));
            check(fixed.contains("补全原件") && Arrays.equals(Files.readAllBytes(current.file.toPath()),Files.readAllBytes(p.file.toPath())),
                "backup repairs the photo");
            if(movie.exists()) check(reload.movies.all().size()==1 && reload.movies.all().get(0).file.length()==movie.length(),
                "backup relinks a missing movie");
            check(reload.get(p.id).stars==2 && reload.get(p.id).edit.knobs[0]==40,"retain newer local edits");
            log.accept(fixed+" Verified rollback after conflicting video and original relink");
            File stage=Files.createTempDirectory(dest.inbox.toPath(),"restore-").toFile();
            File prior=new File(stage,"clip.previous"), scratch=new File(stage,"clip.tmp");
            Files.write(prior.toPath(),new byte[]{7,8});
            Files.write(scratch.toPath(),new byte[]{9});
            LibraryArchive.discardStaging(stage,false);
            check(Arrays.equals(Files.readAllBytes(prior.toPath()),new byte[]{7,8}) && !scratch.exists(),
                "failed rollback retains original only");
            LibraryArchive.discardStaging(stage,true);
            check(!stage.exists(),"successful restore removes staging files");
            File partial=new File(dest.inbox,"file.part");
            Files.write(partial.toPath(),new byte[]{1,2});
            check(dest.clearThumbnails()>0 && !current.thumb.exists() && current.file.exists() && partial.length()==2,"clear only thumbnails");
            Bitmap thumb=Library.preview(current,320);
            check(thumb!=null && thumb.getWidth()>0,"regenerate preview");
            thumb.recycle();

            Films badFilms=new Films(damaged);
            LibraryArchive validator=new LibraryArchive(bad,badFilms,damaged.getSharedPreferences("star",0),()->false,s->{});
            byte[] header=data.clone(), content=data.clone();
            header[32]^=1;
            content[content.length-2]^=1;
            for(byte[] broken:new byte[][]{header,content,Arrays.copyOf(data,data.length-1),Arrays.copyOf(data,data.length+1)}) {
                try {validator.restore(new ByteArrayInputStream(broken));throw new AssertionError("damaged backup");}
                catch(IOException expected) {check(bad.all().isEmpty() && bad.movies.all().isEmpty() && badFilms.custom().isEmpty(),"damage isolated");}
            }
            File conflict=new File(bad.root,p.id+".json");
            Files.write(conflict.toPath(),new byte[]{37});
            try {validator.restore(new ByteArrayInputStream(data));throw new AssertionError("collision");}
            catch(IOException expected) {check(conflict.length()==1 && bad.all().isEmpty() && badFilms.custom().isEmpty(),"rollback");}
            try {
                new LibraryArchive(bad,badFilms,damaged.getSharedPreferences("star",0),()->true,s->{})
                    .restore(new ByteArrayInputStream(data));
                throw new AssertionError("cancel");
            } catch(InterruptedIOException expected) {check(bad.inbox.list().length==0,"canceled");}
            try {ArchiveValidation.cube("../escape");throw new AssertionError("path");}
            catch(IOException expected) {check(badFilms.custom().isEmpty(),"no unsafe LUT");}
            try {ArchiveValidation.id("../../x");throw new AssertionError("album id");}
            catch(IOException expected) {check(bad.all().isEmpty(),"no unsafe photo");}
            log.accept("Archive roundtrip, LUT conflict, duplicate, damage, rollback, cancellation, safe paths and thumbnail recreation passed");
        }
    }
}

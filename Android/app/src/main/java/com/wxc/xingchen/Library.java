package com.wxc.xingchen;

import android.content.*;
import android.database.Cursor;
import android.graphics.*;
import android.media.ExifInterface;
import android.net.Uri;
import android.provider.OpenableColumns;
import android.util.AtomicFile;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.text.*;
import java.util.*;
import org.json.*;

final class Library {
    static final long MAX_BYTES=180L*1024*1024;
    static final String RAW_FILES="nef nrw dng arw cr2 cr3 raf rw2 orf pef srw";
    final File root,inbox;
    private final Context ctx;
    private final LinkedHashMap<String,Shot> map=new LinkedHashMap<>();
    private final LinkedHashMap<String,Edit> beforeBatch=new LinkedHashMap<>();
    volatile String warning;
    Library(Context context) {
        ctx=context.getApplicationContext();
        root=new File(ctx.getFilesDir(),"photos");
        inbox=new File(ctx.getFilesDir(),"receiving");
        root.mkdirs(); inbox.mkdirs();
    }

    synchronized void load() {
        File[] records=root.listFiles((dir,name)->name.endsWith(".json") || name.endsWith(".json.bak"));
        if(records==null) return;
        int bad=0;
        for(File record:records) {
            try {
                String name=record.getName().replaceFirst("\\.bak$","");
                AtomicFile doc=new AtomicFile(new File(root,name));
                Shot shot=Shot.read(root,new JSONObject(new String(doc.readFully(),StandardCharsets.UTF_8)));
                if(!shot.file.isFile()||!name.equals(shot.id+".json")) { bad++; continue; }
                map.put(shot.id,shot);
            } catch(Exception e) { bad++; }
        }
        if(bad>0) warning=bad+" 条记录损坏，原片已保留";
        // 重启仅清理未完成的临时导入，相机传输的断点文件单独保留。
        File[] temps=inbox.listFiles((dir,s)->s.endsWith(".tmp"));
        if(temps!=null) for(File file:temps) file.delete();
    }
    synchronized List<Shot> all() {
        List<Shot> result=new ArrayList<>(map.values());
        result.sort((a,b)->Long.compare(b.added,a.added));
        return result;
    }
    synchronized Shot get(String id) { return map.get(id); }
    synchronized Shot remote(String key) {
        for(Shot p:map.values()) if(!key.isEmpty() && p.remote.equals(key)) return p;
        return null;
    }

    private void write(Shot shot) throws IOException {
        AtomicFile record=new AtomicFile(new File(root,shot.id+".json"));
        FileOutputStream out=record.startWrite();
        try {
            out.write(shot.json().toString().getBytes(StandardCharsets.UTF_8));
            record.finishWrite(out);
        } catch(Exception e) {
            record.failWrite(out);
            throw new IOException("无法保存编辑记录，请检查存储空间",e);
        }
    }
    synchronized void save(Shot s) throws IOException {
        if(map.get(s.id)!=s) throw new IOException("照片已不在图库中");
        write(s);
    }
    synchronized void edit(Shot s,Edit next) throws IOException {
        Edit prev=s.edit;
        s.edit=next.copy();
        try { save(s); beforeBatch.remove(s.id); }
        catch(IOException err) { s.edit=prev; throw err; }
    }
    synchronized boolean hasUndo() { return !beforeBatch.isEmpty(); }
    interface Change { void set(Edit e); }
    synchronized void apply(List<Shot> selection,Change change) throws IOException {
        beforeBatch.clear();
        for(Shot shot:selection) {
            if(shot.archived) continue;
            Edit next=shot.edit.copy();
            change.set(next);
            Edit prior=shot.edit;
            edit(shot,next);
            beforeBatch.put(shot.id,prior);
        }
    }
    synchronized void undo() throws IOException {
        for(String id:new ArrayList<>(beforeBatch.keySet())) {
            Shot p=map.get(id);
            if(p!=null) edit(p,beforeBatch.get(id));
            else beforeBatch.remove(id);
        }
    }
    synchronized void remove(Shot s) throws IOException {
        if(map.get(s.id)!=s) return;
        if(s.file.exists() && !s.file.delete()) throw new IOException("移除失败");
        map.remove(s.id); beforeBatch.remove(s.id);
        s.thumb.delete();
        new AtomicFile(new File(root,s.id+".json")).delete();
    }

    static String display(Context c,Uri uri) {
        String name=null;
        try(Cursor cursor=c.getContentResolver().query(uri,new String[]{OpenableColumns.DISPLAY_NAME},null,null,null)) {
            if(cursor!=null && cursor.moveToFirst()) name=cursor.getString(0);
        } catch(Exception ignored) {}
        if(name==null||name.trim().isEmpty()) name="照片_"+System.currentTimeMillis();
        name=name.replaceAll("[\\p{Cntrl}/\\\\:*?\"<>|]","_").trim();
        if(name.length()>150) name=name.substring(name.length()-150);
        return name;
    }
    static void copy(InputStream in,OutputStream out,long limit) throws IOException {
        byte[] buffer=new byte[128*1024];
        long count=0;
        int n;
        while((n=in.read(buffer))!=-1) {
            count+=n;
            if(count>limit) throw new IOException("文件过大，请选择较小的文件");
            out.write(buffer,0,n);
        }
        if(count==0) throw new IOException("文件为空");
    }
    static String hex(byte[] bytes) {
        char[] symbols="0123456789abcdef".toCharArray();
        StringBuilder builder=new StringBuilder();
        for(byte b:bytes) builder.append(symbols[(b&255)>>4]).append(symbols[b&15]);
        return builder.toString();
    }
    static MessageDigest digester() {
        try { return MessageDigest.getInstance("SHA-256"); }
        catch(NoSuchAlgorithmException error) { throw new AssertionError(error); }
    }
    static String key(String input) { return hex(digester().digest(input.getBytes(StandardCharsets.UTF_8))); }
    Shot importUri(Uri uri) throws IOException {
        if(!"content".equals(uri.getScheme())) throw new IOException("请从系统文件选择器选择照片");
        try(InputStream stream=ctx.getContentResolver().openInputStream(uri)) {
            if(stream==null) throw new IOException("无法打开所选照片");
            return receive(stream,display(ctx,uri),-1,"");
        }
    }
    Shot sample(int index) throws IOException {
        try(InputStream stream=ctx.getAssets().open(Shot.SAMPLES[index])) {
            return receive(stream,Shot.LABELS[index]+".jpg",index,"sample-"+index);
        }
    }
    Shot receive(InputStream stream,String name,int index,String remote) throws IOException {
        File tmp=File.createTempFile("import",".tmp",inbox);
        MessageDigest hash=digester();
        try {
            try(FileOutputStream out=new FileOutputStream(tmp); DigestOutputStream dst=new DigestOutputStream(out,hash)) {
                copy(stream,dst,MAX_BYTES);
            }
            String id=hex(hash.digest());
            Shot existing=get(id);
            if(existing!=null) {
                if(!remote.isEmpty() && !remote.equals(existing.remote)) {
                    existing.remote=remote;
                    save(existing);
                }
                return existing;
            }
            Shot p=new Shot(root,id,name);
            p.remote=remote;
            p.added=System.currentTimeMillis();
            metadata(tmp,p);
            if(index>=0) p.asSample(index);
            return insert(p,tmp);
        } finally { tmp.delete(); }
    }

    private synchronized Shot insert(Shot p,File tmp) throws IOException {
        Shot prior=map.get(p.id);
        if(prior!=null) return prior;
        File doc=new File(root,p.id+".json");
        if(doc.exists()) throw new IOException("照片记录已存在，请先检查图库");
        if(!tmp.renameTo(p.file)) throw new IOException("写入失败，请检查剩余空间");
        try {
            Bitmap thumb=null;
            try { thumb=Engine.thumb(p,440); }
            catch(IOException e) { if(!p.raw) throw e; p.archived=true; }
            if(thumb!=null) {
                try(FileOutputStream out=new FileOutputStream(p.thumb)) {
                    if(!thumb.compress(Bitmap.CompressFormat.JPEG,89,out)) throw new IOException("缩略图生成失败");
                } finally { thumb.recycle(); }
            }
            write(p);
            map.put(p.id,p);
            return p;
        } catch (IOException|RuntimeException|OutOfMemoryError failure) {
            p.file.delete(); p.thumb.delete(); throw failure;
        }
    }

    private static String value(ExifInterface ex,String key) {
        String v=ex.getAttribute(key);
        return v==null?"":v.trim();
    }
    private static double safe(double d) { return Double.isFinite(d) && d>0?d:0; }
    static void metadata(File file,Shot p) throws IOException {
        String path=file.getAbsolutePath();
        String ext=p.ext().toLowerCase(Locale.ROOT);
        p.raw=Arrays.asList(RAW_FILES.split(" ")).contains(ext);
        BitmapFactory.Options bounds=new BitmapFactory.Options();
        bounds.inJustDecodeBounds=true;
        if(!p.raw) BitmapFactory.decodeFile(path,bounds);
        if(!p.raw && bounds.outMimeType!=null) {
            String mime=bounds.outMimeType.toLowerCase(Locale.ROOT);
            p.raw=mime.contains("raw")||mime.contains("dng")||mime.contains("nef");
        }
        if(p.raw || bounds.outWidth<1) {
            String[] raw=Engine.rawInfo(path);
            if(raw!=null) {
                p.make=raw[0]; p.model=raw[1]; p.lens=raw[2];
                p.focal=safe(Double.parseDouble(raw[3])); p.aperture=safe(Double.parseDouble(raw[4]));
                p.shutter=safe(Double.parseDouble(raw[5])); p.iso=(int)safe(Double.parseDouble(raw[6]));
                p.taken=Long.parseLong(raw[7])*1000L;
                p.width=Integer.parseInt(raw[8]); p.height=Integer.parseInt(raw[9]);
                int flip=Integer.parseInt(raw[10]);
                int[] orientation={1,2,4,3,5,8,6,7};
                p.direction=flip>=0&&flip<8?orientation[flip]:1;
                p.decoder=raw[11]; p.previewW=Integer.parseInt(raw[12]); p.previewH=Integer.parseInt(raw[13]);
                p.raw=true;
                if(!p.name.contains(".")&&p.make.equalsIgnoreCase("Nikon")) p.name+=".NEF";
                p.mime=ext.equals("dng")?"image/x-adobe-dng":p.make.equalsIgnoreCase("Nikon")?"image/x-nikon-nef":"application/octet-stream";
                return;
            }
            byte[] header=new byte[16];
            try(FileInputStream in=new FileInputStream(file)) {
                boolean rawContainer=in.read(header)==16 && ((header[0]=='I'&&header[1]=='I'&&header[2]==42)
                    ||(header[0]=='M'&&header[1]=='M'&&header[3]==42) || (header[4]=='f'&&header[5]=='t'&&header[6]=='y'&&header[7]=='p'));
                if(!p.raw || !rawContainer || file.length()<8192) throw new IOException("文件不是可读取的照片");
            }
        }
        p.width=Math.max(0,bounds.outWidth); p.height=Math.max(0,bounds.outHeight);
        p.mime=bounds.outMimeType==null?"application/octet-stream":bounds.outMimeType;
        if(!p.name.contains(".") && p.mime.startsWith("image/")) p.name+="."+p.mime.substring(6);
        try {
            ExifInterface ex=new ExifInterface(path);
            p.make=value(ex,ExifInterface.TAG_MAKE); p.model=value(ex,ExifInterface.TAG_MODEL);
            p.lens=value(ex,"LensModel");
            p.iso=ex.getAttributeInt(ExifInterface.TAG_ISO_SPEED_RATINGS,0);
            p.focal=safe(ex.getAttributeDouble(ExifInterface.TAG_FOCAL_LENGTH,0));
            p.aperture=safe(ex.getAttributeDouble(ExifInterface.TAG_F_NUMBER,0));
            p.shutter=safe(ex.getAttributeDouble(ExifInterface.TAG_EXPOSURE_TIME,0));
            p.direction=ex.getAttributeInt(ExifInterface.TAG_ORIENTATION,1);
            String date=value(ex,ExifInterface.TAG_DATETIME_ORIGINAL);
            if(date.isEmpty()) date=value(ex,ExifInterface.TAG_DATETIME);
            if(!date.isEmpty()) p.taken=new SimpleDateFormat("yyyy:MM:dd HH:mm:ss",Locale.US).parse(date).getTime();
        } catch(IOException | RuntimeException | ParseException ignored) {}
    }
}

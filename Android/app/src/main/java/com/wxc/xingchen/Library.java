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
import java.nio.file.Files;
import java.util.function.BooleanSupplier;
import java.security.*;
import java.text.*;
import java.util.*;
import org.json.*;

final class Library {
    static final long MAX_BYTES=180L*1024*1024;
    static final String RAW_FILES="nef nrw dng arw cr2 cr3 raf rw2 orf pef srw";
    final File root,inbox;
    final MovieStore movies;
    private final Context ctx;
    private final LinkedHashMap<String,Shot> map=new LinkedHashMap<>();
    private final LinkedHashMap<String,Edit> beforeBatch=new LinkedHashMap<>();
    volatile String warning;
    Library(Context context) {
        ctx=context.getApplicationContext();
        root=new File(ctx.getFilesDir(),"photos");
        inbox=new File(ctx.getFilesDir(),"receiving");
        root.mkdirs(); inbox.mkdirs();
        movies=new MovieStore(new File(ctx.getFilesDir(),"movies"));
    }

    synchronized void load() {
        File[] records=root.listFiles((dir,name)->name.endsWith(".json") || name.endsWith(".json.bak"));
        if(records==null) return;
        int bad=movies.load();
        for(File record:records) {
            try {
                String name=record.getName().replaceFirst("\\.bak$","");
                Shot shot=recorded(name.substring(0,name.length()-5));
                if(shot==null || !shot.file.isFile()) { bad++; continue; }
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
    // 仅给成功落盘的照片建立撤销快照。重试只接受失败项，并保留同一批中已成功的快照。
    synchronized List<Shot> applySmart(List<Shot> selection, SmartLook look, boolean retry) {
        List<Shot> failed = new ArrayList<>();
        boolean newBatch = !retry;
        for (Shot shot : selection) {
            if (shot.archived || !shot.file.isFile() || !shot.file.canRead() || shot.file.length()==0) {
                failed.add(shot);
                continue;
            }
            Edit prior = shot.edit;
            Edit next = prior.copy();
            next.smart = look;
            try {
                edit(shot, next);
                if (newBatch) { beforeBatch.clear(); newBatch = false; }
                beforeBatch.put(shot.id, prior);
            } catch (IOException error) { failed.add(shot); }
        }
        return failed;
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
    static final class Receipt {
        final Shot shot;
        final boolean saved;
        Receipt(Shot shot,boolean saved) { this.shot=shot; this.saved=saved; }
    }

    Shot receive(InputStream stream,String name,int index,String remote) throws IOException {
        return receivePhoto(stream,name,index,remote).shot;
    }

    Receipt receivePhoto(InputStream stream,String name,int index,String remote) throws IOException {
        File tmp=File.createTempFile("import",".tmp",inbox);
        MessageDigest hash=digester();
        try {
            try(FileOutputStream out=new FileOutputStream(tmp); DigestOutputStream dst=new DigestOutputStream(out,hash)) {
                copy(stream,dst,MAX_BYTES);
            }
            return accept(tmp,hex(hash.digest()),name,index,remote,0,()->false);
        } finally { tmp.delete(); }
    }

    static void createThumbnail(Shot p) throws IOException {
        Bitmap thumb=null;
        try { thumb=Engine.thumb(p,440); }
        catch(IOException e) { if(!p.raw) throw e; p.archived=true; }
        if(thumb!=null) {
            try(FileOutputStream out=new FileOutputStream(p.thumb)) {
                if(!thumb.compress(Bitmap.CompressFormat.JPEG,89,out)) throw new IOException("缩略图生成失败");
            } finally { thumb.recycle(); }
        }
    }

    // 清理空间只删除可重建的缩略图。首次再次使用时从原件按需读取。
    static Bitmap preview(Shot p,int edge) throws IOException {
        if(p.thumb.isFile()) {
            try { return Engine.bitmap(p.thumb,null,edge); } catch(IOException ignored) {}
        }
        return Engine.thumb(p,edge);
    }

    synchronized long clearThumbnails() {
        long cleared=0;
        for(Shot shot:map.values()) {
            if(!shot.file.isFile()) continue;
            long size=shot.thumb.length();
            if(shot.thumb.delete()) cleared+=size;
        }
        return cleared;
    }

    // 原件丢失时，启动加载会跳过它。只按新副本的完整摘要找回同一条本地记录。
    static JSONObject record(File root,String id) throws IOException {
        if(!id.matches("[a-f0-9]{64}")) throw new IOException("图库记录标识无效");
        File doc=new File(root,id+".json");
        if(!doc.exists() && !new File(doc+".bak").exists()) return null;
        try {
            JSONObject value=new JSONObject(new String(new AtomicFile(doc).readFully(),StandardCharsets.UTF_8));
            if(!id.equals(value.getString("id"))) throw new IOException("原件与索引不符");
            return value;
        } catch(JSONException invalid) {throw new IOException("图库记录损坏，已保留旧记录",invalid);}
    }

    private Shot recorded(String id) throws IOException {
        JSONObject data=record(root,id);
        try {return data==null?null:Shot.read(root,data);}
        catch(JSONException invalid) {throw new IOException("照片记录损坏，已保留旧记录",invalid);}
    }

    synchronized Shot recoverable(String id) throws IOException {
        Shot loaded=map.get(id);
        return loaded!=null ? loaded : recorded(id);
    }
    synchronized void relink(Shot saved) {map.put(saved.id,saved);}

    // 仅接收已计算完整摘要的应用私有临时文件。同一文件系统内移动，不先删除目标。
    static boolean repair(File original,File tmp,File previous) throws IOException {
        long size=tmp.length();
        if(size<=0 || Files.isSymbolicLink(original.toPath()) ||
            (original.exists() && (!original.isFile() || original.length()>size)))
            throw new IOException("原件大小或类型异常，已保留旧文件");
        if(original.length()==size) return false;
        // Android 应用私有目录可能禁止创建硬链接。恢复时先将短文件移入同一分区的回滚目录。
        boolean restore=previous!=null && original.exists();
        if(restore && !original.renameTo(previous)) throw new IOException("无法保留旧副本，请检查存储权限");
        if(!tmp.renameTo(original)) {
            if(restore && !previous.renameTo(original)) throw new IOException("无法还原旧副本，请检查存储空间");
            throw new IOException("无法补全图库原件，请检查剩余空间");
        }
        return true;
    }

    private Receipt existing(File tmp,String id,String remote) throws IOException {
        Shot prior=recoverable(id);
        if(prior==null) return null;
        boolean repaired=repair(prior.file,tmp,null);
        relink(prior);
        if(!remote.isEmpty() && !remote.equals(prior.remote)) {
            String previous=prior.remote;
            prior.remote=remote;
            try {write(prior);}
            catch(IOException failure) {prior.remote=previous; throw failure;}
        }
        return new Receipt(prior,repaired);
    }

    Receipt accept(File tmp,String id,String name,int index,String remote,long taken,BooleanSupplier canceled) throws IOException {
        synchronized(this) {
            if(canceled.getAsBoolean()) throw new InterruptedIOException("已停止导入");
            Receipt prior=existing(tmp,id,remote);
            if(prior!=null) return prior;
        }
        Shot p=new Shot(root,id,name);
        p.remote=remote;
        p.added=System.currentTimeMillis();
        metadata(tmp,p);
        if(index>=0) p.asSample(index);
        if(p.taken<=0 && taken>0) p.taken=taken;
        // 解析元数据时释放图库锁，提交前复查，避免并发导入把重复文件统计成新增。
        synchronized(this) {
            if(canceled.getAsBoolean()) throw new InterruptedIOException("已停止导入");
            Receipt prior=existing(tmp,id,remote);
            return prior!=null ? prior : new Receipt(insert(p,tmp,null),true);
        }
    }

    synchronized Shot insert(Shot p,File tmp,File prepared) throws IOException {
        Shot prior=map.get(p.id);
        if(prior!=null) return prior;
        File doc=new File(root,p.id+".json");
        if(doc.exists() || new File(doc+".bak").exists() || p.file.exists())
            throw new IOException("照片记录已存在，请先检查图库");
        if(!tmp.renameTo(p.file)) throw new IOException("写入失败，请检查剩余空间");
        try {
            if(prepared==null) createThumbnail(p);
            else if(prepared.isFile() && !prepared.renameTo(p.thumb)) throw new IOException("无法恢复缩略图");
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

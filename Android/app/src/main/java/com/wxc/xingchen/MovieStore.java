package com.wxc.xingchen;

import android.content.*;
import android.graphics.Bitmap;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.os.Environment;
import android.provider.MediaStore;
import android.util.AtomicFile;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.security.DigestOutputStream;
import java.security.MessageDigest;
import java.util.*;
import java.util.function.BooleanSupplier;
import org.json.*;

// 保持视频与照片索引独立。原文件只按内容摘要命名，外部名称不能决定落盘路径。
final class MovieStore {
    static final class Clip {
        final String id, name, remote;
        final File file;
        final long duration, added;
        Clip(File root,String id,String name,String remote,long duration,long added) {
            this.id=id;
            this.name=name;
            this.remote=remote;
            this.duration=duration;
            this.added=added;
            file=new File(root,id+".video");
        }
        String mime() {return name.toLowerCase(Locale.ROOT).endsWith(".mov")?"video/quicktime":"video/mp4";}
        String label() {
            return String.format(Locale.CHINA,"%d:%02d  ·  %s",duration/60000,(duration/1000)%60,sizeLabel(file.length()));
        }
        JSONObject json() throws JSONException {
            return new JSONObject().put("id",id).put("name",name).put("remote",remote)
                .put("duration",duration).put("added",added);
        }
        Bitmap poster() throws IOException {
            MediaMetadataRetriever info=new MediaMetadataRetriever();
            try (FileInputStream input=new FileInputStream(file)) {
                info.setDataSource(input.getFD());
                return info.getScaledFrameAtTime(0,MediaMetadataRetriever.OPTION_CLOSEST_SYNC,400,300);
            } finally {info.release();}
        }
    }

    static String sizeLabel(long bytes) {
        if(bytes<1000) return bytes+" B";
        if(bytes<1000000) return String.format(Locale.CHINA,"%.1f kB",bytes/1e3);
        if(bytes<1000000000) return String.format(Locale.CHINA,"%.1f MB",bytes/1e6);
        return String.format(Locale.CHINA,"%.2f GB",bytes/1e9);
    }

    final File root;
    private final Map<String,Clip> clips=new HashMap<>();
    MovieStore(File folder) {root=folder;root.mkdirs();}
    static boolean accepts(String name) {return name!=null && name.matches("(?i).+\\.(mp4|mov|m4v)");}
    static String clean(String name) {
        String value=name.replaceAll("[\\p{Cntrl}/\\\\:*?\"<>|]","_").trim();
        return value.length()>150?value.substring(value.length()-150):value;
    }

    private Clip recorded(String id) throws IOException {
        JSONObject data=Library.record(root,id);
        if(data==null) return null;
        try {
            Clip clip=new Clip(root,id,clean(data.getString("name")),data.optString("remote"),
                data.getLong("duration"),data.getLong("added"));
            if(!accepts(clip.name) || clip.duration<=0) throw new IOException("视频记录无效");
            return clip;
        } catch(JSONException invalid) {throw new IOException("视频记录损坏，已保留旧记录",invalid);}
    }

    synchronized int load() {
        int errors=0;
        File[] files=root.listFiles((dir,name)->name.matches("[a-f0-9]{64}\\.json(\\.bak)?"));
        if(files==null) return 0;
        for (File record:files) {
            try {
                String id=record.getName().substring(0,64);
                Clip clip=recorded(id);
                if(clip==null || !clip.file.isFile()) {errors++;continue;}
                clips.put(id,clip);
            } catch(Exception bad) { errors++; }
        }
        return errors;
    }
    synchronized List<Clip> all() {
        List<Clip> result=new ArrayList<>(clips.values());
        result.sort((a,b)->Long.compare(b.added,a.added));
        return result;
    }
    synchronized Clip get(String id) {return clips.get(id);}
    synchronized Clip recoverable(String id) throws IOException {
        Clip loaded=clips.get(id);
        return loaded!=null ? loaded : recorded(id);
    }
    synchronized void relink(Clip saved) {clips.put(saved.id,saved);}
    synchronized boolean imported(String key,long size) {
        for(Clip item:clips.values()) if(item.remote.equals(key) && item.file.length()==size) return true;
        return false;
    }

    static long duration(File file) throws IOException {
        MediaMetadataRetriever info=new MediaMetadataRetriever();
        try(FileInputStream input=new FileInputStream(file)) {
            info.setDataSource(input.getFD());
            long duration=Long.parseLong(info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION));
            if(duration<=0 || !"yes".equals(info.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO)))
                throw new IOException("视频无有效画面");
            return duration;
        } catch(RuntimeException invalid) {throw new IOException("视频文件不可用或编码不受系统支持",invalid);}
        finally {info.release();}
    }

    boolean receive(InputStream stream,String name,String remote,BooleanSupplier canceled) throws IOException {
        String display=clean(name);
        if(!accepts(display)) throw new IOException("请选择 MOV、MP4 或 M4V 视频");
        File tmp=File.createTempFile("video-",".tmp",root);
        MessageDigest digest=Library.digester();
        try {
            try (DigestOutputStream output=new DigestOutputStream(new FileOutputStream(tmp),digest)) {
                byte[] buf=new byte[512*1024];
                int n;
                while((n=stream.read(buf))!=-1) {
                    if(canceled.getAsBoolean()) throw new InterruptedIOException("已停止");
                    output.write(buf,0,n);
                }
            }
            String id=Library.hex(digest.digest());
            long time=duration(tmp);
            if(canceled.getAsBoolean()) throw new InterruptedIOException("已停止");
            return insert(new Clip(root,id,display,remote,time,System.currentTimeMillis()),tmp);
        } finally {tmp.delete();}
    }

    // 相机队列已经将视频写入应用私有临时目录。原地校验，成功后移动，避免额外占用整段视频的空间。
    boolean receiveDownload(File temporary,String name,String remote,BooleanSupplier canceled) throws IOException {
        String display=clean(name);
        if(!accepts(display)) throw new IOException("请选择 MOV、MP4 或 M4V 视频");
        MessageDigest digest=Library.digester();
        try(InputStream in=new FileInputStream(temporary)) {
            byte[] block=new byte[512*1024];
            int n;
            while((n=in.read(block))!=-1) {
                if(canceled.getAsBoolean()) throw new InterruptedIOException("已停止");
                digest.update(block,0,n);
            }
        }
        long time=duration(temporary);
        if(canceled.getAsBoolean()) throw new InterruptedIOException("已停止");
        Clip clip=new Clip(root,Library.hex(digest.digest()),display,remote,time,System.currentTimeMillis());
        return insert(clip,temporary);
    }

    synchronized boolean insert(Clip clip,File tmp) throws IOException {
        if(!clip.id.matches("[a-f0-9]{64}") || !accepts(clip.name) || !clip.file.equals(new File(root,clip.id+".video")))
            throw new IOException("视频记录无效");
        Clip current=recoverable(clip.id);
        if(current!=null) {
            boolean repaired=Library.repair(current.file,tmp,null);
            relink(current);
            if(!clip.remote.isEmpty() && !current.remote.equals(clip.remote)) {
                Clip updated=new Clip(root,current.id,current.name,clip.remote,current.duration,current.added);
                write(updated);
                clips.put(updated.id,updated);
            }
            return repaired;
        }
        if(clip.file.exists() || !tmp.renameTo(clip.file)) throw new IOException("无法保存视频，请检查剩余空间");
        try {write(clip);clips.put(clip.id,clip);return true;}
        catch(IOException failed) {
            // 目录写入失败时将下载退回原处，让已经完成的断点可以继续使用。
            if (!clip.file.renameTo(tmp)) clip.file.delete();
            throw failed;
        }
    }

    private void write(Clip clip) throws IOException {
        AtomicFile doc=new AtomicFile(new File(root,clip.id+".json"));
        FileOutputStream out=doc.startWrite();
        try {
            out.write(clip.json().toString().getBytes(StandardCharsets.UTF_8));
            doc.finishWrite(out);
        } catch(Exception error) {
            doc.failWrite(out);
            throw new IOException("无法保存视频记录",error);
        }
    }

    synchronized void remove(Clip clip) throws IOException {
        if (clips.get(clip.id)!=clip) throw new IOException("视频已变化，请重新选择");
        if (clip.file.exists() && !clip.file.delete()) throw new IOException("无法移除这段视频");
        new AtomicFile(new File(root,clip.id+".json")).delete();
        clips.remove(clip.id);
    }

    static Uri save(Context context,Clip clip,BooleanSupplier canceled) throws IOException {
        ContentResolver resolver=context.getContentResolver();
        ContentValues values=new ContentValues();
        values.put(MediaStore.MediaColumns.DISPLAY_NAME,clean(clip.name));
        values.put(MediaStore.MediaColumns.MIME_TYPE,clip.mime());
        values.put(MediaStore.MediaColumns.RELATIVE_PATH,Environment.DIRECTORY_MOVIES+"/星辰");
        values.put(MediaStore.MediaColumns.IS_PENDING,1);
        Uri target=resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI,values);
        if (target==null) throw new IOException("无法创建系统视频");
        try {
            try (InputStream input=new FileInputStream(clip.file); OutputStream output=resolver.openOutputStream(target,"w")) {
                if(output==null) throw new IOException("无法写入系统视频");
                byte[] buf=new byte[512*1024];
                int n;
                while ((n=input.read(buf))!=-1) {
                    if (canceled.getAsBoolean()) throw new InterruptedIOException("已停止");
                    output.write(buf,0,n);
                }
            }
            values.clear();
            values.put(MediaStore.MediaColumns.IS_PENDING,0);
            if (resolver.update(target,values,null,null)<1) throw new IOException("无法完成视频保存");
            return target;
        } catch(IOException|RuntimeException error) {
            resolver.delete(target,null,null);
            throw error;
        }
    }
}

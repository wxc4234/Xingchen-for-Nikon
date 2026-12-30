package com.wxc.xingchen;

import android.graphics.*;
import android.media.ExifInterface;
import android.util.LruCache;
import java.io.*;
import java.util.*;
import java.util.function.BooleanSupplier;

// 由 CameraLink 的串行相机线程调用。缓存随会话销毁，预览不改变图库和下载队列。
final class CardPictures {
    static final class Detail {
        final Bitmap image;
        final boolean finer;
        final String caption;
        Detail(Bitmap bitmap,String source,boolean finer) {
            image=bitmap;
            this.finer=finer;
            caption=source+" · "+bitmap.getWidth()+" × "+bitmap.getHeight();
        }
    }
    private final LruCache<String,NefIndex> indexes=new LruCache<>(240);
    private final LruCache<String,byte[]> grids=new LruCache<String,byte[]>(12*Ptp.MIB) {
        @Override protected int sizeOf(String key,byte[] bytes) { return bytes.length; }
    };
    private final LruCache<String,byte[]> pictures=new LruCache<String,byte[]>(20*Ptp.MIB) {
        @Override protected int sizeOf(String key,byte[] bytes) { return bytes.length; }
    };
    private File last;
    private String originalKey="";

    void reset() {
        indexes.evictAll();grids.evictAll();pictures.evictAll();
        removeFile();
    }
    private void removeFile() {
        if(last!=null) {last.delete();Ptp.checkpoint(last).delete();}
        last=null;originalKey="";
    }
    // 传入图库前由 download 复核机身与尾部字节。只有整份原片才能用作已下载的分段。
    void reuse(Ptp.Photo photo,File target) {
        if(last==null||!originalKey.equals(photo.key)||last.length()!=photo.length||target.exists()||photo.date.isEmpty()) return;
        if(last.renameTo(target)) {Ptp.checkpoint(target).delete();last=null;originalKey="";}
    }
    private static void check(BooleanSupplier canceled) throws InterruptedIOException {
        if(canceled.getAsBoolean()) throw new InterruptedIOException();
    }
    private static int side(byte[] bytes) {
        if(bytes==null) return 0;
        BitmapFactory.Options o=new BitmapFactory.Options();o.inJustDecodeBounds=true;
        BitmapFactory.decodeByteArray(bytes,0,bytes.length,o);
        return Math.max(o.outWidth,o.outHeight);
    }
    private static Bitmap jpeg(byte[] data,int edge,int fallback) throws IOException {
        int angle=1;
        try(ByteArrayInputStream in=new ByteArrayInputStream(data)) {
            angle=new ExifInterface(in).getAttributeInt(ExifInterface.TAG_ORIENTATION,1);
        } catch(IOException ignored) {}
        return Engine.orient(Engine.bitmap(null,data,edge),angle==1?fallback:angle);
    }
    private void saveGrid(String key,Bitmap image) {
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        Bitmap small=Engine.fit(image,640);
        if(small.compress(Bitmap.CompressFormat.JPEG,90,out)) grids.put(key,out.toByteArray());
        if(small!=image) small.recycle();
    }

    private NefIndex index(Ptp p,Ptp.Photo photo,BooleanSupplier cancel) throws IOException {
        NefIndex entry=indexes.get(photo.key);
        if(entry!=null) return entry;
        if(!photo.raw||!p.device.has(0x101b)) return null;
        byte[] header=p.region(photo,0,(int)Math.min(photo.length,NefIndex.HEADER),cancel);
        entry=NefIndex.read(header,photo.length);
        if(entry!=null) {
            indexes.put(photo.key,entry);
            byte[] preview=NefIndex.gridJpeg(header);
            if(side(preview)>=400) {
                try {
                    Bitmap small=jpeg(preview,640,entry.orientation);
                    saveGrid(photo.key,small);
                    small.recycle();
                } catch(IOException ignored) {}
            }
        }
        return entry;
    }
    byte[] grid(Ptp p,Ptp.Photo photo,BooleanSupplier cancel) throws IOException {
        byte[] result=grids.get(photo.key);
        if(result!=null) return result;
        int old=side(photo.thumb);
        if(old>=480) return photo.thumb;
        try {index(p,photo,cancel);} catch(Ptp.Reply ignored) {}
        check(cancel);
        result=grids.get(photo.key);
        if(result!=null) return result;
        if(p.device.has(0x90c4)) {
            try {
                byte[] data=p.largeThumbnail(photo.id);
                if(side(data)>old) {
                    Bitmap tile=jpeg(data,640,1);
                    saveGrid(photo.key,tile);tile.recycle();
                    if(side(data)>=1280) pictures.put("camera:"+photo.key,data);
                    return grids.get(photo.key);
                }
            } catch(Ptp.Reply ignored) {}
        }
        if(photo.thumb!=null) return photo.thumb;
        return p.thumbnail(photo.id);
    }
    private Detail embedded(Ptp p,Ptp.Photo photo,int edge,boolean fine,BooleanSupplier cancel) throws IOException {
        NefIndex idx=index(p,photo,cancel);
        if(idx==null) return null;
        List<int[]> ranges=idx.previews;
        for(int i=0;i<ranges.size();i++) {
            check(cancel);
            int n=fine?ranges.size()-1-i:i;
            int[] range=ranges.get(n);
            String key=photo.key+"@"+range[0];
            byte[] bytes=pictures.get(key);
            if(bytes==null) {
                bytes=p.region(photo,range[0],range[1],cancel);
                int w=side(bytes);
                if(w<640||(w<1200&&n<ranges.size()-1)) continue;
                pictures.put(key,bytes);
            }
            check(cancel);
            Bitmap result=jpeg(bytes,edge,idx.orientation);
            return new Detail(result,"机内预览",!fine&&(n+1<ranges.size()||side(bytes)>edge));
        }
        return null;
    }
    Detail read(MainActivity a,Ptp p,Ptp.Photo photo,boolean fine,BooleanSupplier cancel) throws IOException {
        int edge=fine?(Runtime.getRuntime().maxMemory()>=256L*Ptp.MIB?6000:3456):2400;
        check(cancel);
        Shot local=a.library.remote(photo.key);
        if(local!=null && local.file.length()==photo.length&&!local.archived) {
            try {return new Detail(Engine.thumb(local,edge),"图库原片",!fine&&Math.max(local.width,local.height)>edge);}
            catch(IOException ignored) {}
        }
        if(photo.sample>=0) {
            Bitmap bitmap;
            if(photo.id>4) bitmap=Engine.bitmap(a.camera.captured(photo),null,edge);
            else try(InputStream stream=a.getAssets().open(Shot.SAMPLES[photo.sample])) {
                bitmap=BitmapFactory.decodeStream(stream);
                if(bitmap==null) throw new IOException("无法打开演示照片");
            }
            return new Detail(bitmap,"演示原片",false);
        }
        Ptp.Photo current=p.photo(photo.id);
        if(current==null||!current.key.equals(photo.key)) throw new IOException("照片已变化，请刷新相机相册");
        Detail detail=null;
        if(photo.raw) {
            try {detail=embedded(p,photo,edge,fine,cancel);} catch(Ptp.Reply ignored) {}
        }
        check(cancel);
        if(detail==null&&!fine&&p.device.has(0x90c4)) {
            try {
                byte[] data=pictures.get("camera:"+photo.key);
                if(data==null) data=p.largeThumbnail(photo.id);
                if(side(data)>=1280) {
                    pictures.put("camera:"+photo.key,data);
                    detail=new Detail(jpeg(data,edge,1),"相机预览",true);
                }
            } catch(Ptp.Reply ignored) {}
        }
        if(detail==null) {
            if(photo.length>48L*Ptp.MIB) throw new IOException("原片较大，请传入图库后查看");
            if(!fine&&photo.length>32L*Ptp.MIB) throw new IOException("机身没有提供预览，可手动读取原片");
            check(cancel);
            if(!originalKey.equals(photo.key)||last==null||last.length()!=photo.length) {
                removeFile();
                last=File.createTempFile("camera-view-", "."+photo.ext.toLowerCase(Locale.ROOT),a.getCacheDir());
                if(!p.download(photo,last,n->{},cancel)) throw new InterruptedIOException();
                originalKey=photo.key;
            }
            check(cancel);
            int angle=1;
            try {angle=new ExifInterface(last.getPath()).getAttributeInt(ExifInterface.TAG_ORIENTATION,1);}
            catch(IOException ignored) {}
            byte[] raw=photo.raw?Engine.embedded(last.getPath(),edge):null;
            Bitmap bitmap=Engine.orient(Engine.bitmap(last,raw,edge),angle);
            detail=new Detail(bitmap,"原片预览",!fine&&Math.max(bitmap.getWidth(),bitmap.getHeight())>=edge);
        }
        saveGrid(photo.key,detail.image);
        return detail;
    }
}

package com.wxc.xingchen;

import android.content.*;
import android.graphics.Bitmap;
import android.media.ExifInterface;
import android.net.Uri;
import android.os.Environment;
import android.provider.MediaStore;
import android.util.Base64;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import javax.net.ssl.HttpsURLConnection;

final class Publisher {
    static final int JPEG=0, PNG=1, ORIGINAL=2, TIFF=3;
    static final class Options {
        int type,edge,quality=95;
        boolean exif=true;
        URL directory;
        String user="",password="";
        String mime(Shot shot) {
            if(type==ORIGINAL) return shot.mime;
            return type==PNG?"image/png":type==TIFF?"image/tiff":"image/jpeg";
        }
        String name(Shot s) {
            String stem=s.name.replaceFirst("\\.[^.]+$","");
            if(type==ORIGINAL) return clean(s.name);
            String suffix=type==PNG?".png":type==TIFF?".tif":".jpg";
            return clean(stem+"_星辰_"+System.currentTimeMillis()+suffix);
        }
        private String clean(String input) {
            String name=input.replaceAll("[\\p{Cntrl}/\\\\:*?\"<>|]","_").replaceFirst("^\\.+","").trim();
            return name.isEmpty()?"星辰_"+System.currentTimeMillis():name;
        }
    }
    private final Context ctx;
    private final Engine engine;

    Publisher(Context c,Engine engine) { this.ctx=c.getApplicationContext(); this.engine=engine; }

    Uri publish(Shot shot,Edit recipe,Options o) throws IOException {
        File file=o.type==ORIGINAL?shot.file:File.createTempFile("publish-",o.type==PNG?".png":o.type==TIFF?".tif":".jpg",ctx.getCacheDir());
        try {
            if(o.type==TIFF) {
                if(!shot.raw||recipe.camera) throw new IOException("16 位 TIFF 仅适用于 RAW 显影");
                if(!Engine.tiff(shot,recipe,file)) throw new IOException("16 位显影失败，可换用 JPEG 或导出原件");
            } else if(o.type!=ORIGINAL) {
                Bitmap result=engine.export(shot,recipe,o.edge);
                try(FileOutputStream stream=new FileOutputStream(file)) {
                    if(!result.compress(o.type==PNG?Bitmap.CompressFormat.PNG:Bitmap.CompressFormat.JPEG,o.quality,stream))
                        throw new IOException("无法生成照片");
                } finally { result.recycle(); }
                if(o.exif && o.type==JPEG && !shot.sample) attach(file,shot);
            }
            String name=o.name(shot), mime=o.mime(shot);
            if(o.directory!=null) {
                upload(o,file,name,mime);
                return null;
            }
            boolean original=o.type==ORIGINAL || o.type==TIFF;
            ContentValues values=new ContentValues();
            values.put(MediaStore.MediaColumns.DISPLAY_NAME,name);
            values.put(MediaStore.MediaColumns.MIME_TYPE,mime);
            values.put(MediaStore.MediaColumns.RELATIVE_PATH,(original?Environment.DIRECTORY_DOWNLOADS:Environment.DIRECTORY_PICTURES)+"/星辰");
            values.put(MediaStore.MediaColumns.IS_PENDING,1);
            ContentResolver resolver=ctx.getContentResolver();
            Uri uri=resolver.insert(original?MediaStore.Downloads.EXTERNAL_CONTENT_URI:MediaStore.Images.Media.EXTERNAL_CONTENT_URI,values);
            if(uri==null) throw new IOException("无法写入系统相册");
            try {
                try(InputStream input=new FileInputStream(file); OutputStream out=resolver.openOutputStream(uri,"w")) {
                    if(out==null) throw new IOException("系统存储不可用");
                    Library.copy(input,out,Long.MAX_VALUE);
                }
                values.clear(); values.put(MediaStore.MediaColumns.IS_PENDING,0);
                if(resolver.update(uri,values,null,null)<1) throw new IOException("系统无法完成保存");
                return uri;
            } catch(IOException|RuntimeException error) {
                resolver.delete(uri,null,null);
                throw error;
            }
        } finally { if(o.type!=ORIGINAL) file.delete(); }
    }

    // 仅复制拍摄参数白名单，不迁移定位、机身编号或嵌入缩略图。
    private static void attach(File file,Shot s) throws IOException {
        ExifInterface ex=new ExifInterface(file.getAbsolutePath());
        if(!s.make.isEmpty()) ex.setAttribute(ExifInterface.TAG_MAKE,s.make);
        if(!s.model.isEmpty()) ex.setAttribute(ExifInterface.TAG_MODEL,s.model);
        if(s.focal>0) ex.setAttribute(ExifInterface.TAG_FOCAL_LENGTH,Math.round(s.focal*100)+"/100");
        if(s.aperture>0) ex.setAttribute(ExifInterface.TAG_F_NUMBER,Double.toString(s.aperture));
        if(s.shutter>0) ex.setAttribute(ExifInterface.TAG_EXPOSURE_TIME,Double.toString(s.shutter));
        if(s.iso>0) ex.setAttribute(ExifInterface.TAG_ISO_SPEED_RATINGS,Integer.toString(s.iso));
        if(s.taken>0) ex.setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL,s.date("yyyy:MM:dd HH:mm:ss"));
        ex.setAttribute(ExifInterface.TAG_ORIENTATION,"1");
        ex.saveAttributes();
    }

    static URL directory(String input) throws IOException {
        try {
            URI u=new URI(input.trim());
            if(!"https".equalsIgnoreCase(u.getScheme())||u.getHost()==null||u.getUserInfo()!=null||u.getQuery()!=null||u.getFragment()!=null)
                throw new IllegalArgumentException();
            return new URL(u.toASCIIString()+(u.getPath().endsWith("/")?"":"/"));
        } catch(URISyntaxException|IllegalArgumentException e) {
            throw new IOException("请填写已有 HTTPS 文件夹地址，账号与密码单独填写");
        }
    }
    private static void upload(Options o,File file,String name,String mime) throws IOException {
        URL url=new URL(o.directory,Uri.encode(name));
        HttpsURLConnection conn=(HttpsURLConnection)url.openConnection();
        conn.setRequestMethod("PUT");
        conn.setInstanceFollowRedirects(false);
        conn.setConnectTimeout(12000);
        conn.setReadTimeout(30000);
        conn.setDoOutput(true);
        conn.setFixedLengthStreamingMode(file.length());
        conn.setRequestProperty("If-None-Match","*");
        conn.setRequestProperty("Content-Type",mime);
        if(!o.user.isEmpty()) conn.setRequestProperty("Authorization","Basic "+
            Base64.encodeToString((o.user+":"+o.password).getBytes(StandardCharsets.UTF_8),Base64.NO_WRAP));
        try {
            try(InputStream in=new FileInputStream(file); OutputStream out=conn.getOutputStream()) {
                Library.copy(in,out,Long.MAX_VALUE);
            }
            int code=conn.getResponseCode();
            if(code==412) throw new IOException("目标已有同名文件，未覆盖");
            if(code<200||code>=300) throw new IOException("上传失败，服务器返回 "+code);
        } finally { conn.disconnect(); }
    }
}

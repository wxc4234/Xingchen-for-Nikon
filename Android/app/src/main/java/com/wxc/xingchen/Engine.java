package com.wxc.xingchen;

import android.graphics.*;
import android.media.ExifInterface;
import java.io.*;
import java.util.Locale;

final class Engine {
    static { System.loadLibrary("xingchen"); }
    static native String[] rawInfo(String file);
    static native byte[] embedded(String file,int edge);
    private static native Bitmap develop(String file,int edge,int ev,int warmth,int tint,int noise,boolean recover,
                                         String tiff,int orientation) throws IOException;
    static native float[] makeLut(float[] spec);
    private static native boolean adjust(Bitmap in,Bitmap out,float[] params,float[] table,int order);
    private static final Object RAW_LOCK=new Object();
    final Films films;
    Engine(Films styles) { films=styles; }

    static boolean tiff(Shot shot,Edit e,File dest) throws IOException {
        synchronized (RAW_LOCK) {
            develop(shot.file.getAbsolutePath(),0,e.raw[0],e.raw[1],e.raw[2],e.raw[3],e.recover,
                dest.getAbsolutePath(),shot.direction);
        }
        return dest.length()>152;
    }

    static Bitmap blank(int w,int h) {
        if(w<1||h<1||(long)w*h>72000000L) throw new IllegalArgumentException("图片尺寸过大，请降低导出尺寸");
        Bitmap b=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);
        b.setHasAlpha(false);
        return b;
    }
    static Bitmap fit(Bitmap image,int edge) {
        if(image==null || edge<=0) return image;
        float scale=edge/(float)Math.max(image.getWidth(),image.getHeight());
        if(scale>=1) return image;
        return Bitmap.createScaledBitmap(image,Math.max(1,Math.round(image.getWidth()*scale)),
            Math.max(1,Math.round(image.getHeight()*scale)),true);
    }

    static Bitmap bitmap(File file,byte[] data,int edge) throws IOException {
        BitmapFactory.Options opt=new BitmapFactory.Options();
        opt.inJustDecodeBounds=true;
        String path=file==null?null:file.getAbsolutePath();
        if(data!=null) BitmapFactory.decodeByteArray(data,0,data.length,opt);
        else if(file!=null) BitmapFactory.decodeFile(path,opt);
        int w=opt.outWidth,h=opt.outHeight;
        if(w<=0||h<=0||w>70000||h>70000) throw new IOException("读不到图像，请检查文件或尝试原件");
        int div=1;
        if(edge>0) while(Math.max(w,h)/(div*2)>=edge) div*=2;
        if((long)(w/div)*(h/div)>72000000L) throw new IOException("原片尺寸较大，请缩小导出");
        opt.inSampleSize=div;
        opt.inJustDecodeBounds=false;
        opt.inPreferredConfig=Bitmap.Config.ARGB_8888;
        opt.inPreferredColorSpace=ColorSpace.get(ColorSpace.Named.SRGB);
        Bitmap image=data==null?BitmapFactory.decodeFile(path,opt):BitmapFactory.decodeByteArray(data,0,data.length,opt);
        if(image==null) throw new IOException("图片解码失败");
        Bitmap smaller=fit(image,edge);
        if(smaller!=image) image.recycle();
        if(smaller.getConfig()!=Bitmap.Config.ARGB_8888 || smaller.hasAlpha()) {
            Bitmap solid=blank(smaller.getWidth(),smaller.getHeight());
            Canvas canvas=new Canvas(solid);
            canvas.drawColor(Color.WHITE);
            canvas.drawBitmap(smaller,0,0,null);
            smaller.recycle();
            return solid;
        }
        return smaller;
    }

    static Bitmap orient(Bitmap result,int orientation) {
        Matrix m=new Matrix();
        switch(orientation) {
            case 2: m.setScale(-1,1); break;
            case 3: m.setRotate(180); break;
            case 4: m.setScale(1,-1); break;
            case 5: m.setRotate(90); m.postScale(-1,1); break;
            case 6: m.setRotate(90); break;
            case 7: m.setRotate(-90); m.postScale(-1,1); break;
            case 8: m.setRotate(-90); break;
            default: return result;
        }
        Bitmap rotated=Bitmap.createBitmap(result,0,0,result.getWidth(),result.getHeight(),m,true);
        if(rotated!=result) result.recycle();
        return rotated;
    }

    static Bitmap source(Shot shot,Edit edit,int edge) throws IOException {
        String path=shot.file.getAbsolutePath();
        Bitmap result;
        if(shot.raw && !edit.camera) {
            synchronized(RAW_LOCK) {
                result=develop(path,edge,edit.raw[0],edit.raw[1],edit.raw[2],edit.raw[3],edit.recover,null,shot.direction);
            }
            if(result==null) throw new IOException("此原片暂时无法显影，可切换机内色彩或导出原件");
        } else if(shot.raw) {
            byte[] data=embedded(path,edge);
            if(data==null) {
                try { data=new ExifInterface(path).getThumbnail(); } catch(Exception ignored) {}
            }
            if(data==null) throw new IOException("原片没有可读取的机内预览");
            result=bitmap(null,data,edge);
        } else result=bitmap(shot.file,null,edge);
        return orient(result,shot.direction);
    }

    static Bitmap thumb(Shot shot,int side) throws IOException {
        Edit e=new Edit();
        if(shot.raw) {
            e.camera=true;
            try { return source(shot,e,side); } catch(IOException ex) { e.camera=false; }
        }
        return source(shot,e,side);
    }

    // 在一个目标位图上完成旋转、镜像、水平校正和任意裁切。预览和原尺寸渲染共用归一化画框。
    static Bitmap layout(Bitmap in,Edit e,boolean choosing) {
        int w=in.getWidth(), h=in.getHeight();
        int rw=e.turns%2==0?w:h, rh=e.turns%2==0?h:w;
        RectF box=choosing?new RectF(0,0,1,1):e.crop;
        if(e.turns==0 && !e.mirror && e.straight==0 && box.left==0 && box.top==0 && box.right==1 && box.bottom==1) return in;
        int l=Math.min(rw-1,Math.max(0,Math.round(box.left*rw)));
        int t=Math.min(rh-1,Math.max(0,Math.round(box.top*rh)));
        int dw=Math.max(1,Math.round(box.right*rw)-l), dh=Math.max(1,Math.round(box.bottom*rh)-t);
        Bitmap target=blank(dw,dh);
        float angle=e.straight/10f;
        double a=Math.toRadians(Math.abs(angle));
        float zoom=(float)(Math.cos(a)+Math.sin(a)*Math.max(rh/(double)rw,rw/(double)rh));
        Canvas canvas=new Canvas(target);
        canvas.translate(rw*.5f-l,rh*.5f-t);
        canvas.rotate(angle);
        canvas.scale(e.mirror?-zoom:zoom,zoom);
        canvas.rotate(e.turns*90);
        canvas.drawBitmap(in,-w*.5f,-h*.5f,new Paint(Paint.FILTER_BITMAP_FLAG));
        return target;
    }

    static float[] settings(Edit e,Tone tone,Edit decoded) {
        float[] k=new float[18];
        for(int i=0;i<e.knobs.length;i++) {
            float value=e.knobs[i]/100f;
            if(e.auto && tone!=null) value+=tone.add[i]*(e.autoMix/100f)*(e.film.isEmpty()?1:.75f);
            k[i]=value;
        }
        // 拖动 RAW 控件时复用最近一张已显影的位图。松手后重走真实传感器解码。
        if(decoded!=null && !decoded.camera && !e.camera) {
            k[0]+=(e.raw[0]-decoded.raw[0])/100f;
            k[9]+=(e.raw[1]-decoded.raw[1])/100f;
            k[10]+=(e.raw[2]-decoded.raw[2])/100f;
            k[15]+=(e.raw[3]-decoded.raw[3])/100f;
        }
        k[17]=e.mix/100f;
        return k;
    }

    Bitmap grade(Bitmap photo,Edit e,Tone tone,Edit decoded) throws IOException {
        float[] k=settings(e,tone,decoded);
        boolean active=!e.film.isEmpty() && e.mix!=0;
        for(int i=0;i<17;i++) active|=k[i]!=0;
        if(!active) return photo;
        Films.Lut table=films.lut(e.film);
        Bitmap output=blank(photo.getWidth(),photo.getHeight());
        if(!adjust(photo,output,k,table==null?null:table.rgb,table==null?0:table.size))
            throw new IOException("调色失败，请尝试降低分辨率");
        return output;
    }

    Bitmap compose(Bitmap photo,Shot shot,Edit e,Tone tone,Edit decoded,boolean choosing,boolean release) throws IOException {
        Bitmap view=layout(photo,e,choosing);
        if(release && view!=photo) photo.recycle();
        Bitmap graded=grade(view,e,tone,decoded);
        if((release||view!=photo) && graded!=view) view.recycle();
        if(choosing || (e.border==0 && e.mark==0)) return graded;
        Bitmap done=Frames.draw(graded,shot,e);
        if(graded!=done && (release||graded!=photo)) graded.recycle();
        return done;
    }

    Bitmap export(Shot shot,Edit e,int edge) throws IOException {
        Bitmap photo=source(shot,e,edge);
        Tone tone=e.auto?Tone.measure(photo):null;
        return compose(photo,shot,e,tone,e,false,true);
    }
}

package com.wxc.xingchen;

import android.graphics.*;
import android.media.FaceDetector;
import java.util.Arrays;

final class Tone {
    final float[] add = new float[17];
    String summary;
    float face, eyeFraction, faceX, faceY;
    private static float limit(float v,float lo,float hi) { return Math.max(lo,Math.min(hi,v)); }

    static Tone measure(Bitmap photo) {
        Tone result=new Tone();
        float scale=Math.min(1,440f/Math.max(photo.getWidth(),photo.getHeight()));
        int w=Math.max(2,Math.round(photo.getWidth()*scale)&~1), h=Math.max(2,Math.round(photo.getHeight()*scale));
        Bitmap small=Bitmap.createScaledBitmap(photo,w,h,true);
        int[] pixels=new int[w*h], hist=new int[256];
        small.getPixels(pixels,0,w,0,0,w,h);
        int neutral=0,deep=0,clipped=0;
        float rb=0,mg=0,color=0;
        for(int i=0;i<pixels.length;i++) {
            int v=pixels[i], r=Color.red(v), g=Color.green(v), b=Color.blue(v);
            int y=(54*r+183*g+19*b+128)>>8;
            pixels[i]=y;
            hist[y]++;
            if(y<=38) deep++;
            if(y>=250) clipped++;
            int spread=Math.max(r,Math.max(g,b))-Math.min(r,Math.min(g,b));
            color+=spread;
            if(spread<21 && y>85 && y<224) {
                neutral++;
                rb+=r-b;
                mg+=(r+b)*.5f-g;
            }
        }
        int n=w*h;
        float dark=deep/(float)n,hot=clipped/(float)n;
        float low=pct(hist,n,.08f),mid=pct(hist,n,.50f),high=pct(hist,n,.92f),white=pct(hist,n,.985f);
        float face=faceLevel(small,pixels,w,h,result);
        result.face=face;
        if(small!=photo) small.recycle();
        // 识别主体明暗与整体反差，先保护场景基调，再做幅度有限的校正。
        boolean portrait=face>0, backlit=portrait && face<.49f && high>face+.28f;
        boolean night=!portrait && (mid<.18f || (mid<.30f && dark>.36f));
        boolean bright=mid>.68f, flat=high-low<.47f;
        float[] k=result.add;
        if(portrait) {
            result.summary=backlit?"逆光人像 · 提升暗部，保护背景":"人像 · 按面部亮度微调";
            k[1]=limit((.60f-face)*.88f,-.16f,.28f);
            k[4]=backlit?.46f:limit((.54f-face)*.65f+.05f,0,.27f);
            k[3]=backlit?-.32f:-.09f;
        } else if(night) {
            result.summary="夜景 · 保留暗部，缓和灯光";
            k[4]=.08f; k[1]=.045f; k[3]=-.16f; k[15]=.1f;
        } else if(bright) {
            result.summary="明亮场景 · 保持通透，收住亮部";
            k[3]=-.16f;
            k[1]=-.04f;
        } else {
            result.summary=flat?"低对比 · 拉开层次":high-low>.8f?"大光比 · 平衡明暗":mid<.36f?
                "弱光 · 适度提亮中间调":"自然光 · 保留自然色彩";
            k[1]=limit((.47f-mid)*.67f,-.105f,.22f);
            k[4]=limit((.22f-low)*1.25f,0,.32f);
            k[3]=-limit((high-.72f)*.9f,0,.24f);
        }
        if(!night && flat) { k[2]=limit((.68f-high+low)*.65f,.065f,.26f); k[5]=-.1f; }
        if(white>.945f || hot>.01f) {
            k[3]-=limit((white-.92f)*1.5f+hot*.5f,.04f,.19f);
            k[6]=-.055f;
        } else if(!night && white<.84f) k[6]=.12f;
        k[8]=limit((.28f-color/(255*n))*.62f,-.04f,portrait?.075f:.13f);
        if(neutral>n*.08f && !night) {
            k[9]=limit(-rb/neutral/150f,-.06f,.06f);
            k[10]=limit(-mg/neutral/120f,-.05f,.05f);
        }
        return result;
    }

    private static float pct(int[] hist,int n,float portion) {
        int count=0;
        for(int i=0;i<256;i++) if((count+=hist[i])>=n*portion) return i/255f;
        return 1;
    }

    // 只取人脸范围的亮度中值。检测失败或该设备缺少检测器时按场景统计处理。
    private static float faceLevel(Bitmap small,int[] y,int w,int h,Tone result) {
        if(w<48 || h<48) return -1;
        Bitmap rgb=null;
        try {
            rgb=small.copy(Bitmap.Config.RGB_565,false);
            FaceDetector.Face[] faces=new FaceDetector.Face[5];
            int count=new FaceDetector(w,h,faces.length).findFaces(rgb,faces);
            float best=-1,light=-1;
            for(int i=0;i<count;i++) {
                FaceDetector.Face f=faces[i];
                float d=f.eyesDistance();
                if(f.confidence()<.45f || d<Math.max(best,w*.035f)) continue;
                PointF p=new PointF();
                f.getMidPoint(p);
                int[] hist=new int[256];
                int n=0;
                for(int row=Math.max(0,(int)(p.y-.48f*d));row<Math.min(h,p.y+1.02f*d);row++)
                    for(int x=Math.max(0,(int)(p.x-.78f*d));x<Math.min(w,p.x+.78f*d);x++) {
                        hist[y[row*w+x]]++; n++;
                    }
                if(n>12) {
                    best=d; light=pct(hist,n,.56f);
                    result.eyeFraction=d/w;
                    result.faceX=p.x/w;
                    result.faceY=p.y/h;
                }
            }
            return light;
        } catch (RuntimeException | LinkageError ignored) { return -1; }
        finally { if (rgb!=null && rgb!=small) rgb.recycle(); }
    }
}

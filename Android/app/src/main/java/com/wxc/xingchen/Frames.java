package com.wxc.xingchen;

import android.graphics.*;
import android.content.Context;
import java.util.ArrayList;
import java.util.List;

final class Frames {
    private static final int BLACK=0xff111114, PAPER=0xfffaf9f6;
    private static final Typeface BOLD=Typeface.create("sans-serif",Typeface.BOLD);
    private static final Typeface MEDIUM=Typeface.create("sans-serif-medium",Typeface.NORMAL);
    private static final Typeface BRAND=Typeface.create("sans-serif-black",Typeface.ITALIC);
    static final String[] FONTS={"经典","手记","杂志","胶片","奶酪","竞速","像素","星轨","夏日"};
    static final String[] COLORS={"月白","奶油","明黄","胶片橙","樱花","冰蓝"};
    static final int[] INKS={0xffffffff,0xffffeac3,0xffffda3f,0xffffa269,0xffffcbdf,0xffb5ebff};
    private static final String[] NAMES={"","Kalam-Bold","DMSerifDisplay-Italic","SpaceMono-Bold",
        "Itim-Regular","BebasNeue-Regular","VT323-Regular","Audiowide-Regular","Pacifico-Regular","Kalam-Regular"};
    private static final Typeface[] FACES=new Typeface[NAMES.length];
    private static final float[] CAPS={.72f,.76f,.66f,.70f,.635f,.7f,.56f,.70f,.84f,.739f};
    static synchronized void install(Context ctx) {
        if(FACES[0]!=null) return;
        for(int i=1;i<NAMES.length;i++) FACES[i]=Typeface.createFromAsset(ctx.getAssets(),"fonts/"+NAMES[i]+".ttf");
        FACES[0]=MEDIUM;
    }
    static Typeface font(int face,boolean title) {
        Typeface f=FACES[face==8&&!title?9:face];
        return f==null?MEDIUM:f;
    }
    private static float factor(int face,boolean title) { return .72f/CAPS[face==8&&!title?9:face]; }
    private static int ink(Edit e) {
        if(e.mark!=2) return INKS[e.ink];
        return new int[]{BLACK,0xff794a27,0xff9c7000,0xffae4e13,0xffa24167,0xff286888}[e.ink];
    }
    private static Paint paint() { return new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG); }
    static String body(Shot s, Edit e) { return e.showBody?(e.body.isEmpty()?s.camera():e.body):""; }
    static String specs(Shot s, Edit e) { return e.showSpecs?(e.specs.isEmpty()?s.spec():e.specs):""; }

    static List<String> lines(Shot s,Edit e) {
        List<String> values=new ArrayList<>();
        String camera=body(s,e), params=specs(s,e);
        if(!camera.isEmpty()) values.add(camera);
        if(!params.isEmpty()) values.add(params);
        if(e.showLens&&!s.lens.isEmpty()) values.add(s.lens);
        String date=e.showDate?s.date("yyyy.MM.dd"):"";
        String footer=e.text+(date.isEmpty()||e.text.isEmpty()?"":"  ·  ")+date;
        if(!footer.isEmpty()) values.add(footer);
        return values;
    }

    static Bitmap draw(Bitmap image,Shot shot,Edit e) {
        Bitmap layer=e.border!=0?border(image,shot,e):image;
        if(e.mark==0) return layer;
        List<String> words=lines(shot,e);
        Bitmap done=e.mark<=3?card(layer,shot,e,words):overlay(layer,e,words);
        if(layer!=image && layer!=done) layer.recycle();
        return done;
    }

    static Bitmap border(Bitmap b,Shot shot,Edit e) {
        int w=b.getWidth(),h=b.getHeight();
        float u=Math.min(w,h);
        int pad=Math.max(1,Math.round(u*e.borderWidth/100f));
        int x=e.border==5?0:pad,y=e.border==5?2*pad:pad;
        int extra=e.border==3?(int)(u*.105f):e.border==4?(int)(u*.175f):0;
        Bitmap out=Engine.blank(w+x*2,h+y*2+extra);
        Canvas c=new Canvas(out);
        c.drawColor(e.border==2||e.border==5?BLACK:e.border==4?0xfff5efe2:Color.WHITE);
        c.drawBitmap(b,x,y,null);
        if(extra!=0) {
            Paint p=paint();
            p.setColor(BLACK);
            float cy=h+y+(extra+y)*.5f;
            if(e.border==3) {
                String camera=body(shot,e);
                String specs=specs(shot,e);
                float left=Math.max(x,u*.035f),right=out.getWidth()-left;
                if(!camera.isEmpty() && !specs.isEmpty()) {
                    title(c,p,camera,left,cy,u*.048f,(right-left)*.415f,Paint.Align.LEFT);
                    p.setColor(0xffc2c0b8);
                    c.drawRect(left+(right-left)*.45f,cy-u*.03f,left+(right-left)*.45f+Math.max(1,u*.0015f),cy+u*.03f,p);
                }
                p.setColor(BLACK);
                if(camera.isEmpty()||specs.isEmpty()) {
                    title(c,p,camera+specs,out.getWidth()/2f,cy,u*.042f,right-left,Paint.Align.CENTER);
                } else {
                    line(c,p,specs,right,cy,u*.031f,(right-left)*.52f,MEDIUM,Paint.Align.RIGHT);
                }
            } else {
                String message=e.text.isEmpty()?shot.date("yyyy  /  MM  /  dd"):e.text;
                if(message.isEmpty()) message=shot.camera();
                line(c,p,message,out.getWidth()/2f,cy,u*.048f,w*.92f,Typeface.SERIF,Paint.Align.CENTER);
            }
        }
        return out;
    }

    // 背景来自同一张已调色的照片。先在低分辨率上做三次可分离盒式模糊，避免大图反复分配。
    private static void backdrop(Canvas canvas,Bitmap photo,Edit e) {
        int cw=canvas.getWidth(),ch=canvas.getHeight();
        float factor=164f/Math.max(cw,ch);
        int w=Math.max(2,Math.round(cw*factor)), h=Math.max(2,Math.round(ch*factor));
        Bitmap small=Engine.blank(w,h);
        float z=Math.max(w/(float)photo.getWidth(),h/(float)photo.getHeight());
        float dx=(w-photo.getWidth()*z)/2,dy=(h-photo.getHeight()*z)/2;
        Paint p=paint();
        new Canvas(small).drawBitmap(photo,null,new RectF(dx,dy,w-dx,h-dy),p);
        int[] in=new int[w*h],out=new int[w*h];
        small.getPixels(in,0,w,0,0,w,h);
        int r=Math.max(1,Math.round(Math.min(w,h)*e.blur/1000f));
        for(int i=0;i<3;i++) {
            blur(in,out,w,h,r);
            blur(out,in,h,w,r);
        }
        small.setPixels(in,0,w,0,0,w,h);
        canvas.drawBitmap(small,null,new Rect(0,0,cw,ch),p);
        small.recycle();
        canvas.drawColor(0x54000000);
        p.setShader(new LinearGradient(0,ch*.62f,0,ch,0x00000000,0x38000000,Shader.TileMode.CLAMP));
        canvas.drawRect(0,0,cw,ch,p);
    }
    private static void blur(int[] src,int[] dst,int w,int h,int r) {
        int div=2*r+1;
        for(int row=0;row<h;row++) {
            int red=0,g=0,b=0,base=row*w;
            for(int k=-r;k<=r;k++) {
                int v=src[base+Math.max(0,Math.min(w-1,k))];
                red+=Color.red(v); g+=Color.green(v); b+=Color.blue(v);
            }
            for(int x=0;x<w;x++) {
                dst[x*h+row]=Color.rgb(red/div,g/div,b/div);
                int from=src[base+Math.max(0,x-r)],to=src[base+Math.min(w-1,x+r+1)];
                red+=Color.red(to)-Color.red(from); g+=Color.green(to)-Color.green(from); b+=Color.blue(to)-Color.blue(from);
            }
        }
    }

    private static Bitmap card(Bitmap b,Shot shot,Edit e,List<String> lines) {
        float w=b.getWidth(),h=b.getHeight(),u=Math.min(w,h*1.3f);
        float font=u*e.size/100f;
        float top=.105f*u*e.matte/100f, side=.095f*u*e.matte/100f;
        float gap=font*.036f;
        float footer=lines.isEmpty()?top:gap+font*(.063f+.053f*(lines.size()-1))+.045f*u*e.matte/100f;
        float aspect=Edit.ASPECT[e.format];
        if(aspect==0) aspect=w/h;
        float ow=Math.max(w+side*2,(h+top+footer)*aspect),oh=ow/aspect;
        // 极端横竖比组合限制输出面积，确保整张作品完整且不会因背景耗尽内存。
        float shrink=Math.min(1f,(float)Math.sqrt(35000000f/(ow*oh)));
        Bitmap out=Engine.blank(Math.max(1,Math.round(ow*shrink)),Math.max(1,Math.round(oh*shrink)));
        Canvas c=new Canvas(out);
        if(e.mark==1) backdrop(c,b,e); else c.drawColor(e.mark==2?PAPER:BLACK);
        c.scale(shrink,shrink);
        float x=(ow-w)*.5f,y=top+(oh-top-h-footer)*.5f;
        RectF rect=new RectF(x,y,x+w,y+h);
        Paint p=paint();
        float radius=e.mark==1?u*.031f:0;
        if(e.mark==1) {
            p.setColor(0xff161618);
            p.setShadowLayer(.045f*u,0,.016f*u,0xb0000000);
            c.drawRoundRect(rect,radius,radius,p);
            p.clearShadowLayer();
        }
        c.save();
        if(radius>0) {
            Path path=new Path();
            path.addRoundRect(rect,radius,radius,Path.Direction.CW);
            c.clipPath(path);
        }
        c.drawBitmap(b,null,rect,p);
        c.restore();
        p.setColor(ink(e));
        p.setAlpha(e.opacity*255/100);
        if(e.mark==1) p.setShadowLayer(.008f*u,0,.001f*u,0x60000000);
        float cy=y+h+gap+.0315f*font;
        for(int i=0;i<lines.size();i++) {
            String word=lines.get(i);
            if(i==0 && word.equals(body(shot,e))) {
                title(c,p,word,ow*.5f,cy,font*.050f,Math.min(ow*.9f,w*1.25f),Paint.Align.CENTER,e.font);
            } else {
                line(c,p,word,ow*.5f,cy,font*(i<=1?.04f:.033f)*factor(e.font,false),
                    Math.min(ow*.92f,w*1.3f),font(e.font,false),Paint.Align.CENTER);
            }
            cy+=font*(i==0?.058f:.05f);
        }
        return out;
    }

    private static Bitmap overlay(Bitmap b,Edit e,List<String> lines) {
        if(e.mark==5) {
            lines=new ArrayList<>();
            lines.add(e.text.isEmpty()?"星辰":e.text);
        }
        if(lines.isEmpty()) return b;
        Bitmap out=b.copy(Bitmap.Config.ARGB_8888,true);
        Canvas c=new Canvas(out);
        float w=c.getWidth(),h=c.getHeight(),u=Math.min(w,h),font=u*.034f*e.size/100f;
        Paint p=paint();
        p.setColor(ink(e));
        p.setAlpha(e.opacity*255/100);
        p.setShadowLayer(font*.28f,0,font*.045f,0xd0000000);
        Paint.Align align=Paint.Align.values()[e.position];
        float x=e.position==0?.046f*u:e.position==1?w*.5f:w-.046f*u;
        float y=h-.052f*u-(lines.size()-1)*font*1.35f;
        for(int i=0;i<lines.size();i++) {
            if(i==0 && e.mark!=5) title(c,p,lines.get(i),x,y,font*1.17f,w-.09f*u,align,e.font);
            else line(c,p,lines.get(i),x,y,font*factor(e.font,e.mark==5),w-.09f*u,font(e.font,e.mark==5),align);
            y+=font*1.35f;
        }
        return out;
    }

    private static void title(Canvas c,Paint p,String text,float x,float y,float size,float max,Paint.Align align) {
        title(c,p,text,x,y,size,max,align,0);
    }
    private static void title(Canvas c,Paint p,String text,float x,float y,float size,float max,Paint.Align align,int index) {
        Typeface model=font(index,true);
        float fontSize=size*factor(index,true);
        if(!text.startsWith("Nikon ")) { line(c,p,text,x,y,fontSize,max,index==0?BOLD:model,align); return; }
        String right=text.substring(6);
        boolean z=right.startsWith("Z ");
        if(z) right=right.substring(2);
        p.setTypeface(BRAND);
        p.setTextSize(size);
        float brand=p.measureText("Nikon");
        p.setTypeface(model); p.setTextSize(fontSize);
        float width=brand+size*(z?1.06f:.29f)+p.measureText(right);
        float f=Math.min(1,max/Math.max(1,width));
        float left=x-(align==Paint.Align.CENTER?.5f:align==Paint.Align.RIGHT?1:0)*width*f;
        c.save(); c.translate(left,y); c.scale(f,f);
        line(c,p,"Nikon",0,0,size,width,BRAND,Paint.Align.LEFT);
        if(z) {
            float off=brand+size*.28f;
            p.setStyle(Paint.Style.STROKE);
            p.setStrokeWidth(size*.04f);
            Path path=new Path();
            float[] points={0,-.34f,.54f,-.34f,.165f,.25f,.51f,.25f,.46f,.34f,-.085f,.34f,.29f,-.25f,-.045f,-.25f};
            path.moveTo(off+points[0]*size,points[1]*size);
            for(int j=2;j<points.length;j+=2) path.lineTo(off+points[j]*size,points[j+1]*size);
            path.close();
            c.drawPath(path,p);
            p.setStyle(Paint.Style.FILL);
        }
        line(c,p,right,brand+size*(z?1.06f:.29f),0,fontSize,width,model,Paint.Align.LEFT);
        c.restore();
    }
    private static void line(Canvas c,Paint p,String text,float x,float y,float size,float max,Typeface face,Paint.Align a) {
        p.setTextAlign(a); p.setTypeface(face); p.setTextSize(size);
        float width=p.measureText(text);
        if(width>max) p.setTextSize(size*max/width);
        Rect bounds=new Rect();
        p.getTextBounds(text,0,text.length(),bounds);
        c.drawText(text,x,y-bounds.exactCenterY(),p);
    }
}

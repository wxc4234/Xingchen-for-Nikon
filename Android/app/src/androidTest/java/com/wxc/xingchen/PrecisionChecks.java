package com.wxc.xingchen;

import android.content.Context;
import android.graphics.*;
import java.io.InputStream;
import java.util.List;
import java.util.function.Consumer;
import static com.wxc.xingchen.QualityCheck.check;

final class PrecisionChecks {
    static Bitmap sample(Context ctx,int index) throws Exception {
        try (InputStream in=ctx.getAssets().open(Shot.SAMPLES[index])) {
            return Engine.fit(BitmapFactory.decodeStream(in),960);
        }
    }

    private static double coverage(Bitmap mask,int x0,int x1,int y0,int y1) {
        int w=mask.getWidth(),h=mask.getHeight(),total=0,hit=0;
        for(int y=y0*h/100;y<y1*h/100;y++) for(int x=x0*w/100;x<x1*w/100;x++) {
            if(Color.red(mask.getPixel(x,y))>127) hit++;
            total++;
        }
        return hit/(double)total;
    }

    // 用同一张样片在左右两边构造确定的双人场景，验证选中一人不会改动另一张脸。
    private static void checkPair(SceneVision vision,Bitmap portrait,Consumer<String> log) throws Exception {
        Bitmap pair=Engine.blank(960,720);
        Canvas canvas=new Canvas(pair);
        Paint paint=new Paint(Paint.FILTER_BITMAP_FLAG);
        canvas.drawBitmap(portrait,null,new Rect(0,0,480,720),paint);
        canvas.drawBitmap(portrait,null,new Rect(480,0,960,720),paint);
        for (int kind:new int[]{LocalEdits.FACE,LocalEdits.SKIN,LocalEdits.PERSON}) {
            List<LocalEdits.Layer> options=vision.select(pair,kind);
            log.accept("Pair "+LocalEdits.NAMES[kind]+" count "+options.size());
            check(options.size()==2,"two distinct options "+kind);
            for (int i=0;i<2;i++) {
                Bitmap mask=options.get(i).raster(480,360);
                int offset=i*50;
                double own=coverage(mask,offset+18,offset+30,25,42);
                double other=coverage(mask,68-offset,80-offset,25,42);
                check(own>.12 && other<.01,"targeted left-to-right "+kind+" own "+own+" other "+other);
                mask.recycle();
            }
        }
        List<LocalEdits.Layer> subjects=vision.select(pair,LocalEdits.PERSON);
        Bitmap left=subjects.get(0).raster(320,240);
        Bitmap right=subjects.get(1).raster(320,240);
        Bitmap backdrop=vision.select(pair,LocalEdits.BACKGROUND).get(0).raster(320,240);
        int error=0;
        for(int y=0;y<240;y++) for(int x=0;x<320;x++) {
            int total=Color.red(left.getPixel(x,y))+Color.red(right.getPixel(x,y))+Color.red(backdrop.getPixel(x,y));
            error+=Math.abs(total-255);
        }
        log.accept("Pair mean coverage error "+error/(double)(320*240));
        check(error<2*320*240,"two people and the background cover the image once");
        left.recycle();right.recycle();backdrop.recycle();pair.recycle();
    }

    static void run(Context ctx,Consumer<String> log) throws Exception {
        Engine engine=new Engine(new Films(ctx));
        LocalEdits local=new LocalEdits();
        LocalEdits.Layer paint=new LocalEdits.Layer(LocalEdits.BRUSH);
        paint.ev=100;paint.feather=0;
        check(!paint.active(), "unused brush");
        paint.invertSelection();
        check(paint.active() && paint.raster(24,24).getPixel(12,12)==Color.WHITE, "inverse after removing last stroke");
        paint.invertSelection();
        LocalEdits.Stroke path=new LocalEdits.Stroke(false,220);
        path.points.add(new PointF(.2f,.25f));path.points.add(new PointF(.5f,.25f));
        paint.strokes.add(path);
        LocalEdits.Stroke eraser=new LocalEdits.Stroke(true,80);
        eraser.points.add(new PointF(.45f,.25f));paint.strokes.add(eraser);
        local.layers.add(paint);
        for (int n:new int[]{160,640}) {
            Bitmap src=Engine.blank(n,n);
            src.eraseColor(Color.rgb(98,98,98));
            Bitmap altered=local.apply(src);
            check(Color.red(altered.getPixel(n/4,n/4))>100,"brush");
            check(src.getPixel(0,0)==altered.getPixel(n*45/100,n/4),"erase");
            check(src.getPixel(0,0)==altered.getPixel(n/4,n*3/4),"unaffected");
            LocalEdits.Layer inverse=paint.copy();
            inverse.invertSelection();
            Bitmap opposite=inverse.raster(n,n);
            check(Color.red(opposite.getPixel(n/4,n/4))==0 && Color.red(opposite.getPixel(n*45/100,n/4))==255 &&
                Color.red(opposite.getPixel(n/4,n*3/4))==255,"invert completed brush and eraser");
            inverse.invertSelection();
            check(!paint.strokes.get(0).erase && paint.raster(n,n).sameAs(inverse.raster(n,n)),"double invert and snapshot");
            Edit turn=new Edit();
            turn.turns=1; turn.mirror=true;
            check(Engine.layout(altered,turn,false).getPixel(n/4,n/4)==altered.getPixel(n/4,n/4),"rotate, mirror");
        }
        Bitmap split=Engine.blank(200,200);
        split.eraseColor(Color.RED);
        Paint blue=new Paint();
        blue.setColor(Color.BLUE);
        new Canvas(split).drawRect(100,0,200,200,blue);
        local.fixes.add(new LocalEdits.Fix(.25f,.6f,.8f,.6f,40));
        check(local.apply(split).getPixel(50,120)==Color.BLUE,"spot source");
        LocalEdits.Fix fix=local.fixes.get(0);
        check(fix.hitsSample(.8f,.6f,320,640,14) && !fix.hitsSample(.25f,.6f,320,640,14),"sample handle");
        LocalEdits.Fix moved=fix.resampled(.3f,.6f,320,640);
        check(moved.x==fix.x && moved.y==fix.y && moved.radius==fix.radius && fix.sx==.8f,"resample retains target");
        local.fixes.set(0,moved);
        check(local.apply(split).getPixel(50,120)==Color.RED,"changed sampling location");
        Edit source=new Edit();
        source.local=local; source.vertical=45;source.horizontal=-30;
        source.pro=new ProColor();
        source.pro.values[4]=60;
        org.json.JSONArray values=new org.json.JSONArray(source.pro.values);
        check(ProColor.read(values.put(47,2))==null, "invalid skin switch");
        check(ProColor.read(values.put(47,1).put(37,-1))==null, "negative color grading saturation");
        check(ProColor.read(values.put(37,0).put(10,"50"))==null, "no string to integer coercion");
        check(ProColor.read(values.put(10,.5))==null, "no fractional integer coercion");
        Edit dest=new Edit();
        dest.paste(source,true,true);
        check(dest.local==null && dest.vertical==0 && dest.horizontal==0 && dest.pro.same(source.pro),"paste keeps geometry");
        Edit copy=Edit.read(source.json());
        check(copy.local!=null && copy.local.fixes.size()==1 && copy.local.layers.get(0).strokes.size()==2,"local reopen");
        check(copy.pro.same(source.pro) && copy.vertical==45 && copy.horizontal==-30,"pro reopen");
        check(Engine.layout(split,copy,false).getWidth()==200,"keystone");
        String key = source.previewKey();
        check(key.length()==64 && key.equals(copy.previewKey()) && key.equals(source.copy().previewKey()),"stable preview key");
        copy.local.layers.get(0).invertSelection();
        check(!key.equals(copy.previewKey()),"invalidate brush preview");
        copy.local.layers.get(0).invertSelection();
        check(key.equals(copy.previewKey()),"reusable undo key");
        copy.local.fixes.get(0).sx=.25f;
        check(!key.equals(copy.previewKey()),"invalidate spot preview");
        int[] ids={0,1,2,24,28,31,34,37,39,41,43};
        for (int i:ids) {
            ProColor pro=new ProColor();pro.values[i]=17;
            check(!java.util.Arrays.equals(pro.table(),new ProColor().table()),"channel "+i);
            for (float c:pro.table()) check(c>=0 && c<=1,"range");
        }
        log.accept("Brush, erase, sampling, geometry, palette, non-destructive copy passed");
        Bitmap portrait=sample(ctx,1);
        try (SceneVision vision=new SceneVision(ctx)) {
            List<SceneVision.Face> faces=vision.faces(portrait);
            check(!faces.isEmpty(),"face required");
            log.accept("Face "+faces.get(0).box+" closed="+faces.get(0).closed());
            check(Boolean.FALSE.equals(faces.get(0).closed()),"open eyes");
            check(vision.faces(split).isEmpty(),"no false face");
            checkPair(vision,portrait,log);
            Bitmap summit=sample(ctx,0);
            for (int k:new int[]{LocalEdits.FACE,LocalEdits.SKIN,LocalEdits.PERSON,LocalEdits.BACKGROUND}) {
                try {
                    vision.select(summit,k);
                    check(false,"no person on snowy mountain "+k);
                } catch (java.io.IOException expected) {
                    check(expected.getMessage().contains("未"),"no selection for non-portrait");
                }
            }
            Bitmap pedestrian=vision.select(sample(ctx,2),LocalEdits.PERSON).get(0).raster(480,600);
            double rider=coverage(pedestrian,32,37,57,63);
            log.accept("No false face or person on Summit.jpg, Coast.jpg back view coverage "+rider);
            check(rider>.55 && coverage(pedestrian,42,58,23,37)<.01,"back view remains selectable");
            pedestrian.recycle();
            int[] hit=new int[5];
            for (int k=0;k<5;k++) {
                Bitmap input=k==LocalEdits.SKY?sample(ctx,2):portrait;
                LocalEdits.Layer layer=vision.select(input,k).get(0);
                Bitmap mask=layer.raster(240,320);
                for (int y=0;y<320;y++) for (int x=0;x<240;x++) if (Color.red(mask.getPixel(x,y))>120) hit[k]++;
                log.accept(LocalEdits.NAMES[k]+" pixels="+hit[k]);
                check(hit[k]>100 && hit[k]<240*320,"nonempty mask "+k);
                LocalEdits edits=new LocalEdits();
                edits.layers.add(layer);
                Edit masked = new Edit();
                masked.local = edits;
                check(masked.previewKey().equals(Edit.read(masked.json()).previewKey()), "mask key after reopen");
                Edit second=masked.copy();
                second.local.layers.get(0).selection(split);
                check(!second.previewKey().equals(masked.previewKey()),"distinct image masks");
                Bitmap adjusted=edits.apply(input);
                check(!adjusted.sameAs(input),"effective adjustment "+k);
                if(k==LocalEdits.FACE) {
                    check(layer.ev==40,"default face exposure");
                    int w=input.getWidth(),h=input.getHeight();
                    Bitmap alpha=layer.raster(w,h);
                    int face=0,gain=0,highlights=0,outside=0,worst=0;
                    for(int y=0;y<h;y+=2) for(int x=0;x<w;x+=2) {
                        int weight=Color.red(alpha.getPixel(x,y)),a=input.getPixel(x,y),b=adjusted.getPixel(x,y);
                        if(weight>190) {
                            face++;gain+=Color.green(b)-Color.green(a);
                            if(Color.red(b)>=254 && Color.red(a)<254) highlights++;
                        } else if(weight==0) {
                            outside++;
                            for(int shift=0;shift<24;shift+=8) worst=Math.max(worst,Math.abs(((a>>shift)&255)-((b>>shift)&255)));
                        }
                    }
                    log.accept("Face +0.40 EV "+face+" mean green lift "+(gain/(double)Math.max(1,face))+
                        " new red highlights "+highlights+" background samples "+outside+" max delta "+worst);
                    check(face>100 && outside>face && gain>face*2 && worst==0 && highlights<face*.001,
                        "face lift preserves background and highlights");
                    // 浅色皮肤的高光需能区分，白色仍为白色，普通局部曝光保持原来的增益。
                    Bitmap ramp=Engine.blank(256,1), bright=Engine.blank(256,1), all=Engine.blank(256,1);
                    all.eraseColor(Color.WHITE);
                    for(int x=0;x<256;x++) ramp.setPixel(x,0,Color.rgb(x,x,x));
                    check(Engine.localize(ramp,bright,all,.4f,0,0,0,true),"fill light ramp");
                    int last=0;
                    for(int x=0;x<256;x++) {
                        int value=Color.red(bright.getPixel(x,0));
                        check(value>=last && value>=x && (x>=254 || value<255),"highlight curve "+x);
                        last=value;
                    }
                    check(Color.red(bright.getPixel(230,0))>230 && Color.red(bright.getPixel(230,0))<250,
                        "retain highlight texture");
                    check(Engine.localize(ramp,bright,all,.4f,0,0,0,false)
                        && Color.red(bright.getPixel(230,0))==255,"manual EV unaffected");
                    ramp.recycle();bright.recycle();all.recycle();
                }
            }
            for(int index:new int[]{2,0}) {
                boolean coast=index==2;
                LocalEdits.Layer layer=vision.select(sample(ctx,index),LocalEdits.SKY).get(0);
                Bitmap mask=layer.raster(480,600);
                double sky=coverage(mask,40,61,coast?23:0,coast?37:5);
                double other=coverage(mask,45,60,coast?54:22,coast?59:35);
                log.accept("Sky mask "+Shot.SAMPLES[index]+" sky "+sky+" sea or mountain "+other);
                check(sky>.88 && other<.04,"sky boundary");
                mask.recycle();
            }
            check(hit[1]<hit[0] && hit[0]<hit[2],"skin excludes features");
            check(!engine.grade(portrait,copy,null,null).sameAs(portrait),"professional output");
        }
    }
}

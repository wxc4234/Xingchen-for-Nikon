package com.wxc.xingchen;

import android.graphics.*;
import android.util.Base64;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.util.ArrayList;
import java.util.List;

final class LocalEdits {
    static final int FACE=0, SKIN=1, PERSON=2, SKY=3, BACKGROUND=4, LINEAR=5, RADIAL=6, BRUSH=7;
    static final String[] NAMES = {"面部补光","皮肤","人物","天空","背景","渐变","圆形","画笔"};
    final List<Layer> layers = new ArrayList<>();
    final List<Fix> fixes = new ArrayList<>();

    // 坐标始终相对于 EXIF 方向校正后的整幅原图，角度和构图在局部渲染后才生效。
    static float clamp(float v) { return Math.max(0, Math.min(1, v)); }
    private static float coordinate(JSONArray a,int i) throws JSONException {
        double d = a.getDouble(i);
        if (!(d>=0 && d<=1)) throw new JSONException("坐标越界");
        return (float)d;
    }
    static final class Fix {
        float x,y,sx,sy;
        int radius;
        Fix(float x,float y,float sx,float sy,int radius) {
            this.x=x;this.y=y;this.sx=sx;this.sy=sy;this.radius=radius;
        }
        Fix copy() { return new Fix(x,y,sx,sy,radius); }

        boolean hitsSample(float u,float v,float width,float height,float tolerance) {
            double source = Math.hypot((u-sx)*width,(v-sy)*height);
            double target = Math.hypot((u-x)*width,(v-y)*height);
            return source <= Math.max(tolerance,radius*Math.min(width,height)/1000f) && source <= target;
        }

        Fix resampled(float u,float v,float width,float height) {
            float edge = radius*Math.min(width,height)/1000f;
            float dx = edge/width, dy = edge/height;
            return new Fix(x,y,Math.max(dx,Math.min(1-dx,u)),Math.max(dy,Math.min(1-dy,v)),radius);
        }
    }

    static final class Stroke {
        final boolean erase;
        final int width;
        final List<PointF> points = new ArrayList<>();
        Stroke(boolean erase,int width) { this.erase=erase;this.width=width; }

        // 只对已经抬笔的轨迹建立索引，撤销和各个预览共用同一份只读点集。
        private String pointKey;
        String pointKey() {
            if (pointKey == null) {
                ByteBuffer buffer = ByteBuffer.allocate(8 * points.size());
                for (PointF p : points) buffer.putFloat(p.x).putFloat(p.y);
                pointKey = Library.hex(Library.digester().digest(buffer.array()));
            }
            return pointKey;
        }
    }

    static final class Layer {
        final int kind;
        byte[] map;
        private String mapKey;
        float x=.5f,y=.35f,bx=.5f,by=.72f;
        int radius=235,feather=24,ev,warmth,saturation,texture;
        boolean inverted;
        final List<Stroke> strokes=new ArrayList<>();

        Layer(int kind) { this.kind=kind; }
        Layer copy() {
            Layer v=new Layer(kind);
            v.x=x;v.y=y;v.bx=bx;v.by=by;
            v.radius=radius;v.feather=feather;v.ev=ev;v.warmth=warmth;v.saturation=saturation;v.texture=texture;
            v.inverted=inverted;
            // 已完成的笔划与灰度图不再修改。撤销快照共享这些数据，避免复制大数组。
            v.map=map;
            v.mapKey=mapKey;
            v.strokes.addAll(strokes);
            return v;
        }

        boolean active() {
            return (kind!=BRUSH || inverted || !strokes.isEmpty()) && (ev!=0 || warmth!=0 || saturation!=0 || texture!=0);
        }

        void selection(Bitmap alpha) throws IOException {
            ByteArrayOutputStream out=new ByteArrayOutputStream();
            if (!alpha.compress(Bitmap.CompressFormat.PNG,100,out)) throw new IOException("无法保存选区");
            setMap(out.toByteArray());
        }

        private void setMap(byte[] image) {
            map = image;
            mapKey = Library.hex(Library.digester().digest(image));
        }

        // 反选包含已完成的加笔和擦除。替换笔划对象，不修改撤销快照共享的数据。
        void invertSelection() {
            inverted=!inverted;
            for(int i=0;i<strokes.size();i++) {
                Stroke old=strokes.get(i);
                Stroke next=new Stroke(!old.erase,old.width);
                next.points.addAll(old.points);
                strokes.set(i,next);
            }
        }

        Bitmap raster(int width,int height) throws IOException {
            float scale=Math.min(1,4096f/Math.max(width,height));
            int w=Math.max(1,Math.round(width*scale)),h=Math.max(1,Math.round(height*scale));
            float unit=Math.min(w,h)/1000f;
            Bitmap mask=Engine.blank(w,h);
            Canvas canvas=new Canvas(mask);
            int bg=inverted?Color.WHITE:Color.BLACK,fg=inverted?Color.BLACK:Color.WHITE;
            canvas.drawColor(bg);
            Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
            float soft=feather*.01f;
            if (kind<LINEAR) {
                if (map==null) throw new IOException("丢失选区，请重新识别");
                Bitmap input=Engine.bitmap(null,map,1024);
                if (inverted) paint.setColorFilter(new ColorMatrixColorFilter(new float[]{
                    -1,0,0,0,255, 0,-1,0,0,255, 0,0,-1,0,255, 0,0,0,1,0
                }));
                canvas.drawBitmap(input,null,new Rect(0,0,w,h),paint);
                input.recycle();
                paint.setColorFilter(null);
            } else if (kind==LINEAR) {
                float a=(1-soft)*.43f;
                if (Math.hypot((x-bx)*w,(y-by)*h)>.5) {
                    paint.setShader(new LinearGradient((x+(bx-x)*a)*w,(y+(by-y)*a)*h,
                        (bx+(x-bx)*a)*w,(by+(y-by)*a)*h,fg,bg,Shader.TileMode.CLAMP));
                    canvas.drawPaint(paint);
                }
            } else if (kind==RADIAL) {
                paint.setShader(new RadialGradient(x*w,y*h,Math.max(.2f,radius*unit),
                    new int[]{fg,fg,bg},new float[]{0,(1-soft)*.995f,1},Shader.TileMode.CLAMP));
                canvas.drawPaint(paint);
            }
            paint.setShader(null);
            paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setStrokeJoin(Paint.Join.ROUND);
            for (Stroke stroke:strokes) {
                if (stroke.points.isEmpty()) continue;
                float diameter=Math.max(1,stroke.width*unit);
                paint.setColor(stroke.erase?Color.BLACK:Color.WHITE);
                PointF p=stroke.points.get(0);
                if (stroke.points.size()==1) {
                    paint.setStyle(Paint.Style.FILL);
                    canvas.drawCircle(p.x*w,p.y*h,diameter/2,paint);
                    continue;
                }
                paint.setStyle(Paint.Style.STROKE);
                paint.setStrokeWidth(diameter);
                Path path=new Path();
                path.moveTo(p.x*w,p.y*h);
                for (PointF q:stroke.points) path.lineTo(q.x*w,q.y*h);
                canvas.drawPath(path,paint);
            }
            if (feather>0 && (kind<LINEAR || !strokes.isEmpty())) {
                int r=Math.max(1,Math.round(feather*unit*.16f));
                if (!Engine.soften(mask,r)) throw new IOException("羽化选区失败");
            }
            return mask;
        }

        JSONObject json(boolean preview) throws JSONException {
            JSONArray list=new JSONArray();
            for (Stroke stroke:strokes) {
                JSONArray points=new JSONArray().put(stroke.erase).put(stroke.width);
                if (preview) points.put(stroke.pointKey());
                else for (PointF p:stroke.points) points.put(p.x).put(p.y);
                list.put(points);
            }
            String selection = map == null ? null : preview ? mapKey : Base64.encodeToString(map,Base64.NO_WRAP);
            return new JSONObject().put("type",kind).put("map",selection)
                .put("xy",new JSONArray(new float[]{x,y,bx,by})).put("radius",radius).put("soft",feather)
                .put("ev",ev).put("warmth",warmth).put("saturation",saturation).put("texture",texture)
                .put("invert",inverted).put("paint",list);
        }

        static Layer read(JSONObject obj) throws JSONException {
            int type=obj.getInt("type");
            if (type<0 || type>BRUSH) throw new JSONException("选区类型无效");
            Layer v=new Layer(type);
            JSONArray p=obj.getJSONArray("xy");
            v.x=coordinate(p,0);v.y=coordinate(p,1);v.bx=coordinate(p,2);v.by=coordinate(p,3);
            v.radius=bounded(obj.getInt("radius"),1,1500);v.feather=bounded(obj.getInt("soft"),0,100);
            v.ev=bounded(obj.getInt("ev"),-300,300);
            v.warmth=bounded(obj.getInt("warmth"),-100,100);
            v.saturation=bounded(obj.getInt("saturation"),-100,100);
            v.texture=bounded(obj.getInt("texture"),-100,100);
            v.inverted=obj.getBoolean("invert");
            if (type<LINEAR) {
                String png=obj.getString("map");
                if (png.length()>2500000) throw new JSONException("选区过大");
                v.setMap(Base64.decode(png,Base64.DEFAULT));
            }
            JSONArray list=obj.getJSONArray("paint");
            if (list.length()>512) throw new JSONException("笔划过多");
            for (int j=0;j<list.length();j++) {
                JSONArray line=list.getJSONArray(j);
                if (line.length()<4 || line.length()>2+4096*2 || line.length()%2!=0)
                    throw new JSONException("笔划点数无效");
                Stroke s=new Stroke(line.getBoolean(0),bounded(line.getInt(1),1,600));
                for (int i=2;i<line.length();i+=2) s.points.add(new PointF(coordinate(line,i),coordinate(line,i+1)));
                v.strokes.add(s);
            }
            return v;
        }
    }
    private static int bounded(int n,int min,int max) { return Math.max(min,Math.min(n,max)); }

    LocalEdits copy() {
        LocalEdits copy=new LocalEdits();
        for (Layer item:layers) copy.layers.add(item.copy());
        for (Fix spot:fixes) copy.fixes.add(spot.copy());
        return copy;
    }
    boolean empty() { return layers.isEmpty() && fixes.isEmpty(); }

    JSONObject json(boolean preview) throws JSONException {
        JSONArray masks=new JSONArray(),spots=new JSONArray();
        for (Layer layer:layers) masks.put(layer.json(preview));
        for (Fix s:fixes) spots.put(new JSONArray(new float[]{s.x,s.y,s.sx,s.sy,s.radius}));
        return new JSONObject().put("masks",masks).put("spots",spots);
    }

    static LocalEdits read(JSONObject obj) {
        if (obj==null) return null;
        try {
            LocalEdits value=new LocalEdits();
            JSONArray masks=obj.getJSONArray("masks"),spots=obj.getJSONArray("spots");
            if (masks.length()>12 || spots.length()>100) return null;
            for (int i=0;i<masks.length();i++) value.layers.add(Layer.read(masks.getJSONObject(i)));
            for (int i=0;i<spots.length();i++) {
                JSONArray s=spots.getJSONArray(i);
                value.fixes.add(new Fix(coordinate(s,0),coordinate(s,1),coordinate(s,2),coordinate(s,3),
                    bounded(s.getInt(4),1,200)));
            }
            return value;
        } catch (JSONException | IllegalArgumentException malformed) { return null; }
    }

    Bitmap apply(Bitmap input) throws IOException {
        Bitmap result=input;
        int w=input.getWidth(),h=input.getHeight();
        if (!fixes.isEmpty()) {
            result=input.copy(Bitmap.Config.ARGB_8888,true);
            Canvas canvas=new Canvas(result);
            Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
            BitmapShader source=new BitmapShader(input,Shader.TileMode.CLAMP,Shader.TileMode.CLAMP);
            for (Fix s:fixes) {
                float x=s.x*w,y=s.y*h,r=s.radius*Math.min(w,h)/1000f;
                Matrix transform=new Matrix();
                transform.setTranslate(x-s.sx*w,y-s.sy*h);
                source.setLocalMatrix(transform);
                RadialGradient blend=new RadialGradient(x,y,r,new int[]{-1,-1,0},
                    new float[]{0,.5f,1},Shader.TileMode.CLAMP);
                paint.setShader(new ComposeShader(source,blend,PorterDuff.Mode.DST_IN));
                canvas.drawCircle(x,y,r,paint);
            }
        }
        for (Layer layer:layers) {
            if (!layer.active()) continue;
            Bitmap mask=layer.raster(w,h);
            Bitmap next=Engine.blank(w,h);
            try {
                if (!Engine.localize(result,next,mask,layer.ev/100f,layer.warmth/100f,
                    layer.saturation/100f,layer.texture/100f,layer.kind==FACE || layer.kind==SKIN))
                    throw new IOException("局部调整失败");
            } finally { mask.recycle(); }
            if (result!=input) result.recycle();
            result=next;
        }
        return result;
    }
}

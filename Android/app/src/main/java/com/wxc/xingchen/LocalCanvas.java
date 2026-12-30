package com.wxc.xingchen;

import android.graphics.*;
import android.view.MotionEvent;
import android.view.View;
import java.io.IOException;
import static com.wxc.xingchen.LocalEdits.*;

// 只负责照片上的选区和取样手势，不把标记画到保存图。
final class LocalCanvas extends View {
    private final PrecisionStudio owner;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
    private final RectF bounds = new RectF();
    private final Paint overlay = new Paint(Paint.FILTER_BITMAP_FLAG);
    private Bitmap map;
    private Stroke pending;
    private Fix spot;
    private float startX,startY;
    private volatile int revision;
    boolean painting;
    private boolean moving;

    LocalCanvas(PrecisionStudio studio) {
        super(studio.a);
        owner = studio;
        setContentDescription("编辑照片");
        setBackgroundColor(Color.BLACK);
        overlay.setColorFilter(new ColorMatrixColorFilter(new float[]{
            0,0,0,0,255, 0,0,0,0,5, 0,0,0,0,5, .53f,0,0,0,0
        }));
    }
    private float x(float u) { return u*bounds.width()+bounds.left; }
    private float y(float v) { return v*bounds.height()+bounds.top; }
    private float unit() { return Math.min(bounds.height(),bounds.width())/1000; }

    void selectionChanged() {
        int stamp = ++revision;
        Layer layer = owner.layer();
        if (layer == null || owner.picker || owner.repair || !owner.showMask || owner.source == null) {
            map = null;
            invalidate();
            return;
        }
        Layer snapshot = layer.copy();
        float scale = 540f/Math.max(owner.source.getWidth(),owner.source.getHeight());
        int w = Math.max(1,Math.round(owner.source.getWidth()*scale));
        int h = Math.max(1,Math.round(owner.source.getHeight()*scale));
        owner.a.develop.execute(() -> {
            if (owner.closed || stamp!=revision) return;
            try {
                Bitmap mask = snapshot.raster(w,h);
                owner.a.main.post(() -> {
                    if (owner.closed || stamp!=revision) return;
                    map = mask;
                    invalidate();
                });
            } catch (IOException | OutOfMemoryError e) {
                owner.a.main.post(() -> {
                    if (owner.closed || stamp!=revision) return;
                    map = null;
                    invalidate();
                });
            }
        });
        invalidate();
    }

    private void ring(Canvas canvas, float u, float v, float radius) {
        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeWidth(Ui.dp(3));
        paint.setColor(0x99000000);
        canvas.drawCircle(x(u),y(v),radius,paint);
        paint.setStrokeWidth(Ui.dp(1.3f));
        paint.setColor(Color.WHITE);
        canvas.drawCircle(x(u),y(v),radius,paint);
    }
    @Override protected void onDraw(Canvas c) {
        Bitmap image = owner.comparing ? owner.before : owner.current;
        if (image==null) return;
        float scale = Math.min(getWidth()/(float)image.getWidth(),getHeight()/(float)image.getHeight());
        float w = scale*image.getWidth(), h = scale*image.getHeight();
        bounds.set((getWidth()-w)*.5f,(getHeight()-h)*.5f,(getWidth()+w)*.5f,(getHeight()+h)*.5f);
        paint.setColor(Color.WHITE);
        c.drawBitmap(image,null,bounds,paint);
        if (owner.comparing) return;
        c.clipRect(bounds);
        paint.setStrokeWidth(Ui.dp(1));
        if (owner.mode == PrecisionStudio.PERSPECTIVE) {
            paint.setColor(0x88ffffff);
            for(int i=1;i<=3;i++) {
                c.drawLine(x(i/4f),y(0),x(i/4f),y(1),paint);
                c.drawLine(x(0),y(i/4f),x(1),y(i/4f),paint);
            }
        }
        if (owner.mode != PrecisionStudio.LOCAL || owner.picker || owner.adjusting) return;
        if (owner.repair) {
            int n = owner.local.fixes.size();
            Fix fix = spot != null ? spot : n>0 ? owner.local.fixes.get(n-1) : null;
            if (fix==null) return;
            c.drawLine(x(fix.x),y(fix.y),x(fix.sx),y(fix.sy),paint);
            ring(c,fix.x,fix.y,unit()*fix.radius);
            ring(c,fix.sx,fix.sy,unit()*fix.radius);
            paint.setStyle(Paint.Style.FILL);
            paint.setColor(Ui.GOLD);
            c.drawCircle(x(fix.sx),y(fix.sy),Ui.dp(4),paint);
            paint.setStyle(Paint.Style.STROKE);
            paint.setColor(0x99000000);
            c.drawCircle(x(fix.sx),y(fix.sy),Ui.dp(4),paint);
            return;
        }
        Layer layer = owner.layer();
        if (!owner.showMask || layer==null) return;
        if (map!=null) c.drawBitmap(map,null,bounds,overlay);
        if (layer.kind==LINEAR) {
            c.drawLine(x(layer.x),y(layer.y),x(layer.bx),y(layer.by),paint);
            ring(c,layer.x,layer.y,Ui.dp(6));
            ring(c,layer.bx,layer.by,Ui.dp(4));
        }
        if (layer.kind==RADIAL) {
            ring(c,layer.x,layer.y,unit()*layer.radius);
            ring(c,layer.x,layer.y,Ui.dp(4));
        }
        if (pending!=null) {
            Path path = new Path();
            for(int i=0;i<pending.points.size();i++) {
                PointF p = pending.points.get(i);
                if (i==0) path.moveTo(x(p.x),y(p.y));
                else path.lineTo(x(p.x),y(p.y));
            }
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setStrokeJoin(Paint.Join.ROUND);
            paint.setStrokeWidth(pending.width*unit());
            paint.setColor(pending.erase ? 0x99ffffff : 0xaaff0000);
            c.drawPath(path,paint);
        }
    }

    @Override public boolean onTouchEvent(MotionEvent event) {
        int action = event.getActionMasked();
        if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
            painting = false;
            owner.enableApply();
        }
        if (action==MotionEvent.ACTION_CANCEL || owner.comparing || owner.loading || bounds.isEmpty()) {
            pending = null;
            spot = null;
            if (moving) owner.render(false);
            moving = false;
            invalidate();
            return false;
        }
        if (owner.current==null) return false;
        float u = clamp((event.getX()-bounds.left)/bounds.width());
        float v = clamp((event.getY()-bounds.top)/bounds.height());
        if (action==MotionEvent.ACTION_DOWN) {
            if (!bounds.contains(event.getX(),event.getY())) return false;
            startX = u;
            startY = v;
            moving = false;
            if (owner.mode == PrecisionStudio.LOCAL && !owner.picker) {
                painting = true;
                owner.enableApply();
            }
        }
        boolean done = action==MotionEvent.ACTION_UP;
        if (owner.mode == PrecisionStudio.PRO && owner.group == 0) {
            if (done) {
                Bitmap photo = owner.current;
                int color = photo.getPixel(Math.round(u*(photo.getWidth()-1)),Math.round(v*(photo.getHeight()-1)));
                owner.color = ProColor.nearest(color);
                owner.controls();
            }
            return true;
        }
        if (owner.mode != PrecisionStudio.LOCAL || owner.picker) return false;
        double length = Math.hypot(x(u)-x(startX),y(v)-y(startY));
        Layer layer = owner.layer();
        if (owner.repair) {
            int count=owner.local.fixes.size();
            Fix last=count>0 ? owner.local.fixes.get(count-1) : null;
            boolean resample=last!=null && last.hitsSample(startX,startY,bounds.width(),bounds.height(),Ui.dp(14));
            if (resample && length<Ui.dp(3)) {
                spot=null;
                invalidate();
                return true;
            }
            if (!resample && count>=100) {
                if (done) owner.a.toast("已达到 100 处修复上限");
                return true;
            }
            Fix base=resample ? last : new Fix(startX,startY,0,0,owner.radius);
            if (!resample && length<Ui.dp(3)) {
                float dx=2.6f*unit()*owner.radius/bounds.width();
                u=startX+dx>1 ? startX-dx : startX+dx;
            }
            spot=base.resampled(u,v,bounds.width(),bounds.height());
            if (done) {
                if (resample) owner.local.fixes.set(count-1,spot);
                else owner.local.fixes.add(spot);
                spot = null;
                owner.controls();
                owner.render(false);
            }
        } else if (layer!=null && owner.pen!=0) {
            if (layer.strokes.size()>=512) {
                if (done) owner.a.toast("当前选区已达到 512 笔上限");
                return true;
            }
            if (pending==null) pending = new Stroke(owner.pen==2,owner.width);
            int n = pending.points.size();
            PointF last = n==0 ? null : pending.points.get(n-1);
            if (n<2048 && (last==null || Math.hypot(u-last.x,v-last.y)>.001))
                pending.points.add(new PointF(u,v));
            if (done) {
                layer.strokes.add(pending);
                pending = null;
                selectionChanged();
                owner.render(false);
            }
        } else if (layer!=null && (layer.kind==RADIAL || layer.kind==LINEAR)) {
            if (layer.kind==RADIAL) {
                layer.x = u;
                layer.y = v;
                moving = true;
            } else if (length>Ui.dp(3)) {
                layer.x = startX;
                layer.y = startY;
                layer.bx = u;
                layer.by = v;
                moving = true;
            }
            if (moving) {
                selectionChanged();
                owner.render(!done);
                if (done) moving = false;
            }
        }
        invalidate();
        return true;
    }
}

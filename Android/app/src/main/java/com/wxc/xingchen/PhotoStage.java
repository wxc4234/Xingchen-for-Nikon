package com.wxc.xingchen;

import android.content.Context;
import android.graphics.*;
import android.view.*;
import java.util.Locale;

final class PhotoStage extends View {
    interface Events {
        void compare(boolean state);
        void crop(RectF bounds,boolean finish);
        void zoom();
    }
    private final Events events;
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
    private final RectF frame=new RectF(),region=new RectF(0,0,1,1),initial=new RectF();
    private Bitmap processed,original;
    private boolean comparing,cropping,zoomMode;
    private float x0,y0,aspect,zoom=1,dx,dy;
    private int edges;
    private final GestureDetector gestures;
    private final ScaleGestureDetector pinch;
    private int[] histogram;
    private final Runnable compareHold=()->{ if(!cropping&&!zoomMode) compare(true); };

    PhotoStage(Context context,Events events) {
        super(context);this.events=events;
        setContentDescription("照片预览，长按对比，双击放大");
        setBackgroundColor(Color.BLACK);
        gestures=new GestureDetector(context,new GestureDetector.SimpleOnGestureListener(){
            @Override public boolean onDown(MotionEvent e) {return true;}
            @Override public boolean onDoubleTap(MotionEvent e) {
                removeCallbacks(compareHold);
                if(!zoomMode) events.zoom();
                else {
                    zoom=zoom>1.01f?1:2.8f;
                    dx=zoom>1?(getWidth()/2f-e.getX())*(zoom-1):0;
                    dy=zoom>1?(getHeight()/2f-e.getY())*(zoom-1):0;
                    restrict();invalidate();
                }
                return true;
            }
        });
        pinch=new ScaleGestureDetector(context,new ScaleGestureDetector.SimpleOnScaleGestureListener(){
            @Override public boolean onScale(ScaleGestureDetector d) {
                float prev=zoom;
                zoom=Math.max(1,Math.min(7,zoom*d.getScaleFactor()));
                float px=d.getFocusX()-getWidth()*.5f,py=d.getFocusY()-getHeight()*.5f;
                dx=px-(px-dx)*zoom/prev;dy=py-(py-dy)*zoom/prev;
                restrict();invalidate();return true;
            }
        });
    }
    void setContent(Bitmap b,Bitmap reference,int[] hist) {
        if(b!=null) processed=b;
        original=reference;
        histogram=hist;
        invalidate();
    }
    void mode(boolean choosing,boolean full,Edit spec) {
        if(cropping!=choosing||zoomMode!=full) { zoom=1;dx=dy=0;edges=0; }
        cropping=choosing;zoomMode=full;
        region.set(spec.crop);
        aspect=Edit.RATIO[spec.ratio];
        if(spec.ratio==1) aspect=-1;
        comparing=false;invalidate();
    }
    void compare(boolean show) {
        if(cropping || show==comparing || (show&&original==null)) return;
        comparing=show;events.compare(show);invalidate();
    }
    private void restrict() {
        float m=Math.max(0,(frame.width()*zoom-getWidth())*.5f);
        float n=Math.max(0,(frame.height()*zoom-getHeight())*.5f);
        dx=Math.min(m,Math.max(-m,dx));dy=Math.min(n,Math.max(-n,dy));
    }
    private RectF actual() {
        return new RectF(frame.left+frame.width()*region.left,frame.top+frame.height()*region.top,
            frame.left+frame.width()*region.right,frame.top+frame.height()*region.bottom);
    }
    @Override protected void onDraw(Canvas c) {
        Bitmap b=comparing?original:processed;
        if(b==null||b.isRecycled()) return;
        float pad=cropping?Ui.dp(16):0,w=getWidth(),h=getHeight();
        float s=Math.min((w-2*pad)/b.getWidth(),(h-2*pad)/b.getHeight());
        if(s<=0) return;
        float bw=s*b.getWidth(),bh=s*b.getHeight();
        frame.set((w-bw)*.5f,(h-bh)*.5f,(w+bw)*.5f,(h+bh)*.5f);
        c.save();c.translate(dx,dy);c.scale(zoom,zoom,w*.5f,h*.5f);
        paint.setStyle(Paint.Style.FILL);paint.setColor(Color.WHITE);
        c.drawBitmap(b,null,frame,paint);c.restore();
        if(cropping) drawFrame(c);
        else if(histogram!=null&&!comparing) {
            float x=Ui.dp(12),y=h-Ui.dp(13),width=Ui.dp(105),height=Ui.dp(44);
            paint.setColor(0xa0000000); c.drawRoundRect(x-6,y-height-7,x+width+6,y+6,10,10,paint);
            paint.setColor(0xd8ffffff);paint.setStrokeWidth(width/128+1);
            for(int i=0;i<128;i++) c.drawLine(x+i*width/128,y,x+i*width/128,y-height*histogram[i]/histogram[128],paint);
        }
    }

    private void drawFrame(Canvas c) {
        RectF r=actual();
        paint.setStyle(Paint.Style.FILL);paint.setColor(0x9f000000);
        c.drawRect(frame.left,frame.top,frame.right,r.top,paint);
        c.drawRect(frame.left,r.bottom,frame.right,frame.bottom,paint);
        c.drawRect(frame.left,r.top,r.left,r.bottom,paint);c.drawRect(r.right,r.top,frame.right,r.bottom,paint);
        paint.setColor(0x94ffffff);paint.setStrokeWidth(Math.max(1,Ui.dp(.6f)));
        for(int i=1;i<=2;i++) {
            float x=r.left+i*r.width()/3,y=r.top+i*r.height()/3;
            c.drawLine(x,r.top,x,r.bottom,paint);c.drawLine(r.left,y,r.right,y,paint);
        }
        paint.setColor(Color.WHITE);paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(Ui.dp(1));
        c.drawRect(r,paint);paint.setStrokeWidth(Ui.dp(3));paint.setStrokeCap(Paint.Cap.SQUARE);
        float a=Math.min(Ui.dp(16),r.width()*.2f),b=Math.min(Ui.dp(16),r.height()*.2f);
        for(int i:new int[]{-1,1}) for(int j:new int[]{-1,1}) {
            float x=i>0?r.left:r.right, y=j>0?r.top:r.bottom;
            c.drawLine(x,y,x+i*a,y,paint);c.drawLine(x,y,x,y+j*b,paint);
        }
        for(float y:new float[]{r.top,r.bottom}) c.drawLine(r.centerX()-a*.5f,y,r.centerX()+a*.5f,y,paint);
        for(float x:new float[]{r.left,r.right}) c.drawLine(x,r.centerY()-b*.5f,x,r.centerY()+b*.5f,paint);
    }

    @Override public boolean onTouchEvent(MotionEvent e) {
        int action=e.getActionMasked();
        float x=e.getX(), y=e.getY();
        if(cropping) return dragBox(action,x,y);
        gestures.onTouchEvent(e);
        pinch.onTouchEvent(e);
        if(action==MotionEvent.ACTION_DOWN) {
            x0=x;y0=y;
            if(!zoomMode) postDelayed(compareHold,220);
        } else if(action==MotionEvent.ACTION_MOVE && !pinch.isInProgress() && e.getPointerCount()==1) {
            if(Math.hypot(x-x0,y-y0)>Ui.dp(12)) removeCallbacks(compareHold);
            if(zoom>1) { dx+=x-x0;dy+=y-y0;restrict();invalidate();x0=x;y0=y; }
        } else if(action==MotionEvent.ACTION_POINTER_UP) {
            int i=e.getActionIndex()==0?1:0;
            if(e.getPointerCount()>i) {x0=e.getX(i);y0=e.getY(i);}
        } else if(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL||action==MotionEvent.ACTION_POINTER_DOWN) {
            removeCallbacks(compareHold);compare(false);
        }
        return true;
    }
    private static float clamp(float f,float l,float h) {return Math.max(l,Math.min(h,f));}
    private boolean dragBox(int action,float x,float y) {
        if(frame.isEmpty()) return true;
        if(action==MotionEvent.ACTION_DOWN) {
            x0=x;y0=y;
            RectF r=actual();initial.set(region);
            float d=Ui.dp(24);
            RectF active=new RectF(r);active.inset(-d,-d);
            if(!active.contains(x,y)) { edges=0;return true; }
            edges=0;
            if(Math.abs(x-r.left)<d && x<=r.centerX()) edges|=1;
            else if(Math.abs(x-r.right)<d) edges|=2;
            if(Math.abs(y-r.top)<d && y<=r.centerY()) edges|=4;
            else if(Math.abs(y-r.bottom)<d) edges|=8;
            if(edges==0) edges=16;
            return true;
        }
        if(edges==0) return true;
        if(action==MotionEvent.ACTION_MOVE||action==MotionEvent.ACTION_UP) {
            float u=(x-x0)/frame.width(),v=(y-y0)/frame.height();
            region.set(initial);
            boolean l=(edges&1)!=0,r=(edges&2)!=0,t=(edges&4)!=0,b=(edges&8)!=0;
            float minW=Math.min(.22f,Ui.dp(46)/frame.width()),minH=Math.min(.22f,Ui.dp(46)/frame.height());
            if(edges==16) {
                region.offset(clamp(u,-initial.left,1-initial.right),clamp(v,-initial.top,1-initial.bottom));
            } else if(aspect==0) {
                if(l) region.left=clamp(initial.left+u,0,initial.right-minW);
                if(r) region.right=clamp(initial.right+u,initial.left+minW,1);
                if(t) region.top=clamp(initial.top+v,0,initial.bottom-minH);
                if(b) region.bottom=clamp(initial.bottom+v,initial.top+minH,1);
            } else {
                // 锁定比例时将对角固定，拖动单边则以其对边中心为锚点。
                float ratio=aspect<0?1:aspect*frame.height()/frame.width();
                float anchorX=l?initial.right:r?initial.left:initial.centerX();
                float anchorY=t?initial.bottom:b?initial.top:initial.centerY();
                float maxW=l?anchorX:r?1-anchorX:2*Math.min(anchorX,1-anchorX);
                float maxH=t?anchorY:b?1-anchorY:2*Math.min(anchorY,1-anchorY);
                float horizontal=initial.width()+(l?-u:u);
                float vertical=(initial.height()+(t?-v:v))*ratio;
                float target=(l||r)&&(t||b)?(horizontal+vertical)*.5f:(l||r)?horizontal:vertical;
                float cap=Math.min(maxW,maxH*ratio);
                float width=clamp(target,Math.min(cap,Math.max(minW,minH*ratio)),cap);
                float height=width/ratio;
                region.left=anchorX-(l?width:r?0:width*.5f);
                region.top=anchorY-(t?height:b?0:height*.5f);
                region.right=region.left+width;region.bottom=region.top+height;
            }
            events.crop(new RectF(region),action==MotionEvent.ACTION_UP);
            if(action==MotionEvent.ACTION_UP) edges=0;
            invalidate();
        } else if(action==MotionEvent.ACTION_CANCEL) {
            region.set(initial);edges=0;events.crop(new RectF(initial),true);invalidate();
        }
        return true;
    }
}

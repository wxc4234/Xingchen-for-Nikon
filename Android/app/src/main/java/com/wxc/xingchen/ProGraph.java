package com.wxc.xingchen;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.view.GestureDetector;
import android.view.MotionEvent;
import android.view.View;
import java.util.function.Consumer;

final class ProGraph extends View {
    private final ProColor pro;
    private final int offset, color;
    private final Consumer<Boolean> update;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final GestureDetector gestures;
    private int handle = 1;

    ProGraph(Context context, ProColor pro, int channel, Consumer<Boolean> update) {
        super(context);
        this.pro = pro;
        this.offset = 24 + channel * 3;
        this.color = new int[]{Ui.GOLD,0xffff6259,0xff6be984,0xff538fff}[channel];
        this.update = update;
        setBackgroundColor(Ui.TILE);
        setContentDescription("曲线控制点，拖动调整，双击还原");
        gestures = new GestureDetector(context,new GestureDetector.SimpleOnGestureListener() {
            @Override public boolean onDown(MotionEvent event) { return true; }
            @Override public boolean onDoubleTap(MotionEvent event) {
                handle = index(event);
                set(0,false);
                return true;
            }
        });
    }
    private int index(MotionEvent event) {
        return Math.max(0,Math.min(2,Math.round(event.getX()*4/getWidth())-1));
    }
    private void set(int value, boolean live) {
        int i = offset + handle;
        pro.values[i] = Math.max(pro.min(i),Math.min(pro.max(i),value));
        update.accept(live);
        invalidate();
    }
    @Override public boolean onTouchEvent(MotionEvent event) {
        gestures.onTouchEvent(event);
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                getParent().requestDisallowInterceptTouchEvent(true);
                handle = index(event);
                invalidate();
                break;
            case MotionEvent.ACTION_MOVE:
                set(Math.round((1-event.getY()/getHeight())*100)-25*(handle+1),true);
                break;
            case MotionEvent.ACTION_CANCEL:
            case MotionEvent.ACTION_UP:
                getParent().requestDisallowInterceptTouchEvent(false);
                update.accept(false);
                break;
        }
        return true;
    }
    @Override protected void onDraw(Canvas canvas) {
        float w = getWidth(), h = getHeight();
        paint.setStrokeWidth(Ui.dp(1));
        paint.setStyle(Paint.Style.STROKE);
        paint.setColor(0x40ffffff);
        Path path = new Path();
        path.moveTo(0,h);
        canvas.drawLine(0,h,w,0,paint);
        for(int k=1;k<=3;k++) {
            canvas.drawLine(w*k/4,0,w*k/4,h,paint);
            canvas.drawLine(0,h*k/4,w,h*k/4,paint);
            path.lineTo(w*k/4,h*(1-(25*k+pro.values[offset+k-1])/100f));
        }
        path.lineTo(w,0);
        paint.setColor(color);
        paint.setStrokeWidth(Ui.dp(2));
        canvas.drawPath(path,paint);
        for(int i=0;i<3;i++) {
            float x = w*(i+1)/4, y = h*(1-(25*(i+1)+pro.values[offset+i])/100f);
            paint.setStyle(Paint.Style.FILL);
            paint.setColor(Color.WHITE);
            canvas.drawCircle(x,y,Ui.dp(7),paint);
            if(i==handle) {
                paint.setColor(color);
                canvas.drawCircle(x,y,Ui.dp(5),paint);
            }
        }
    }
}

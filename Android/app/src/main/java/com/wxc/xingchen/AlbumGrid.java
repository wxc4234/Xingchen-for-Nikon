package com.wxc.xingchen;

import android.content.Context;
import android.view.*;
import android.widget.*;
import java.util.*;
import java.util.function.*;
import static com.wxc.xingchen.Ui.dp;

/** 本机和机身相册共同的横向范围选择。纵向起手保持原有的系统滚动惯性。 */
final class AlbumGrid extends GridView {
    private Set<String> selection;
    private IntFunction<String> key;
    private BooleanSupplier selecting;
    private Runnable changed;
    private final Set<String> baseline=new LinkedHashSet<>();
    private int start=INVALID_POSITION;
    private String anchor;
    private float x,y,downX,downY;
    private boolean sweeping;
    private final int threshold;
    private long lastFrame;
    private final Runnable scroll=new Runnable() {
        @Override public void run() {
            if(!sweeping||!isAttachedToWindow()) return;
            int edge=Math.max(1,Math.min(dp(68),getHeight()/4));
            float factor=y<edge?(y-edge)/edge:y>getHeight()-edge?(y-getHeight()+edge)/edge:0;
            long now=android.os.SystemClock.uptimeMillis();
            float delta=Math.min(45,now-lastFrame)/1000f;
            lastFrame=now;
            if(factor!=0) {
                scrollListBy(Math.round(dp(720)*Math.max(-1f,Math.min(1f,factor))*delta));
                extend();
            }
            postOnAnimation(this);
        }
    };

    AlbumGrid(Context context) {
        super(context);
        threshold=ViewConfiguration.get(context).getScaledTouchSlop();
    }

    void bind(Set<String> selection,IntFunction<String> key,BooleanSupplier selecting,Runnable changed) {
        this.selection=selection;this.key=key;this.selecting=selecting;this.changed=changed;
    }
    private void finish() {
        start=INVALID_POSITION;sweeping=false;anchor=null;
        baseline.clear();removeCallbacks(scroll);
    }
    @Override protected void onDetachedFromWindow() {finish();super.onDetachedFromWindow();}

    @Override public boolean onTouchEvent(MotionEvent event) {
        int action=event.getActionMasked();
        x=event.getX();y=event.getY();
        if(action==MotionEvent.ACTION_DOWN) {
            finish();
            if(selecting!=null&&selecting.getAsBoolean()) {
                downX=x;downY=y;
                start=pointToPosition((int)x,(int)y);
                if(start>=0&&start<getCount()) anchor=key.apply(start);
            }
        } else if(action==MotionEvent.ACTION_MOVE&&anchor!=null&&!sweeping) {
            float dx=Math.abs(x-downX),dy=Math.abs(y-downY);
            if(Math.max(dx,dy)>threshold) {
                if(dx<=dy||event.getPointerCount()!=1||!selecting.getAsBoolean()) finish();
                else {
                    MotionEvent cancel=MotionEvent.obtain(event);
                    cancel.setAction(MotionEvent.ACTION_CANCEL);
                    super.onTouchEvent(cancel);
                    cancel.recycle();
                    baseline.addAll(selection);
                    sweeping=true;lastFrame=android.os.SystemClock.uptimeMillis();
                    getParent().requestDisallowInterceptTouchEvent(true);
                    postOnAnimation(scroll);
                }
            }
        }
        if(sweeping) {
            if(action!=MotionEvent.ACTION_CANCEL) extend();
            if(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL) finish();
            return true;
        }
        if(action==MotionEvent.ACTION_UP||action==MotionEvent.ACTION_CANCEL) finish();
        return super.onTouchEvent(event);
    }

    private void extend() {
        if(start<0||start>=getCount()||!key.apply(start).equals(anchor)) {finish();return;}
        if(getChildCount()==0) return;
        View top=getChildAt(0);
        int row=Math.max(0,(int)((y-top.getTop())/Math.max(1,top.getHeight()+getVerticalSpacing())));
        int column=Math.max(0,Math.min(getNumColumns()-1,(int)((x-getPaddingLeft())/Math.max(1,getColumnWidth()+getHorizontalSpacing()))));
        int end=Math.min(getCount()-1,Math.min(getLastVisiblePosition(),getFirstVisiblePosition()+row*getNumColumns()+column));
        if(end<0) return;
        Set<String> next=new LinkedHashSet<>(baseline);
        boolean add=!baseline.contains(anchor);
        for(int i=Math.min(start,end);i<=Math.max(start,end);i++) {
            if(add) next.add(key.apply(i));else next.remove(key.apply(i));
        }
        if(next.equals(selection)) return;
        selection.clear();selection.addAll(next);
        changed.run();
    }
}

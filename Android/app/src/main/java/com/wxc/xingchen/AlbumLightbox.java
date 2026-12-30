package com.wxc.xingchen;

import android.app.Dialog;
import android.graphics.*;
import android.graphics.drawable.ColorDrawable;
import android.os.Build;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;
import java.util.function.Consumer;
import static android.view.Gravity.*;

/** 两个相册共用的大图查看器。预览、查看细节和导入原片分别处理。 */
final class AlbumLightbox extends Ui {
    private final Dialog dialog;
    private final List<Shot> local;
    private final boolean reviewing;
    private final List<Ptp.Photo> remote;
    private final Set<String> picked;
    private final Consumer<Ptp.Photo> download;
    private final PanImage stage;
    private final TextView title,position,quality,metadata,instruction,detail,choose,go,previous,next;
    private final ProgressBar busy;
    private int index;
    private volatile int serial;
    private boolean finer,reading;
    private String photoId="";

    AlbumLightbox(MainActivity activity,List<Shot> local,List<Ptp.Photo> remote,Set<String> picked,int selected,
                  Runnable done,Consumer<Ptp.Photo> download) {
        this(activity,local,remote,picked,selected,done,download,false);
    }

    AlbumLightbox(MainActivity activity,List<Shot> local,List<Ptp.Photo> remote,Set<String> picked,int selected,
                  Runnable done,Consumer<Ptp.Photo> download,boolean reviewing) {
        super(activity);
        this.reviewing = reviewing;
        this.local=local;this.remote=remote;this.picked=picked;this.download=download;
        dialog=new Dialog(a,android.R.style.Theme_Material_NoActionBar);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        LinearLayout box=col();
        box.setBackgroundColor(Color.BLACK);
        LinearLayout top=fill(box,row(),60);pad(top,12,3);
        put(top,icon("close",local!=null?"返回图库":"返回相机相册",FG,true,dialog::dismiss),40,40);
        LinearLayout names=flex(top,col(),W);
        fill(names,title=centered("",15,FG,true),25);
        fill(names,position=centered("",12,MUTED,false),21);
        choose=put(top,link("",this::toggle),60,44);
        FrameLayout image=put(box,new FrameLayout(a),M,0,1);
        stage=layer(image,new PanImage(),M,M,CENTER);
        busy=layer(image,new ProgressBar(a),32,32,TOP|CENTER_HORIZONTAL);
        LinearLayout line=fill(box,row(),64);
        previous=put(line,link("上一张",()->open(index-1)),64,50);
        LinearLayout info=flex(line,col(),W);
        quality=fill(info,centered("",14,FG,true),27);
        metadata=fill(info,centered("",12,MUTED,false),22);
        next=put(line,link("下一张",()->open(index+1)),64,50);
        instruction=fill(box,hint("左右滑动切换 · 双击或捏合放大"),37);
        LinearLayout tools=fill(box,row(),70);pad(tools,15,6,15,13);
        detail=put(tools,link("精看",()->read(true)),70,46);
        if(local!=null && !reviewing) {
            put(tools,icon("upload","导出这张照片",FG,true,()->{
                Shot shot=local.get(index);dialog.dismiss();a.hub.export(Collections.singletonList(shot),shot.archived);
            }),42,42);
            gap(tools,12);
        }
        go=flex(tools,button("",true,this::submit),49);
        Window window=dialog.getWindow();
        if(Build.VERSION.SDK_INT>=30) window.setDecorFitsSystemWindows(false);
        window.setBackgroundDrawable(new ColorDrawable(Color.BLACK));
        box.setOnApplyWindowInsetsListener((v,insets)->{
            Insets safe=MainActivity.bars(insets);
            v.setPadding(safe.left,safe.top,safe.right,safe.bottom);
            return insets;
        });
        dialog.setContentView(box);
        dialog.setOnDismissListener(d->{
            serial++;
            if(remote!=null) a.camera.cancelInspection();
            if(a.viewer==this) a.viewer=null;
            stage.setImageDrawable(null);
            if(!a.isDestroyed()&&!a.isFinishing()) done.run();
        });
        if(a.viewer!=null) a.viewer.close();
        a.viewer=this;
        dialog.show();
        window.setLayout(M,M);box.requestApplyInsets();
        open(selected);
    }
    boolean camera() {return remote!=null;}
    void close() {dialog.dismiss();}
    private int count() {return local==null?remote.size():local.size();}
    private String id(int i) {return local==null?remote.get(i).key:local.get(i).id;}
    void updateList() {
        if(!dialog.isShowing()) return;
        if(index>=count()||!photoId.equals(id(index))) {
            int found=-1;
            for(int i=0;i<count();i++) if(id(i).equals(photoId)) {found=i;break;}
            if(found<0) {close();return;}
            index=found;
        }
        position.setText((index+1)+" / "+count()+(remote!=null&&a.camera.more()?"+":""));
        previous.setEnabled(index>0);previous.setAlpha(index>0?1f:.25f);
        next.setEnabled(index+1<count());next.setAlpha(index+1<count()?1f:.25f);
        if(remote!=null&&index+5>=count()&&a.camera.more()&&!a.camera.loading&&a.camera.error.isEmpty()) a.camera.morePhotos();
    }
    private void toggle() {
        if(!picked.remove(photoId)) picked.add(photoId);
        mark();
    }
    private void mark() {
        boolean active=picked.contains(photoId);
        choose.setText(active?"已选":"选中");
        choose.setContentDescription(active?"取消选中":"选中这张");
        choose.setTextColor(active?GOLD:FG);
    }
    private void submit() {
        if(index>=count()||!photoId.equals(id(index))) return;
        if(reviewing) { dialog.dismiss();return; }
        if(local!=null) {
            Shot shot=local.get(index);dialog.dismiss();a.open(shot);
        } else {
            Ptp.Photo photo=remote.get(index);
            picked.remove(photo.key);
            dialog.dismiss();
            download.accept(photo);
        }
    }
    private void open(int item) {
        if(item<0||item>=count()) return;
        index=item;photoId=id(item);mark();updateList();
        stage.clear();
        if(remote!=null) {
            Ptp.Photo p=remote.get(item);
            title.setText(p.name);
            metadata.setText(String.format(Locale.CHINA,"%s  ·  %.1f MB  ·  %s",p.ext,p.length/1e6,p.date));
            if(p.thumb!=null) stage.display(BitmapFactory.decodeByteArray(p.thumb,0,p.thumb.length));
            go.setText("传入这张原片");
        } else {
            Shot p=local.get(item);
            title.setText(p.name);
            metadata.setText(p.spec().isEmpty()?p.date("yyyy-MM-dd HH:mm"):p.spec());
            go.setText(reviewing?"返回选片":p.archived?"导出原片":"编辑照片");
        }
        finer=false;
        read(false);
    }
    private void read(boolean full) {
        int ticket=++serial;
        reading=true;
        busy.setVisibility(View.VISIBLE);
        detail.setVisibility(View.GONE);
        quality.setText(full?"正在读取细节":"正在读取高清预览");
        instruction.setText(stage.scale>1.01f?"双击还原，再左右滑动切换照片":"左右滑动切换 · 双击或捏合放大");
        if(remote!=null) a.camera.cancelInspection();
        a.main.postDelayed(()->{
            if(ticket!=serial||!dialog.isShowing()||index>=count()) return;
            if(remote!=null) {
                a.camera.inspect(remote.get(index),full,v->show(ticket,v),e->failed(ticket,e));
            } else {
                Shot p=local.get(index);
                Edit recipe=reviewing?new Edit():p.edit.copy();
                a.develop.execute(()->{
                    if(serial!=ticket) return;
                    try {
                        if(p.archived) throw new IOException("这张原片只能导出");
                        int edge=full?(Runtime.getRuntime().maxMemory()>=320L*Ptp.MIB?4096:3072):2048;
                        Bitmap b=reviewing?Engine.thumb(p,edge):a.engine.export(p,recipe,edge);
                        CardPictures.Detail image=new CardPictures.Detail(b,recipe.styled()?"调整后预览":"图库原片",
                            !full&&Math.max(p.width,p.height)>edge);
                        a.main.post(()->show(ticket,image));
                    } catch(Exception|OutOfMemoryError e) {
                        a.main.post(()->failed(ticket,e instanceof Exception?MainActivity.explain((Exception)e):"可用内存不足"));
                    }
                });
            }
        },90);
    }
    private void failed(int ticket,String error) {
        if(serial!=ticket) return;
        reading=false;busy.setVisibility(View.GONE);
        quality.setText("未能读取高清图");
        instruction.setText(error);
        detail.setText("重试");detail.setVisibility(View.VISIBLE);
    }
    private void show(int ticket,CardPictures.Detail value) {
        if(serial!=ticket||!dialog.isShowing()) {value.image.recycle();return;}
        reading=false;busy.setVisibility(View.GONE);
        finer=value.finer;
        stage.display(value.image);
        quality.setText(value.caption);
        detail.setText("精看");detail.setVisibility(finer?View.VISIBLE:View.GONE);
        if(finer&&stage.scale>1.08f) read(true);
    }
    private final class PanImage extends ImageView {
        float scale=1,dx,dy;
        final Matrix matrix=new Matrix();
        final GestureDetector gestures;
        final ScaleGestureDetector pinch;
        PanImage() {
            super(AlbumLightbox.this.a);
            setScaleType(ScaleType.MATRIX);
            setContentDescription("照片预览");
            pinch=new ScaleGestureDetector(a,new ScaleGestureDetector.SimpleOnScaleGestureListener(){
                @Override public boolean onScale(ScaleGestureDetector d) {
                    zoom(scale*d.getScaleFactor(),d.getFocusX(),d.getFocusY());return true;
                }
            });
            gestures=new GestureDetector(a,new GestureDetector.SimpleOnGestureListener(){
                @Override public boolean onDown(MotionEvent e) {return true;}
                @Override public boolean onDoubleTap(MotionEvent e) {
                    zoom(scale>1.01f?1f:3f,e.getX(),e.getY());return true;
                }
                @Override public boolean onScroll(MotionEvent e,MotionEvent end,float x,float y) {
                    if(!pinch.isInProgress()&&scale>1) {dx-=x;dy-=y;fit();}
                    return true;
                }
                @Override public boolean onFling(MotionEvent e,MotionEvent end,float vx,float vy) {
                    if(scale<=1.01f&&Math.abs(vx)>Math.abs(vy)&&Math.abs(vx)>dp(140)) open(index+(vx<0?1:-1));
                    return true;
                }
            });
        }
        @Override public boolean onTouchEvent(MotionEvent e) {
            pinch.onTouchEvent(e);gestures.onTouchEvent(e);return true;
        }
        void clear() {scale=1;dx=dy=0;setImageDrawable(null);}
        void display(Bitmap b) {setImageBitmap(b);fit();}
        @Override protected void onSizeChanged(int w,int h,int oldW,int oldH) {super.onSizeChanged(w,h,oldW,oldH);fit();}
        void zoom(float requested,float x,float y) {
            float next=Math.max(1,Math.min(requested,9)),k=next/scale;
            dx=dx*k+(x-getWidth()/2f)*(1-k);
            dy=dy*k+(y-getHeight()/2f)*(1-k);
            scale=next;
            fit();
            instruction.setText(scale>1.01f?"双击还原，再左右滑动切换照片":"左右滑动切换 · 双击或捏合放大");
            if(scale>1.08f&&finer&&!reading) read(true);
        }
        void fit() {
            if(getDrawable()==null||getWidth()<1||getHeight()<1) return;
            int w=getDrawable().getIntrinsicWidth(),h=getDrawable().getIntrinsicHeight();
            float s=Math.min(getWidth()/(float)w,getHeight()/(float)h)*scale;
            float x=(getWidth()-w*s)/2,y=(getHeight()-h*s)/2;
            dx=x>=0?0:Math.min(-x,Math.max(x,dx));dy=y>=0?0:Math.min(-y,Math.max(y,dy));
            matrix.setScale(s,s);matrix.postTranslate(x+dx,y+dy);setImageMatrix(matrix);
        }
    }
}

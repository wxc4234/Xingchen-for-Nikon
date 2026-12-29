package com.wxc.xingchen;

import android.graphics.Bitmap;

/** Only one active frame plus one pending request. The UI never waits for RAW processing. */
final class PreviewPipeline {
    static final class Request {
        final Edit edit;
        final boolean crop,live,large,histogram;
        Request(Edit edit,boolean crop,boolean live,boolean large,boolean histogram) {
            this.edit=edit.copy();this.crop=crop;this.live=live;this.large=large;this.histogram=histogram;
        }
    }
    interface Listener {
        void frame(Bitmap photo,Bitmap original,int[] bins,String scene,boolean live);
        void failed(String reason,boolean rawFailure);
    }
    final Shot shot;
    final MainActivity a;
    final Listener listener;
    private volatile boolean stopped;
    private boolean running;
    private Request next;
    private volatile Request latest;
    private Bitmap base,quick,original;
    private Edit sourceSpec;
    private int sourceSize;
    private Tone tone;
    private Edit originalSpec;
    PreviewPipeline(MainActivity a,Shot shot,Listener listener) {
        this.a=a;this.shot=shot;this.listener=listener;
    }
    synchronized void request(Request r) {
        if(stopped) return;
        next=latest=r;
        if(running) return;
        running=true;
        a.develop.execute(this::run);
    }
    synchronized void stop() { stopped=true;next=null; }
    private void run() {
        while(true) {
            Request r;
            synchronized(this) {
                r=next;next=null;
                if(stopped||r==null) { running=false;return; }
            }
            try { render(r); }
            catch(Exception|OutOfMemoryError ex) {
                String reason=MainActivity.explain(ex);
                boolean failedSource=shot.raw&&!r.edit.camera && (base==null||!r.edit.sameSource(sourceSpec));
                a.main.post(()->{ if(!stopped&&latest==r) listener.failed(reason,failedSource); });
            }
        }
    }

    private void render(Request r) throws Exception {
        Edit edit=r.edit;
        int edge=r.large?3100:1560;
        boolean newSource=base==null || (shot.raw && (!r.live || edit.camera!=sourceSpec.camera) && !edit.sameSource(sourceSpec));
        if(newSource||sourceSize<edge) {
            if(shot.raw && base==null && !edit.camera) {
                // 在解码耗时的 NEF 时先显示快速预览，明确标注处理状态。
                try {
                    Bitmap poster=Engine.bitmap(shot.thumb,null,480);
                    a.main.post(()->{ if(!stopped && latest==r) listener.frame(poster,null,null,"",true); });
                } catch(Exception ignored) {}
            }
            Bitmap decoded=Engine.source(shot,edit,edge);
            if(stopped) return;
            base=decoded;
            quick=Engine.fit(base,760);
            tone=null;sourceSpec=edit.copy();sourceSize=edge;
            // 「按住对比」始终使用当前来源的未编辑图，切回 RAW 时不拿机内 JPEG 作底图。
            if(originalSpec!=null && originalSpec.camera!=edit.camera) {original=null;originalSpec=null;}
            if(original==null && (!shot.raw||edit.sameSource(new Edit())||edit.camera)) {
                original=decoded;originalSpec=edit.copy();
            }
        }
        if(!r.live && latest!=r) return;
        if(edit.auto && tone==null) tone=Tone.measure(base);
        Bitmap src=r.live?quick:base;
        Bitmap frame=a.engine.compose(src,shot,edit,tone,sourceSpec,r.crop,false);
        int[] hist=r.histogram?histogram(frame):null;
        String description=tone==null?"":tone.summary;
        if(original==null && !stopped) {
            try { original=Engine.source(shot,new Edit(),1560);originalSpec=new Edit(); }
            catch(Exception ignored) { original=src;originalSpec=sourceSpec.copy(); }
        }
        Bitmap comparison=original;
        a.main.post(()->{
            if(stopped) return;
            Request want=latest;
            // 滑动时可显示刚渲染完的前一帧，松手后只允许最后一次请求更新界面。
            if(want!=r && !(r.live && want.live && want.crop==r.crop && want.edit.camera==r.edit.camera)) return;
            listener.frame(frame,comparison,hist,description,r.live);
        });
    }
    private static int[] histogram(Bitmap image) {
        Bitmap b=Engine.fit(image,300);
        int n=b.getWidth()*b.getHeight();
        int[] pixels=new int[n],values=new int[129];
        b.getPixels(pixels,0,b.getWidth(),0,0,b.getWidth(),b.getHeight());
        for(int pixel:pixels) {
            int y=(54*((pixel>>16)&255)+183*((pixel>>8)&255)+19*(pixel&255))>>9;
            values[128]=Math.max(values[128],++values[y]);
        }
        if(b!=image)b.recycle();
        return values;
    }
}

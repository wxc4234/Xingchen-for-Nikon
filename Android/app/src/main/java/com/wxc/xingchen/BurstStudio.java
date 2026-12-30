package com.wxc.xingchen;

import android.app.Dialog;
import android.graphics.Bitmap;
import android.graphics.Insets;
import android.graphics.drawable.ColorDrawable;
import android.view.*;
import android.widget.*;
import java.io.IOException;
import java.util.*;
import java.util.function.Consumer;

// 推荐和手动勾选都是临时状态。用户确认后只更新图库选中项，原件、星级与调色均保留。
final class BurstStudio extends Ui {
    private final List<Shot> shots;
    private final Consumer<Set<String>> done;
    private final Dialog dialog;
    private final LinearLayout page;
    private final TextView accept;
    private final Set<String> picked = new LinkedHashSet<>();
    private final List<FrameReview> ordered = new ArrayList<>();
    private final Map<Integer,String> headings = new HashMap<>();
    private List<FrameReview> entries;
    private Set<String> suggested;
    private volatile boolean closed;
    private boolean together;
    private ListView list;
    private BaseAdapter rows;

    BurstStudio(MainActivity activity,List<Shot> photos,Consumer<Set<String>> done) {
        super(activity);
        shots = new ArrayList<>(photos);
        this.done = done;
        dialog = new Dialog(a,android.R.style.Theme_Material_NoActionBar);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setOnDismissListener(d -> closed=true);
        LinearLayout body = col();
        body.setBackgroundColor(BG);
        body.setOnApplyWindowInsetsListener((v,bars)->{
            Insets in = MainActivity.bars(bars);
            v.setPadding(in.left,in.top,in.right,in.bottom);
            return bars;
        });
        LinearLayout top = fill(body,row(),54);
        put(top,link("取消",dialog::dismiss),74,M).setTextColor(FG);
        flex(top,centered("智能选片",17,FG,true),M);
        accept = put(top,link("勾选 0",()->{ done.accept(new LinkedHashSet<>(picked));dialog.dismiss(); }),74,M);
        accept.setEnabled(false);
        accept.setAlpha(.38f);
        page = put(body,col(),M,0,1);
        pad(page,14,0);
        dialog.setContentView(body);
    }
    void show() {
        dialog.show();
        dialog.getWindow().setLayout(M,M);
        page.setGravity(Gravity.CENTER);
        TextView label = fill(page,centered("正在本机分析",15,FG,true),40);
        ProgressBar progress = fill(page,new ProgressBar(a,null,android.R.attr.progressBarStyleHorizontal),12);
        progress.setMax(shots.size());
        fill(page,hint("分析原片预览，不更改调色或星级"),40);
        a.develop.execute(() -> {
            List<FrameReview> result = new ArrayList<>();
            try (SceneVision vision = new SceneVision(a)) {
                for (Shot shot : shots) {
                    if (closed || a.isDestroyed()) return;
                    Bitmap source = null;
                    try {
                        if (shot.archived) throw new IOException("仅原件");
                        source = Engine.thumb(shot,800);
                        result.add(FrameReview.measure(shot,source,vision));
                    } catch (Exception | OutOfMemoryError | LinkageError unavailable) {
                        result.add(new FrameReview(shot));
                    } finally {
                        if (source!=null) source.recycle();
                    }
                    int count = result.size();
                    a.main.post(()->{
                        if (closed || a.isDestroyed()) return;
                        label.setText("正在本机分析  "+count+" / "+shots.size());
                        progress.setProgress(count);
                    });
                }
            }
            a.main.post(()->{
                if (closed || a.isDestroyed()) return;
                entries = result;
                results();
            });
        });
    }

    private void results() {
        List<List<FrameReview>> groups = FrameReview.groups(entries,together);
        suggested = FrameReview.suggestions(groups);
        ordered.clear();
        headings.clear();
        boolean singles = false;
        int index = 1;
        for (List<FrameReview> cluster : groups) {
            if (cluster.size()>1) {
                headings.put(ordered.size(),(together?"选中照片":"连拍 "+index++)+" · "+cluster.size()+" 张");
            } else if (!singles) {
                headings.put(ordered.size(),"单张 · 逐张检查");
                singles = true;
            }
            ordered.addAll(cluster);
        }
        page.removeAllViews();
        LinearLayout tabs = fill(page,row(),42);
        flex(tabs,chip("自动分组",!together,()->{together=false;results();}),35);
        gap(tabs,6);
        flex(tabs,chip("作为一组比较",together,()->{together=true;results();}),35);
        fill(page,hint(together?"整组按清晰度、曝光和眼部状态排序":"同机型、相邻 2 秒内且画面相似的照片归为连拍"),36);
        LinearLayout actions = fill(page,row(),43);
        flex(actions,label(suggested.isEmpty()?"暂无可比的连拍组":suggested.size()+" 组推荐",14,FG,true),M);
        put(actions,link("清空",()->{ picked.clear();update(); }),53,M);
        TextView only = put(actions,link("只选推荐",()->{
            picked.clear();
            picked.addAll(suggested);
            update();
        }),78,M);
        only.setEnabled(!suggested.isEmpty());
        only.setAlpha(only.isEnabled()?1:.38f);
        list = put(page,new ListView(a),M,0,1);
        list.setDivider(new ColorDrawable(BG));
        list.setDividerHeight(dp(8));
        rows = new BaseAdapter() {
            public int getCount() { return ordered.size(); }
            public FrameReview getItem(int i) { return ordered.get(i); }
            public long getItemId(int i) { return i; }
            public View getView(int i, View recycled, ViewGroup parent) { return card(i); }
        };
        list.setAdapter(rows);
        fill(page,hint("点照片放大检查 · 闭眼判断仅作提示 · 勾选不会删片"),42);
        update();
    }

    private void update() {
        accept.setText("勾选 "+picked.size());
        accept.setEnabled(!picked.isEmpty());
        accept.setAlpha(accept.isEnabled()?1:.38f);
        rows.notifyDataSetChanged();
    }

    private View card(int position) {
        FrameReview frame = ordered.get(position);
        Shot shot = frame.shot;
        LinearLayout item = col();
        if (headings.containsKey(position)) fill(item,label(headings.get(position),14,FG,true),38);
        LinearLayout box = fill(item,row(),116);
        box.setBackground(round(TILE,14));
        pad(box,9,0);
        ImageView thumb = put(box,new ImageView(a),84,98);
        thumb.setScaleType(ImageView.ScaleType.FIT_CENTER);
        thumb.setContentDescription("放大"+shot.name);
        if (frame.signature!=null) {
            a.art(thumb,"review-"+shot.id,()->Library.preview(shot,288));
            touch(thumb,()->{
                List<Shot> photos = new ArrayList<>();
                for (FrameReview entry:ordered) photos.add(entry.shot);
                new AlbumLightbox(a,photos,null,picked,position,()->{ if(!closed) update(); },null,true);
            });
        }
        gap(box,10);
        LinearLayout data = flex(box,col(),W);
        if (suggested.contains(shot.id)) fill(data,label("推荐",13,GOLD,true),23);
        fill(data,label(shot.name,14,FG,true),25);
        if (frame.signature!=null) fill(data,label(frame.summary(),12,MUTED,false),23);
        fill(data,label(frame.eyes(),12,frame.closed>0?GOLD:MUTED,false),23);
        boolean on = picked.contains(shot.id);
        TextView select = put(box,centered(on?"✓":"○",21,on?GOLD:MUTED,true),37,54);
        select.setContentDescription((on?"取消勾选":"勾选")+shot.name);
        Runnable toggle = ()->{ if(!picked.remove(shot.id)) picked.add(shot.id); update(); };
        touch(select,toggle);
        touch(data,toggle);
        return item;
    }
}

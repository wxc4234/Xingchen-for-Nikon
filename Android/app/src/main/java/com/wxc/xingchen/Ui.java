package com.wxc.xingchen;

import android.app.*;
import android.content.*;
import android.content.res.*;
import android.graphics.*;
import android.graphics.Insets;
import android.graphics.drawable.*;
import android.os.*;
import android.text.*;
import android.util.TypedValue;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;
import java.util.function.Consumer;
import static android.view.Gravity.*;

class Ui {
    static final int BG=0xff0c0d0f, BAR=0xff121316, TILE=0xff1c1d21, RAISED=0xff26272b, LINE=0xff303137;
    static final int FG=0xfff6f6f7, MUTED=0xffa5a6ac, GOLD=0xffffce28, DARK=0xff161306, RED=0xffff7775, GREEN=0xff72d6a1;
    static final int M=ViewGroup.LayoutParams.MATCH_PARENT,W=ViewGroup.LayoutParams.WRAP_CONTENT;
    final MainActivity a;
    Ui(MainActivity activity) { a=activity; }

    Dialog fullPage(String title,LinearLayout body) {
        Dialog dialog=new Dialog(a,android.R.style.Theme_Material_NoActionBar);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        body.setBackgroundColor(BG);
        body.setOnApplyWindowInsetsListener((v,bars)->{
            Insets in=MainActivity.bars(bars);
            v.setPadding(in.left,in.top,in.right,in.bottom);
            return bars;
        });
        LinearLayout top=fill(body,row(),56);
        put(top,icon("back","返回",FG,false,dialog::dismiss),44,M);
        flex(top,centered(title,16,FG,true),M);
        gap(top,44);
        dialog.setContentView(body);
        dialog.show();
        dialog.getWindow().setLayout(M,M);
        return dialog;
    }

    static int dp(float d) { return Math.round(Resources.getSystem().getDisplayMetrics().density*d); }
    int px(int d) { return d<0?d:dp(d); }
    void pad(View v,int x,int y) { v.setPadding(dp(x),dp(y),dp(x),dp(y)); }
    void pad(View v,int l,int t,int r,int b) { v.setPadding(dp(l),dp(t),dp(r),dp(b)); }
    static GradientDrawable round(int color,float r) {
        GradientDrawable d=new GradientDrawable();
        d.setColor(color); d.setCornerRadius(dp(r)); return d;
    }
    static GradientDrawable outlined(int color,float r,int border,float stroke) {
        GradientDrawable d=round(color,r);
        d.setStroke(Math.max(1,dp(stroke)),border);
        return d;
    }
    void touch(View v,Runnable click) {
        v.setFocusable(true);
        v.setClickable(true);
        if(v instanceof FrameLayout) ((FrameLayout)v).setForegroundGravity(FILL);
        v.setForeground(new RippleDrawable(ColorStateList.valueOf(0x32ffffff),null,round(Color.WHITE,15)));
        v.setOnClickListener(x->click.run());
    }
    void clip(View v,int radius) {
        v.setBackground(round(TILE,radius));
        v.setClipToOutline(true);
    }
    LinearLayout col() {
        LinearLayout l=new LinearLayout(a);
        l.setOrientation(LinearLayout.VERTICAL);
        return l;
    }
    LinearLayout row() {
        LinearLayout l=new LinearLayout(a);
        l.setGravity(CENTER_VERTICAL); return l;
    }
    <T extends View> T put(LinearLayout p,T v,int width,int height) { return put(p,v,width,height,0); }
    <T extends View> T put(LinearLayout p,T v,int width,int height,float weight) {
        p.addView(v,new LinearLayout.LayoutParams(px(width),px(height),weight));
        return v;
    }
    <T extends View> T fill(LinearLayout p,T v,int height) { return put(p,v,M,height); }
    <T extends View> T flex(LinearLayout p,T v,int height) { return put(p,v,0,height,1); }
    <T extends View> T layer(FrameLayout p,T v,int w,int h,int gravity) {
        p.addView(v,new FrameLayout.LayoutParams(px(w),px(h),gravity)); return v;
    }
    void gap(LinearLayout p,int d) {
        boolean col=p.getOrientation()==LinearLayout.VERTICAL;
        put(p,new Space(a),col?1:d,col?d:1);
    }
    void stretch(LinearLayout p) { put(p,new Space(a),0,0,1); }
    void line(LinearLayout p) {
        View v=new View(a);v.setBackgroundColor(LINE);
        p.addView(v,new LinearLayout.LayoutParams(M,1));
    }
    TextView text(String s,float size,int color,boolean bold) {
        TextView label=new TextView(a);
        label.setText(s);
        label.setTextSize(TypedValue.COMPLEX_UNIT_SP,size);
        label.setTextColor(color);
        label.setIncludeFontPadding(false);
        label.setTypeface(Typeface.create(bold?"sans-serif-medium":"sans-serif",Typeface.NORMAL));
        label.setGravity(START|CENTER_VERTICAL);
        label.setLineSpacing(dp(2),1);
        return label;
    }
    TextView label(String s,float size,int color,boolean bold) {
        TextView t=text(s,size,color,bold);
        t.setMaxLines(1); t.setEllipsize(TextUtils.TruncateAt.END);
        return t;
    }
    TextView centered(String s,float size,int color,boolean bold) {
        TextView t=label(s,size,color,bold);t.setGravity(CENTER);return t;
    }
    TextView hint(String s) {
        TextView t=text(s,12,MUTED,false);
        t.setGravity(CENTER); t.setLineSpacing(dp(3),1);
        return t;
    }
    Glyph glyph(String name,int tint,float size) { return new Glyph(a,name,tint,size); }
    FrameLayout icon(String key,String title,int color,boolean disk,Runnable click) {
        FrameLayout box=new FrameLayout(a);
        if(disk) box.setBackground(round(RAISED,40));
        box.setContentDescription(title);
        layer(box,glyph(key,color,disk?19:22),M,M,CENTER);
        touch(box,click); return box;
    }
    TextView button(String s,boolean gold,Runnable click) {
        TextView t=centered(s,15,gold?DARK:FG,true);
        t.setBackground(round(gold?GOLD:RAISED,40));
        pad(t,12,0); touch(t,click);
        return t;
    }
    LinearLayout action(String key,String s,boolean gold,Runnable click) {
        LinearLayout l=row();
        l.setGravity(CENTER); l.setContentDescription(s);
        l.setBackground(round(gold?GOLD:RAISED,40));
        put(l,glyph(key,gold?DARK:FG,18),21,22); gap(l,6);
        put(l,centered(s,15,gold?DARK:FG,true),W,32); pad(l,10,0);
        touch(l,click); return l;
    }
    TextView link(String s,Runnable click) {
        TextView t=centered(s,14,GOLD,true);
        pad(t,6,0);touch(t,click);return t;
    }
    TextView chip(String s,boolean chosen,Runnable click) {
        TextView t=centered(s,13,chosen?DARK:FG,true);
        pad(t,15,0); t.setSelected(chosen);
        t.setBackground(round(chosen?GOLD:RAISED,25));touch(t,click);return t;
    }
    LinearLayout tool(String key,String s,boolean on,Runnable click) {
        LinearLayout l=col();
        l.setContentDescription(s); l.setSelected(on);
        l.setGravity(CENTER);
        int color=on?GOLD:MUTED;
        put(l,glyph(key,color,22),30,26);
        gap(l,3);
        fill(l,centered(s,11.5f,color,on),18);
        touch(l,click);return l;
    }
    LinearLayout scrollRow(LinearLayout parent,int height,int padding) {
        HorizontalScrollView sc=fill(parent,new HorizontalScrollView(a),height);
        sc.setHorizontalScrollBarEnabled(false); sc.setOverScrollMode(View.OVER_SCROLL_NEVER);
        LinearLayout line=row();pad(line,padding,0);
        sc.addView(line,new FrameLayout.LayoutParams(W,M));
        return line;
    }
    void reveal(View v) {
        v.post(()->{
            if(v.getParent() instanceof LinearLayout && v.getParent().getParent() instanceof HorizontalScrollView) {
                HorizontalScrollView scroll=(HorizontalScrollView)v.getParent().getParent();
                scroll.scrollTo(Math.max(0,v.getLeft()+(v.getWidth()-scroll.getWidth())/2),0);
            }
        });
    }
    ScrollView scroll(LinearLayout content) {
        ScrollView view=new ScrollView(a);
        view.setVerticalScrollBarEnabled(false);
        view.addView(content,new ViewGroup.LayoutParams(M,W));
        return view;
    }
    LinearLayout header(String title) {
        LinearLayout bar=row(); pad(bar,18,0,14,0);
        TextView h=label(title,23,FG,true); h.getPaint().setFakeBoldText(true);
        flex(bar,h,54);return bar;
    }
    LinearLayout section(String left,String right,Runnable onRight) {
        LinearLayout bar=row();
        TextView t=label(left,18,FG,true);t.getPaint().setFakeBoldText(true);
        flex(bar,t,43);
        if(right!=null) put(bar,link(right,onRight),W,42);
        return bar;
    }
    LinearLayout card() {
        LinearLayout box=col(); box.setBackground(round(TILE,20)); pad(box,16,14);
        return box;
    }

    class Sheet {
        final Dialog dialog=new Dialog(a,android.R.style.Theme_Material_NoActionBar);
        final LinearLayout body=col(), box=col();
        final String title;
        final ScrollView scroll;
        Sheet(String title) {
            this.title=title;
            dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
            box.setBackground(round(0xff17181c,25));
            LinearLayout top=fill(box,row(),63);
            pad(top,20,3,14,0);
            flex(top,label(title,18,FG,true),44);
            put(top,icon("close","关闭",FG,true,this::close),34,34);
            scroll=Ui.this.scroll(body);
            pad(body,17,2,17,22);
            fill(box,scroll,W);
            dialog.setContentView(box);
            dialog.setCanceledOnTouchOutside(true);
            Window w=dialog.getWindow();
            w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            w.setGravity(BOTTOM|CENTER_HORIZONTAL);
            w.setDimAmount(.63f);
            w.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
            box.setOnApplyWindowInsetsListener((v,bars)->{
                Insets in=MainActivity.bars(bars);
                v.setPadding(in.left,0,in.right,in.bottom);
                return bars;
            });
            dialog.setOnDismissListener(d->{ if(a.currentSheet==this) a.currentSheet=null; });
        }
        Sheet show() {
            if(a.isFinishing() || a.isDestroyed()) return this;
            if(a.currentSheet!=null && a.currentSheet!=this) a.currentSheet.close();
            a.currentSheet=this;
            dialog.show();
            Window w=dialog.getWindow();
            int width=Math.min(a.root.getWidth(),dp(580));
            if(width<=0) width=M;
            int limit=Math.max(dp(144),a.root.getHeight()-a.root.getPaddingTop()-dp(78));
            scroll.measure(View.MeasureSpec.makeMeasureSpec(Math.max(1,width),View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(limit,View.MeasureSpec.AT_MOST));
            if(scroll.getMeasuredHeight()>=limit) scroll.getLayoutParams().height=limit;
            w.setLayout(width,W); box.requestApplyInsets();
            return this;
        }
        void close() { if(dialog.isShowing()) dialog.dismiss(); }
        TextView info(String message) {
            TextView t=text(message,13,MUTED,false);
            t.setLineSpacing(dp(4),1);
            pad(t,4,6,4,12);
            return fill(body,t,W);
        }
        void head(String text) { fill(body,label(text,14,FG,true),35); }
        View option(String icon,String title,String note,Runnable callback) {
            LinearLayout line=row();line.setGravity(CENTER_VERTICAL);
            line.setBackground(round(RAISED,16));
            pad(line,13,10,10,10);
            line.setMinimumHeight(dp(57));
            if(icon!=null) { put(line,glyph(icon,GOLD,21),27,34); gap(line,11); }
            LinearLayout texts=flex(line,col(),W);
            fill(texts,text(title,15,FG,true),W);
            if(note!=null && !note.isEmpty()) { gap(texts,4); fill(texts,text(note,12,MUTED,false),W); }
            gap(line,7); put(line,glyph("next",MUTED,15),18,24);
            if(callback!=null) touch(line,()->{ close();callback.run(); });
            fill(body,line,W);gap(body,9);
            return line;
        }
        TextView main(String title,Runnable callback) {
            gap(body,6);
            return fill(body,button(title,true,()->{ close(); callback.run(); }),49);
        }
        EditText input(String hint,String initial) {
            EditText field=new EditText(a);
            field.setTextSize(15); field.setSingleLine(true); field.setTextColor(FG);
            field.setHintTextColor(MUTED);
            field.setText(initial); field.setHint(hint);field.setContentDescription(hint);
            field.setBackground(round(RAISED,12));pad(field,14,0);
            field.setFilters(new InputFilter[]{new InputFilter.LengthFilter(250)});
            fill(body,field,46);gap(body,9);return field;
        }
        CheckBox toggle(String title,boolean selected,Consumer<Boolean> update) {
            CheckBox box=new CheckBox(a);
            box.setText("  "+title); box.setTextColor(FG);box.setTextSize(14);box.setChecked(selected);
            box.setOnCheckedChangeListener((v,b)->update.accept(b));
            fill(body,box,43);return box;
        }
    }

    void confirm(String title,String message,String action,Runnable task) {
        Sheet sheet=new Sheet(title);
        sheet.info(message); sheet.main(action,task);
        fill(sheet.body,link("取消",sheet::close),46);
        sheet.show();
    }
    void info(String title,String message) {
        Sheet sheet=new Sheet(title);
        sheet.info(message);sheet.main("知道了",()->{});sheet.show();
    }

    interface SliderAction {
        void start();
        void update(int value);
        void finish();
        default String format(int value) { return Integer.toString(value); }
    }
    static String signed(int n) {
        return n==0?"0":(n>0?"+":"")+n;
    }
    SeekBar slider(LinearLayout box,String title,int min,int max,int value,int def,SliderAction listener) {
        LinearLayout row=fill(box,row(),43);
        pad(row,14,0);
        put(row,label(title,13,FG,true),title.length()>=4?66:45,37);
        SeekBar bar=flex(row,new SeekBar(a),42);
        bar.setContentDescription(title);
        bar.setMin(min); bar.setMax(max);bar.setProgress(value);
        bar.setThumbTintList(ColorStateList.valueOf(Color.WHITE));
        bar.setProgressTintList(ColorStateList.valueOf(GOLD));
        bar.setProgressBackgroundTintList(ColorStateList.valueOf(0xff38393d));
        TextView amount=put(row,centered(listener.format(value),12,GOLD,true),52,38);
        amount.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        amount.setContentDescription("复位"+title);
        touch(amount,()->{
            listener.start(); bar.setProgress(def);
            amount.setText(listener.format(def));listener.update(def);listener.finish();
        });
        bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            boolean tracking;
            @Override public void onStartTrackingTouch(SeekBar seek) { tracking=true; listener.start(); }
            @Override public void onStopTrackingTouch(SeekBar seek) { tracking=false; listener.finish(); }
            @Override public void onProgressChanged(SeekBar seek,int next,boolean fromUser) {
                if(!fromUser) return;
                if(!tracking) listener.start();
                amount.setText(listener.format(next));
                listener.update(next);
                if(!tracking) listener.finish();
            }
        });
        return bar;
    }
}

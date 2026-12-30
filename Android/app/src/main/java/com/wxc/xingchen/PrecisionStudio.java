package com.wxc.xingchen;

import android.app.Dialog;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Insets;
import android.view.MotionEvent;
import android.view.View;
import android.view.Window;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.function.Consumer;
import java.util.function.IntConsumer;
import static com.wxc.xingchen.LocalEdits.*;

final class PrecisionStudio extends Ui {
    static final int PRO=0, LOCAL=1, PERSPECTIVE=2;
    private static final String[] TITLES={"专业","局部","透视校正"};
    final int mode;
    private final Shot shot;
    private final Edit original;
    private final Edit draft;
    private final Consumer<Edit> apply;
    private final Dialog dialog;
    private final ProColor pro;
    final LocalEdits local;
    private LocalCanvas photo;
    private LinearLayout panel;
    private TextView accept, message;
    private Bitmap quick;
    Bitmap source, before, current;
    private Tone tone;
    volatile boolean closed;
    private volatile int frameID;
    private boolean failed, rendering, liveFrame, sliding;
    boolean comparing, adjusting, loading=true;
    int group, color, pen, radius=27, width=65;
    private int channel, grade=1, control, index=-1;
    boolean picker=true, repair, showMask=true;

    PrecisionStudio(MainActivity activity, Shot photo, Edit edit, int mode, Consumer<Edit> apply, Runnable close) {
        super(activity);
        this.mode = mode;
        this.shot = photo;
        this.apply = apply;
        original = edit.copy();
        draft = edit.copy();
        pro = draft.pro == null ? new ProColor() : draft.pro;
        local = draft.local == null ? new LocalEdits() : draft.local;
        if (mode==LOCAL && !local.empty()) focus(local.layers.size()-1);
        dialog = new Dialog(a,android.R.style.Theme_Material_NoActionBar);
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
        dialog.setOnDismissListener(d -> { closed = true; close.run(); });
    }

    void close() {
        closed = true;
        dialog.dismiss();
    }

    private Edit result() {
        if (mode==PRO) draft.pro = pro.empty() ? null : pro;
        if (mode==LOCAL) draft.local = local.empty() ? null : local;
        return draft.copy();
    }

    private Edit display(Edit edit) {
        Edit copy = edit.copy();
        if (mode==LOCAL) copy.resetCrop();
        copy.mark = copy.border = 0;
        return copy;
    }

    void show() {
        mount();
        dialog.show();
        dialog.getWindow().setLayout(M,M);
        a.develop.execute(() -> {
            try {
                Bitmap image = Engine.source(shot,original,1440);
                if (closed) return;
                quick = Engine.fit(image,800);
                if (original.auto) tone = Tone.measure(image);
                Bitmap entry = a.engine.compose(image,shot,display(original),tone,original,false,false);
                a.main.post(() -> {
                    if (closed) return;
                    current = before = entry;
                    source = image;
                    loading = false;
                    controls();
                    photo.selectionChanged();
                });
            } catch (Exception | OutOfMemoryError err) {
                a.main.post(() -> {
                    if (closed) return;
                    a.toast(MainActivity.explain(err));
                    close();
                });
            }
        });
    }

    void mount() {
        if (closed) return;
        LinearLayout page = col();
        page.setBackgroundColor(BG);
        page.setOnApplyWindowInsetsListener((v,bars) -> {
            Insets in = MainActivity.bars(bars);
            v.setPadding(in.left,in.top,in.right,in.bottom);
            return bars;
        });
        LinearLayout top = fill(page,row(),50);
        put(top,link("取消",this::close),68,M).setTextColor(FG);
        flex(top,centered(TITLES[mode],17,FG,true),M);
        accept = put(top,link("应用",() -> {
            if (!readyToApply()) return;
            apply.accept(result());
            close();
        }),68,M);
        boolean wide = a.getResources().getConfiguration().orientation==Configuration.ORIENTATION_LANDSCAPE;
        LinearLayout layout = put(page,wide?row():col(),M,0,1);
        photo = new LocalCanvas(this);
        LinearLayout bottom = col();
        bottom.setBackgroundColor(BAR);
        if (wide) {
            flex(layout,photo,M);
            put(layout,bottom,Math.min(380,a.getResources().getConfiguration().screenWidthDp/2),M);
        } else {
            put(layout,photo,M,0,1);
            fill(layout,bottom,Math.min(292,a.getResources().getConfiguration().screenHeightDp/2));
        }
        LinearLayout status = fill(bottom,row(),40);
        put(status,link("重置",this::reset),56,M);
        message = flex(status,centered("",11,MUTED,false),M);
        TextView compare = put(status,centered("按住对比",12,FG,true),76,M);
        compare.setOnTouchListener((v,event) -> {
            if (before==null) return false;
            comparing = event.getActionMasked()==MotionEvent.ACTION_DOWN || event.getActionMasked()==MotionEvent.ACTION_MOVE;
            compare.setTextColor(comparing?GOLD:FG);
            photo.invalidate();
            return true;
        });
        panel = col();
        ScrollView scroller = scroll(panel);
        put(bottom,scroller,M,0,1);
        dialog.setContentView(page);
        comparing = adjusting = sliding = false;
        controls();
        photo.selectionChanged();
        // 转屏可能中断拖动，重新渲染最终帧后才允许应用。
        if (liveFrame) render(false);
    }

    private void reset() {
        if (loading) return;
        if (mode==PRO) {
            Arrays.fill(pro.values,0);
            draft.knobs[5] = draft.knobs[6] = 0;
        } else if (mode==LOCAL) {
            local.layers.clear();
            local.fixes.clear();
            index = -1;
            picker = true;
            repair = false;
        } else draft.vertical = draft.horizontal = 0;
        refresh();
    }

    private void refresh() {
        controls();
        photo.selectionChanged();
        render(false);
    }

    // 拖动时合并过时帧。已进入后台队列的任务仅持有该次编辑的不可变副本。
    void render(boolean live) {
        if (closed || loading) return;
        int ticket = ++frameID;
        liveFrame = live;
        rendering = true;
        enableApply();
        Edit value = display(result());
        a.develop.execute(() -> {
            if (closed || ticket!=frameID) return;
            try {
                Bitmap frame = a.engine.compose(live?quick:source,shot,value,tone,original,false,false);
                a.main.post(() -> {
                    if (closed || ticket!=frameID) return;
                    rendering = false;
                    current = frame;
                    photo.invalidate();
                    failed = false;
                    enableApply();
                });
            } catch (Exception | OutOfMemoryError err) {
                a.main.post(() -> {
                    if (closed || ticket!=frameID) return;
                    failed = true;
                    rendering = false;
                    enableApply();
                    a.toast(MainActivity.explain(err));
                });
            }
        });
    }

    private boolean readyToApply() {
        return !loading && !rendering && !failed && !liveFrame && !sliding && !photo.painting;
    }

    void enableApply() {
        accept.setEnabled(readyToApply());
        accept.setAlpha(accept.isEnabled()?1:.38f);
    }

    void controls() {
        enableApply();
        panel.removeAllViews();
        if (loading) {
            message.setText(source==null?"正在载入照片…":"正在本机识别选区…");
            return;
        }
        if (mode==LOCAL) localControls();
        else if (mode==PRO) proControls();
        else {
            message.setText("沿参考线校正");
            knob("垂直",-100,100,draft.vertical,0,v->draft.vertical=v);
            knob("水平",-100,100,draft.horizontal,0,v->draft.horizontal=v);
            fill(panel,hint("校正将裁去部分边缘，可以继续调整裁切。"),38);
        }
    }

    private void knob(String title,int min,int max,int value,int initial,IntConsumer write) {
        boolean mask = title.equals("羽化") || title.equals("半径") || title.equals("笔宽");
        slider(panel,title,min,max,value,initial,new SliderAction() {
            public void start() { sliding = true; adjusting = !mask; enableApply(); photo.invalidate(); }
            public void update(int v) {
                write.accept(v);
                if (mask) photo.selectionChanged();
                if (!title.equals("笔宽") && !repair) render(true);
            }
            public void finish() { sliding = adjusting = false; photo.invalidate(); render(false); }
            public String format(int v) {
                return title.equals("EV") ? String.format(Locale.US,"%+.2f",v*.01) : Integer.toString(v);
            }
        });
    }

    private TextView tab(LinearLayout line,String title,boolean active,Runnable click) {
        TextView text = flex(line,centered(title,12,active?DARK:FG,true),33);
        text.setBackground(round(active?GOLD:TILE,8));
        touch(text,click);
        return text;
    }
    private void tabs(String[] names,int selected,IntConsumer select) {
        LinearLayout line = fill(panel,row(),40);
        pad(line,12,0);
        for (int i=0;i<names.length;i++) {
            if (i>0) gap(line,4);
            int idx = i;
            tab(line,names[i],i==selected,()->{ select.accept(idx); controls(); });
        }
    }
    private void parameter(String name,int i) {
        if (i==44 || i==45) {
            knob(name,-100,100,draft.knobs[i-39],0,v->draft.knobs[i-39]=v);
        } else knob(name,pro.min(i),pro.max(i),pro.values[i],0,v->pro.values[i]=v);
    }

    private void proControls() {
        message.setText(group==0?"点按照片取色":"点按数值还原该项");
        tabs(new String[]{"HSL","RGB 曲线","色彩分级","明暗细节"},group,v->group=v);
        if (group==0) {
            LinearLayout palette = fill(panel,row(),40);
            pad(palette,12,0);
            for(int i=0;i<8;i++) {
                int k = i;
                LinearLayout holder = flex(palette,row(),M);
                holder.setGravity(android.view.Gravity.CENTER);
                View dot = put(holder,new View(a),26,26);
                int rgb = Color.HSVToColor(new float[]{ProColor.ANCHORS[i],.86f,1});
                dot.setBackground(i==color ? outlined(rgb,14,Color.WHITE,2) : round(rgb,14));
                holder.setContentDescription(ProColor.NAMES[k]+"色");
                touch(holder,()->{ color = k; controls(); });
            }
            parameter("色相",color*3);
            parameter("饱和度",color*3+1);
            parameter("明度",color*3+2);
            fill(panel,link("还原"+ProColor.NAMES[color]+"色",()->{
                Arrays.fill(pro.values,color*3,color*3+3,0);
                refresh();
            }),34);
        } else if (group==1) {
            tabs(ProColor.CHANNELS,channel,v->channel=v);
            LinearLayout holder = fill(panel,row(),124);
            pad(holder,18,4);
            fill(holder,new ProGraph(a,pro,channel,this::render),M);
            fill(panel,hint("上下拖动控制点 · 双击还原"),34);
        } else if (group==2) {
            tabs(ProColor.GRADES,grade,v->grade=v);
            parameter("色相",36+2*grade);
            parameter("饱和度",37+2*grade);
            parameter("平衡",42);
            fill(panel,link("保护肤色  "+(pro.values[47]==0?"开":"关"),()->{
                pro.values[47] = 1-pro.values[47];
                refresh();
            }),34);
        } else {
            parameter("去朦胧",43);
            parameter("黑场",44);
            parameter("白场",45);
            parameter("纹理",46);
        }
    }

    LocalEdits.Layer layer() {
        return index>=0 && index<local.layers.size() ? local.layers.get(index) : null;
    }
    private void focus(int i) {
        index = i;
        repair = i<0;
        picker = false;
        pen = !repair && layer().kind==BRUSH ? 1 : 0;
        showMask = true;
        control = 0;
    }
    private void chooseLayer(int i) {
        focus(i);
        controls();
        photo.selectionChanged();
    }
    private void add(Layer layer) {
        local.layers.add(layer);
        focus(local.layers.size()-1);
        refresh();
    }

    private void create(int kind) {
        if (local.layers.size()>=12) { a.toast("最多 12 个选区"); return; }
        if (kind>=LINEAR) {
            Layer layer = new Layer(kind);
            layer.ev = 30;
            add(layer);
            return;
        }
        loading = true;
        controls();
        a.develop.execute(() -> {
            if (closed) return;
            try (SceneVision vision = new SceneVision(a)) {
                List<Layer> choices = vision.select(source,kind);
                a.main.post(() -> {
                    if (closed) return;
                    loading = false;
                    if (choices.size()==1) add(choices.get(0));
                    else {
                        controls();
                        Sheet s = new Sheet("选择人物（从左至右）");
                        for (int i=0;i<choices.size();i++) {
                            Layer selected = choices.get(i);
                            s.option("focus","第 "+(i+1)+" 位","",()->{ s.close(); add(selected); });
                        }
                        s.show();
                    }
                });
            } catch (Exception | LinkageError | OutOfMemoryError err) {
                a.main.post(() -> {
                    if (closed) return;
                    loading = false;
                    controls();
                    a.toast(MainActivity.explain(err));
                });
            }
        });
    }

    private void localControls() {
        Layer layer = layer();
        LinearLayout strip = scrollRow(panel,42,12);
        put(strip,chip("＋ 选区",picker,()->{
            if (layer!=null || repair) picker = !picker;
            controls();
            photo.selectionChanged();
        }),W,34);
        for (int i=0;i<local.layers.size();i++) {
            gap(strip,5);
            int k = i;
            boolean on = !picker && index==i;
            TextView item = put(strip,chip((i+1)+" "+NAMES[local.layers.get(i).kind],on,()->chooseLayer(k)),W,34);
            if (on) reveal(item);
        }
        if (!local.fixes.isEmpty() || repair) {
            gap(strip,5);
            TextView item = put(strip,chip("修复 "+local.fixes.size(),!picker && repair,()->chooseLayer(-1)),W,34);
            if (!picker && repair) reveal(item);
        }
        if (picker) {
            message.setText("按原片定位 · 应用时恢复构图");
            for (int row=0;row<3;row++) {
                LinearLayout choices = fill(panel,row(),46);
                pad(choices,12,0);
                for (int k=0;k<3;k++) {
                    int kind = row*3+k;
                    if (k>0) gap(choices,7);
                    tab(choices,kind==8?"污点修复":NAMES[kind],false,()->{
                        if (kind==8) chooseLayer(-1);
                        else create(kind);
                    });
                }
            }
            fill(panel,hint("在设备上识别，选区可用画笔修正"),34);
        } else if (repair) {
            message.setText(local.fixes.isEmpty() ? "点按瑕疵或拖至干净的取样区" : "拖动金色圆点重新取样");
            knob("半径",4,100,radius,27,v->radius=v);
            fill(panel,link("撤销修复  ·  "+local.fixes.size()+" / 100",()->{
                if (!local.fixes.isEmpty()) local.fixes.remove(local.fixes.size()-1);
                refresh();
            }),46);
        } else if (layer!=null) {
            message.setText(pen!=0 ? "在照片上涂抹以增减选区" : layer.kind==RADIAL ? "拖动调整圆心" :
                layer.kind==LINEAR ? "从强调区域向外拖动" : "仅调整选区 · 红色不会导出");
            LinearLayout actions = fill(panel,row(),44);
            pad(actions,8,0);
            tab(actions,showMask?"隐藏":"显示",showMask,()->{ showMask = !showMask; controls(); photo.selectionChanged(); });
            gap(actions,4);
            tab(actions,"反选",layer.inverted,()->{ layer.invertSelection(); showMask = true; refresh(); });
            for (int i=1;i<=2;i++) {
                int k = i;
                gap(actions,4);
                tab(actions,i==1?"加笔":"橡皮",pen==i,()->{
                    pen = pen==k && layer.kind!=BRUSH ? 0 : k;
                    showMask = true;
                    controls();
                    photo.selectionChanged();
                });
            }
            gap(actions,4);
            tab(actions,"撤一笔",false,()->{
                if (!layer.strokes.isEmpty()) layer.strokes.remove(layer.strokes.size()-1);
                refresh();
            });
            put(actions,icon("trash","移除选区",FG,false,()->{
                local.layers.remove(index);
                if (local.layers.isEmpty()) { picker = true; index = -1; }
                else focus(local.layers.size()-1);
                refresh();
            }),38,38);
            if (pen!=0) knob("笔宽",5,400,width,65,v->width=v);
            else if (layer.kind==RADIAL) knob("半径",10,1000,layer.radius,235,v->layer.radius=v);
            tabs(new String[]{"曝光","色温","饱和度","纹理","羽化"},control,v->control=v);
            switch(control) {
                case 0: knob("EV",-300,300,layer.ev,0,v->layer.ev=v); break;
                case 1: knob("色温",-100,100,layer.warmth,0,v->layer.warmth=v); break;
                case 2: knob("饱和度",-100,100,layer.saturation,0,v->layer.saturation=v); break;
                case 3: knob("纹理",-100,100,layer.texture,0,v->layer.texture=v); break;
                case 4: knob("羽化",0,100,layer.feather,24,v->layer.feather=v); break;
            }
        }
    }
}

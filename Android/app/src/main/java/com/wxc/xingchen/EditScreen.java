package com.wxc.xingchen;

import android.content.*;
import android.graphics.*;
import android.text.*;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;
import java.util.function.*;
import org.json.*;
import static android.view.Gravity.*;

final class EditScreen extends Ui implements PreviewPipeline.Listener,PhotoStage.Events {
    private static final int FILM=0,TUNE=1,RAW=2,CROP=3,FRAME=4,MARK=5;
    private static final String[] LABELS={"滤镜","调节","RAW","裁切","边框","水印"};
    private static final String[] ICONS={"filters","tune","raw","crop","frame","mark"};
    final Shot shot;
    final Edit initial;
    private final PreviewPipeline pipe;
    private final ArrayDeque<Edit> undo=new ArrayDeque<>(),redo=new ArrayDeque<>();
    private Edit e,start,boxStart;
    private PrecisionStudio precision;
    private PhotoStage stage;
    private Bitmap image,original;
    private int[] hist;
    private FrameLayout canvas;
    private ProgressBar loading;
    private LinearLayout top,tabs,tools,bottom,status;
    private TextView comparing,caption,notice;
    private int tab,group,knob,rawKnob;
    private boolean full,histogram,closed,autoControl,failed,waitRaw;
    private String scene="",failure;
    private final Runnable progress=()->{ if(!closed && loading!=null) loading.setVisibility(View.VISIBLE); };

    EditScreen(MainActivity activity,Shot shot) {
        super(activity);
        this.shot=shot;
        initial=shot.edit.copy();
        e=initial.copy();
        if(shot.raw) {
            tab=RAW;
            if(!e.sourceChosen && !e.styled() && a.preferences.getBoolean("embedded",false)) e.camera=true;
        }
        if(!e.film.isEmpty()) {
            group=6;
            for(int i=0;i<Films.SETS.length;i++) if(Arrays.asList(Films.SETS[i]).contains(e.film)) {group=i;break;}
        }
        pipe=new PreviewPipeline(a,shot,this);
    }

    void mount() {
        a.root.removeAllViews();
        LinearLayout page=col();
        a.root.addView(page,new FrameLayout.LayoutParams(M,M));
        top=fill(page,row(),50);
        boolean horizontal=a.getResources().getConfiguration().orientation==android.content.res.Configuration.ORIENTATION_LANDSCAPE && !full;
        LinearLayout layout=put(page,horizontal?row():col(),M,0,1);
        LinearLayout preview=col();
        if(horizontal) flex(layout,preview,M); else put(layout,preview,M,0,1);
        canvas=put(preview,new FrameLayout(a),M,0,1);canvas.setBackgroundColor(Color.BLACK);
        stage=layer(canvas,new PhotoStage(a,this),M,M,CENTER);
        stage.setContent(image,original,hist); stage.mode(tab==CROP,full,e);
        comparing=layer(canvas,centered("原图",12,FG,true),78,32,TOP|CENTER_HORIZONTAL);
        comparing.setBackground(round(0xbb16171b,22)); comparing.setTranslationY(dp(12));
        comparing.setVisibility(View.GONE);
        loading=layer(canvas,new ProgressBar(a),23,23,TOP|END);
        loading.setTranslationX(-dp(13)); loading.setTranslationY(dp(13));
        loading.setVisibility(image==null?View.VISIBLE:View.GONE);
        notice=layer(canvas,hint(""),M,W,BOTTOM);
        notice.setBackgroundColor(0xd01c1d20);
        pad(notice,17,10);notice.setVisibility(View.GONE);
        status=fill(preview,row(),39);
        LinearLayout pane=col();
        if(horizontal) {
            put(layout,scroll(pane),Math.min(393,a.getResources().getConfiguration().screenWidthDp/2),M);
        } else if(!full) fill(layout,pane,W);
        line(pane);
        tabs=fill(pane,row(),58);
        tools=fill(pane,col(),174);
        tools.setGravity(CENTER_VERTICAL);
        bottom=fill(pane,row(),70);
        pad(bottom,16,8,16,11);
        bars();
        controls();
        if(failure!=null) failed(failure,waitRaw);
        if(precision!=null) precision.mount();
    }
    void start() { render(false); }
    void stop() {
        closed=true;a.main.removeCallbacks(progress);pipe.stop();
        if (a.smartStudio != null) a.smartStudio.close();
        if (precision != null) precision.close();
    }
    void back() {
        if(full) zoom();
        else if(tab==CROP) switchTab(TUNE);
        else a.dismissEditor(true);
    }
    void checkpoint() {
        if(closed||!shot.file.exists()) return;
        if(!shot.edit.previewKey().equals(e.previewKey())) persist();
    }
    boolean persist() {
        try {
            if(!shot.edit.previewKey().equals(e.previewKey())) a.library.edit(shot,e);
            return true;
        } catch(IOException err) { a.toast(err.getMessage());return false; }
    }
    private void render(boolean live) {
        if(closed) return;
        a.main.removeCallbacks(progress);
        if(!live) a.main.postDelayed(progress,180);
        pipe.request(new PreviewPipeline.Request(e,tab==CROP,live,full,histogram));
    }

    @Override public void frame(Bitmap result,Bitmap reference,int[] bins,String summary,boolean live) {
        image=result; original=reference; hist=bins;scene=summary;
        stage.setContent(image,original,bins);
        if(live && reference==null) {
            notice.setText("正在显影 RAW，暂时显示机内预览");notice.setVisibility(View.VISIBLE);
            return;
        }
        if(!live) {
            failure=null;failed=false;waitRaw=false;
            a.main.removeCallbacks(progress);
            loading.setVisibility(View.GONE);
            notice.setVisibility(View.GONE);
        }
        if(caption!=null && autoControl && e.auto && tab==TUNE) caption.setText(scene.isEmpty()?"按照片光线调整":scene);
    }
    @Override public void failed(String reason,boolean rawFailure) {
        failure=reason;waitRaw=rawFailure;failed=true;
        a.main.removeCallbacks(progress);
        loading.setVisibility(View.GONE);
        notice.setText(reason+(rawFailure?"\n点这里切换至机内色彩":""));
        notice.setVisibility(View.VISIBLE);
        notice.setOnClickListener(rawFailure?v->source(true):null);
    }
    @Override public void compare(boolean value) { comparing.setVisibility(value?View.VISIBLE:View.GONE); }
    @Override public void crop(RectF rect,boolean finish) {
        if(boxStart==null) boxStart=e.copy();
        e.crop=new RectF(rect);
        if(finish) { push(boxStart);boxStart=null;bars(); }
    }
    @Override public void zoom() {
        if(tab==CROP||image==null) return;
        full=!full;mount();render(false);
    }

    private void bars() {
        top.removeAllViews();tabs.removeAllViews();bottom.removeAllViews();status.removeAllViews();
        pad(top,7,0,9,0);
        put(top,icon(full?"close":"back",full?"关闭预览":"完成编辑",FG,false,()->{
            if(full) zoom();else a.dismissEditor(true);
        }),42,46);
        TextView name=flex(top,label(shot.name,14,FG,true),45);
        name.setEllipsize(TextUtils.TruncateAt.MIDDLE);
        if(!full) {
            put(top,icon("undo","撤销",undo.isEmpty()?0xff585961:FG,false,()->undo(false)),42,45).setEnabled(!undo.isEmpty());
            put(top,icon("redo","重做",redo.isEmpty()?0xff585961:FG,false,()->undo(true)),42,45).setEnabled(!redo.isEmpty());
            put(top,icon("more","更多编辑操作",FG,false,this::menu),42,45);
        } else put(top,label("双指缩放",12,MUTED,false),W,46);
        pad(status,7,0);
        put(status,icon(shot.liked?"liked":"heart",shot.liked?"取消收藏":"收藏",shot.liked?GOLD:FG,false,()->{
            shot.liked=!shot.liked;
            try { a.library.save(shot); } catch(IOException err) { shot.liked=!shot.liked;a.toast(err.getMessage()); }
            bars();
        }),41,38);
        String type=shot.raw?(e.camera?"机内色彩":"RAW 显影"):shot.ext();
        TextView spec=put(status,label((shot.sample?"样片 · ":"")+type+(shot.stars==0?"":"  ★ "+shot.stars)+"  ⓘ",12.5f,shot.raw?GOLD:MUTED,true),W,38);
        touch(spec,()->a.hub.details(shot,this::bars));
        stretch(status);
        TextView hold=put(status,centered("按住对比",12,MUTED,false),82,38);
        hold.setOnTouchListener((v,event)->{
            if(event.getActionMasked()==MotionEvent.ACTION_DOWN) stage.compare(true);
            if(event.getActionMasked()==MotionEvent.ACTION_UP||event.getActionMasked()==MotionEvent.ACTION_CANCEL) stage.compare(false);
            return true;
        });
        put(status,icon(tab==CROP?"done":full?"close":"zoom",tab==CROP?"确认裁切":full?"收起":"放大查看",tab==CROP?GOLD:FG,false,
            ()->{if(tab==CROP) switchTab(TUNE);else zoom();}),42,38);
        if(full) return;
        pad(tabs,7,0);
        for(int i=0;i<LABELS.length;i++) {
            if(i==RAW&&!shot.raw) continue;
            int k=i;
            flex(tabs,tool(ICONS[i],LABELS[i],i==tab,()->switchTab(k)),M);
        }
        flex(tabs,tool("hist","专业",e.pro!=null,()->openPrecision(PrecisionStudio.PRO)),M);
        flex(tabs,tool("focus","局部",e.local!=null,()->openPrecision(PrecisionStudio.LOCAL)),M);
        LinearLayout optimize=flex(bottom,action("auto",e.auto?"已优化":"一键优化",false,()->{
            boolean enable=!e.auto;
            if(enable) {tab=TUNE;autoControl=true;}
            change(v->{v.auto=enable;if(enable && v.autoMix==0) v.autoMix=85;});
        }),M);
        if(e.auto) ((TextView)optimize.getChildAt(2)).setTextColor(GOLD);
        pad(optimize, 1, 0);
        ((TextView)optimize.getChildAt(2)).setTextSize(14);
        gap(bottom, 7);
        TextView smart = flex(bottom, button("智能出片", false, () -> {
            if (a.smartStudio == null) {
                a.smartStudio = new SmartStudio(a, shot, e, look -> change(v -> v.smart = look), this::controls);
                a.smartStudio.show();
            }
        }), M);
        pad(smart, 2, 0);
        smart.setTextSize(14);
        smart.setTextColor(e.smart == null ? FG : GOLD);
        gap(bottom, 7);
        TextView save = flex(bottom,button("保存与分享",true,()->{ if(persist()) a.hub.export(Collections.singletonList(shot),false); }),M);
        pad(save, 2, 0);
        save.setTextSize(14);
    }

    private void controls() {
        tools.removeAllViews();caption=null;
        if(full) return;
        switch(tab) {
            case FILM: films();break;
            case TUNE: tune();break;
            case RAW: raw();break;
            case CROP: cropControls();break;
            case FRAME: border();break;
            case MARK: watermark();break;
        }
    }
    private void openPrecision(int mode) {
        if(precision!=null) return;
        precision = new PrecisionStudio(a,shot,e,mode,next->{
            Edit prior = e;
            e = next;
            push(prior);
            reload();
        },()->precision=null);
        precision.show();
    }
    private void switchTab(int k) {
        if(tab==k) return;
        boolean layout=tab==CROP || k==CROP;
        tab=k;
        stage.mode(tab==CROP,full,e);
        bars();controls();
        if(layout) render(false);
    }
    private void push(Edit prior) {
        if(prior==null || prior.previewKey().equals(e.previewKey())) return;
        undo.addLast(prior);if(undo.size()>80) undo.removeFirst();redo.clear();
    }
    private void change(Consumer<Edit> mutation) {
        Edit old=e.copy();mutation.accept(e);push(old);
        reload();
    }
    private void reload() {
        stage.mode(tab==CROP,full,e);
        bars();controls();render(false);
    }
    private void undo(boolean forward) {
        ArrayDeque<Edit> from=forward?redo:undo;
        if(from.isEmpty()) return;
        (forward?undo:redo).addLast(e.copy());
        e=from.removeLast();
        if(!e.auto) autoControl=false;
        reload();
    }

    private void knob(String label,int min,int max,int value,int initial,IntConsumer apply,IntFunction<String> format) {
        slider(tools,label,min,max,value,initial,new SliderAction(){
            public void start() { start=e.copy(); }
            public void update(int value) { apply.accept(value);render(true); }
            public void finish() { push(start);start=null; bars();render(false); }
            public String format(int v) { return format.apply(v); }
        });
    }
    private void choose(String[] names,int active,IntConsumer use) {
        LinearLayout strip=scrollRow(tools,44,14);
        for(int i=0;i<names.length;i++) {
            final int j=i;
            TextView item=put(strip,chip(names[i],i==active,()->use.accept(j)),W,34);
            gap(strip,7);
            if(i==active) reveal(item);
        }
    }

    private void tune() {
        LinearLayout strip=scrollRow(tools,48,14);
        if(e.auto) {
            put(strip,chip("自动优化",autoControl,()->{autoControl=true;controls();}),W,35);gap(strip,8);
        }
        for(int i=0;i<Edit.KNOBS.length;i++) {
            final int index=i;
            boolean selected=knob==i&&!(autoControl&&e.auto);
            TextView v=put(strip,chip(Edit.KNOBS[i]+(e.knobs[i]==0?"":" ·"),selected,()->{knob=index;autoControl=false;controls();}),W,35);
            if(selected) reveal(v);
            gap(strip,7);
        }
        gap(tools,4);
        if(e.auto && autoControl) knob("强度",0,100,e.autoMix,85,v->e.autoMix=v,v->v+"%");
        else {
            int index=knob;
            boolean positive=index==11||index==13||index==14||index==15;
            int max=index==0?300:100;
            knob(Edit.KNOBS[index],positive?0:-max,max,e.knobs[index],0,v->e.knobs[index]=v,
                v->index==0?String.format(Locale.US,"%+.2f",v/100f):signed(v));
        }
        String s=e.auto&&autoControl?(scene.isEmpty()?"按照片光线调整":scene):"滑动实时预览  ·  轻点数值复位";
        caption=fill(tools,hint(s),32);
    }

    private void source(boolean camera) {
        change(v->{v.camera=camera;v.sourceChosen=true;});
    }
    private void raw() {
        LinearLayout bar=fill(tools,row(),39);pad(bar,15,0);
        flex(bar,chip("RAW 显影",!e.camera,()->source(false)),35);gap(bar,7);
        flex(bar,chip("机内色彩",e.camera,()->source(true)),35);
        if(e.camera) {
            gap(tools,11);
            fill(tools,hint("使用原件中的机内预览"+(shot.previewW>0?"  ·  "+shot.previewW+" × "+shot.previewH:"")+"\n保留机内配方，原始 NEF 仍可导出"),43);
            fill(tools,link("前往尼康云创挑选机身配方 ↗",a.hub::nikon),42);return;
        }
        LinearLayout strip=scrollRow(tools,45,14);
        for(int i=0;i<Edit.RAW.length;i++) {
            int k=i;
            TextView t=put(strip,chip(Edit.RAW[i],i==rawKnob,()->{rawKnob=k;controls();}),W,32);
            gap(strip,7);if(rawKnob==i) reveal(t);
        }
        int k=rawKnob;
        knob(Edit.RAW[k],k==3?0:k==0?-300:-100,k==0?300:100,e.raw[k],0,v->e.raw[k]=v,
            v->k==0?String.format(Locale.US,"%+.2f",v/100f):signed(v));
        LinearLayout recover=fill(tools,row(),36);pad(recover,16,0);
        flex(recover,label("松手后按原始数据重新显影",11.5f,MUTED,false),34);
        put(recover,link(e.recover?"✓ 高光恢复":"高光恢复",()->change(v->v.recover=!v.recover)),W,36);
    }

    private Set<String> pins() { return new LinkedHashSet<>(a.preferences.getStringSet("pins",Collections.emptySet())); }
    private void films() {
        LinearLayout tabs=scrollRow(tools,39,12);
        for(int i=0;i<Films.GROUPS.length;i++) {
            final int k=i;
            TextView t=put(tabs,centered(Films.GROUPS[i],14,i==group?GOLD:MUTED,i==group),54,38);
            t.setSelected(i==group);touch(t,()->{group=k;controls();});if(i==group) reveal(t);
        }
        LinearLayout row=scrollRow(tools,90,14);
        Set<String> names=new LinkedHashSet<>();
        names.add("");
        if(group==0 || group==6) names.addAll(pins());
        names.addAll(Arrays.asList(Films.SETS[group]));
        if(group==6) {
            names.addAll(a.engine.films.custom());
            put(row,icon("plus","导入 .cube",GOLD,true,()->a.picker(true,true)),42,42);
            gap(row,8);
            for (SmartLook look : a.smartShelf.all()) {
                Edit settings = e.copy();
                settings.smart = look;
                boolean active = look.samePalette(e.smart) && e.smart.name.equals(look.name);
                View sample = mini(look.name, settings, active, () -> {
                    change(v -> v.smart = look);
                    a.toast("已套用，可在「智能出片」调整强度");
                });
                put(row, sample, 70, 87);
                if (active) reveal(sample);
                gap(row, 9);
            }
            for(String key:a.preferences.getAll().keySet()) {
                if(!key.startsWith("look-")) continue;
                try {
                    Edit look=Edit.read(new JSONObject(a.preferences.getString(key,"{}")));
                    Edit applied=e.copy();
                    applied.paste(look,true,false);
                    View sample=mini(key.substring(5),applied,false,()->change(v->v.paste(look,true,false)));
                    put(row,sample,70,87);gap(row,9);
                    sample.setOnLongClickListener(v->{
                        confirm("移除预设","已应用此预设的照片不会改变。","移除",()->{
                            a.preferences.edit().remove(key).apply();controls();
                        });return true;
                    });
                } catch(JSONException ignored) {}
            }
        }
        for(String name:names) {
            Edit v=e.copy();v.film=name;v.mix=name.equals(e.film)?e.mix:a.engine.films.amount(name);
            boolean selected=name.equals(e.film);
            View t=put(row,mini(name.isEmpty()?"无滤镜":name,v,selected,()->change(edit->{
                edit.film=name;edit.mix=a.engine.films.amount(name);
            })),70,87);
            if(!name.isEmpty()) t.setOnLongClickListener(view->{
                Set<String> pinned=pins();
                if(pinned.contains(name)) { pinned.remove(name);a.toast("已从常用移除"); }
                else { pinned.add(name);a.toast(name+" 已收藏到常用"); }
                a.preferences.edit().putStringSet("pins",pinned).apply(); controls();return true;
            });
            if(selected && (group != 6 || e.smart == null)) reveal(t);
            gap(row,9);
        }
        knob("强度",0,100,e.mix,a.engine.films.amount(e.film),v->e.mix=v,v->v+"%");
        if(e.film.isEmpty()) {
            View slider=tools.getChildAt(tools.getChildCount()-1);
            slider.setAlpha(.42f);for(int i=0;i<((ViewGroup)slider).getChildCount();i++) ((ViewGroup)slider).getChildAt(i).setEnabled(false);
        }
    }
    private View mini(String label,Edit spec,boolean selected,Runnable click) {
        LinearLayout holder=col();holder.setGravity(CENTER);
        holder.setSelected(selected);holder.setContentDescription(label);
        ImageView v=fill(holder,new ImageView(a),59);
        clip(v,11); v.setScaleType(spec.border==0?ImageView.ScaleType.CENTER_CROP:ImageView.ScaleType.FIT_CENTER);
        if(selected) v.setForeground(outlined(0,11,GOLD,2.4f));
        fill(holder,centered(label,12,selected?GOLD:FG,true),25);
        touch(holder,click);
        a.proof(v,shot,spec,201);
        return holder;
    }
    void useLut(String name) {
        group=6;tab=FILM;
        change(v->{v.film=name;v.mix=75;});a.toast("滤镜已加入「我的」");
    }
    private void ratio(int k) {
        change(v->{
            v.ratio=k;
            if(k==0) return;
            float ar;
            if(shot.width>0 && shot.height>0) ar=shot.width/(float)shot.height;
            else if(original!=null) ar=original.getWidth()/(float)original.getHeight();
            else ar=1;
            if(shot.rotated()!=(v.turns%2!=0)) ar=1/ar;
            float t=k==1?1:Edit.RATIO[k]/ar;
            float w=Math.min(1,t),h=Math.min(1,1/t);
            float left=Math.max(0,Math.min(1-w,v.crop.centerX()-w/2)),top=Math.max(0,Math.min(1-h,v.crop.centerY()-h/2));
            v.crop.set(left,top,left+w,top+h);
        });
    }
    private void cropControls() {
        choose(Edit.RATIOS,e.ratio,this::ratio);
        knob("校正",-150,150,e.straight,0,v->e.straight=v,v->String.format(Locale.US,"%.1f°",v/10f));
        LinearLayout row=fill(tools,row(),46);pad(row,9,0,16,0);
        put(row,icon("rotate","旋转",GOLD,false,()->change(v->{
            RectF r=v.crop;
            v.crop=new RectF(1-r.bottom,r.left,1-r.top,r.right);
            v.turns=(v.turns+(v.mirror?3:1))%4;
            if(v.ratio>2) {
                int[] rotated={0,1,2,0,0,6,5,8,7,0};
                v.ratio=rotated[v.ratio];
            }
        })),46,44);
        put(row,icon("flip","水平翻转",GOLD,false,()->change(v->{
            RectF r=v.crop;v.crop=new RectF(1-r.right,r.top,1-r.left,r.bottom);v.mirror=!v.mirror;v.straight=-v.straight;
        })),46,44);
        put(row,link("透视",()->openPrecision(PrecisionStudio.PERSPECTIVE)),W,41);
        stretch(row);
        put(row,link("重置",()->change(Edit::resetCrop)),W,41);
        gap(row,11); put(row,button("完成裁切",true,()->switchTab(TUNE)),105,39);
        fill(tools,hint("拖动边角调整大小，拖动框内移动选区"),31);
    }
    private void border() {
        LinearLayout row=scrollRow(tools,94,14);
        for(int i=0;i<Edit.BORDERS.length;i++) {
            int b=i; Edit v=e.copy();v.border=i;
            View preview=put(row,mini(Edit.BORDERS[i],v,e.border==i,()->change(edit->edit.border=b)),77,89);
            gap(row,9);if(e.border==b)reveal(preview);
        }
        knob("宽度",1,18,e.borderWidth,6,v->e.borderWidth=v,v->v+"%");
        fill(tools,hint("边框可与水印叠加，导出时保留完整照片"),29);
    }
    private void watermark() {
        LinearLayout strip=scrollRow(tools,42,14);
        for(int i=0;i<Edit.MARKS.length;i++) {
            int k=i;
            TextView v=put(strip,chip(Edit.MARKS[i],i==e.mark,()->{
                if(k>=1 && k<=4 && Frames.lines(shot,e).isEmpty()) { editText(k);return; }
                if(k==5 && e.text.isEmpty()) { editText(k);return; }
                change(t->t.mark=k);
            }),W,33);gap(strip,7); if(i==e.mark) reveal(v);
        }
        if(e.mark==0) {
            LinearLayout bar=fill(tools,row(),64);pad(bar,16,0);
            LinearLayout meta=flex(bar,col(),W);
            String camera=shot.camera();
            fill(meta,label((camera.isEmpty()?"未记录机型":camera)+(shot.sample?"  ·  示例参数":""),14,FG,true),25);
            fill(meta,label(shot.spec().isEmpty()?"没有拍摄参数，可以手动补填":shot.spec(),12,MUTED,false),22);
            put(bar,link("编辑参数",()->editText(1)),W,43);
            LinearLayout call=fill(tools,row(),48);pad(call,15,0);
            flex(call,button("Nikon  参数水印",true,()->{
                if(Frames.lines(shot,e).isEmpty()) editText(1); else change(t->t.mark=1);
            }),43);
            gap(call,10);flex(call,button("文字签名",false,()->editText(5)),43);
            return;
        }
        LinearLayout faces=scrollRow(tools,43,14);
        for(int i=0;i<Frames.FONTS.length;i++) {
            int index=i;
            boolean on=e.font==i;
            LinearLayout item=put(faces,row(),W,36);
            item.setContentDescription("字体"+Frames.FONTS[i]);
            item.setSelected(on);
            item.setBackground(on?outlined(0x26ffcd2b,11,GOLD,1.2f):round(RAISED,11));pad(item,10,0);
            TextView sample=put(item,label("35mm",16,on?GOLD:FG,false),W,35);
            sample.setTypeface(Frames.font(i,true));
            gap(item,5);
            put(item,centered(Frames.FONTS[i],12,on?GOLD:FG,false),W,30);
            touch(item,()->change(v->v.font=index));gap(faces,8);
            if(on) reveal(item);
        }
        LinearLayout line=fill(tools,row(),40);pad(line,16,0,11,0);
        LinearLayout copy=flex(line,col(),W);
        fill(copy,label(e.mark==5?(e.text.isEmpty()?"星辰":e.text):Frames.body(shot,e)+(shot.sample?"  ·  示例参数":""),13,FG,true),20);
        fill(copy,label(e.mark==5?"轻点右侧修改签名":Frames.specs(shot,e),11.5f,MUTED,false),18);
        put(line,link("字色与参数",()->editText(e.mark)),W,40);
        if(e.mark<=3) choose(Edit.FORMATS,e.format,i->change(t->t.format=i));
        else choose(new String[]{"左下","居中","右下"},e.position,i->change(t->t.position=i));
    }
    private void editText(int mark) {
        Sheet s=new Sheet("水印设置");
        Edit temp=e.copy();temp.mark=mark;
        TextView preview=fill(s.body,centered("",16,FG,true),65);
        preview.setMaxLines(2);
        preview.setBackground(round(0xff303137,13));
        Runnable update=()->{
            preview.setText(mark==5?(temp.text.isEmpty()?"星辰":temp.text):
                (Frames.body(shot,temp)+"\n"+Frames.specs(shot,temp)).trim());
            preview.setTextColor(Frames.INKS[temp.ink]);preview.setTypeface(Frames.font(temp.font,false));
            preview.setTextSize(15f*temp.size/100);
        };
        update.run();
        a.hub.choose(s.body,Frames.FONTS,temp.font,v->{temp.font=v;update.run();});
        LinearLayout inks=fill(s.body,row(),44);
        for(int i=0;i<Frames.INKS.length;i++) {
            int n=i;
            FrameLayout holder=flex(inks,new FrameLayout(a),44);
            TextView swatch=layer(holder,centered(temp.ink==n?"✓":"",15,DARK,true),30,30,CENTER);
            swatch.setBackground(round(Frames.INKS[i],20));swatch.setContentDescription("字色"+Frames.COLORS[i]);
            touch(holder,()->{
                temp.ink=n;update.run();
                for(int j=0;j<inks.getChildCount();j++) ((TextView)((FrameLayout)inks.getChildAt(j)).getChildAt(0)).setText(j==n?"✓":"");
            });
        }
        field(s,"字号",78,140,temp.size,100,v->{temp.size=v;update.run();});
        field(s,"不透明度",25,100,temp.opacity,100,v->temp.opacity=v);
        if(mark==1) field(s,"虚化",5,100,temp.blur,65,v->temp.blur=v);
        if(mark<=3) field(s,"留白",45,180,temp.matte,100,v->temp.matte=v);
        s.head(mark==5?"文字签名":"签名与拍摄参数");
        EditText text=s.input("文字签名，可留空",temp.text);
        EditText body=s.input(shot.camera().isEmpty()?"机型，例如 Nikon Z 50II":shot.camera(),temp.body);
        EditText specs=s.input(shot.spec().isEmpty()?"例如 24mm f/4.2 1/50s ISO100":shot.spec(),temp.specs);
        if(mark!=5) {
            s.info("机型和参数留空会自动读取原片。手填内容只用于这张照片的水印。");
            s.toggle("显示机型",temp.showBody,v->{temp.showBody=v;update.run();});
            s.toggle("显示拍摄参数",temp.showSpecs,v->{temp.showSpecs=v;update.run();});
            if(!shot.lens.isEmpty()) s.toggle("显示镜头",temp.showLens,v->temp.showLens=v);
            if(shot.taken>0) s.toggle("显示拍摄日期",temp.showDate,v->temp.showDate=v);
        } else { body.setVisibility(View.GONE);specs.setVisibility(View.GONE); }
        TextWatcher observer=new TextWatcher() {
            public void beforeTextChanged(CharSequence v,int start,int count,int after) {}
            public void onTextChanged(CharSequence v,int start,int before,int count) {}
            public void afterTextChanged(Editable v) {
                temp.text=text.getText().toString().trim();temp.body=body.getText().toString().trim();
                temp.specs=specs.getText().toString().trim();update.run();
            }
        };
        body.addTextChangedListener(observer);specs.addTextChangedListener(observer);text.addTextChangedListener(observer);
        TextView apply=fill(s.body,button("应用",true,()->{}),49);
        apply.setOnClickListener(v->{
            if(mark==5&&temp.text.isEmpty()) { text.setError("请输入签名");return; }
            if(mark!=5 && Frames.lines(shot,temp).isEmpty()) { body.setError("请至少填写或打开一项");return; }
            s.close();Edit prior=e;e=temp;push(prior); reload();
        });
        s.show();
    }
    private void field(Sheet s,String label,int min,int max,int value,int def,IntConsumer set) {
        slider(s.body,label,min,max,value,def,new SliderAction() {
            public void start() {}
            public void finish() {}
            public void update(int v) {set.accept(v);}
            public String format(int v) { return v+"%"; }
        });
    }
    private void menu() {
        Sheet s=new Sheet("更多编辑操作");
        s.option("info","照片信息与评级",shot.dimensions()+"  ·  "+shot.spec(),()->a.hub.details(shot,this::bars));
        s.option("hist",histogram?"关闭直方图":"显示直方图",null,()->{histogram=!histogram;render(false);});
        s.option("bookmark","保存调色预设","可在滤镜 → 我的中调用",()->{
            Sheet q=new Sheet("保存调色预设");EditText name=q.input("预设名称","");
            q.main("保存",()->{
                String title=name.getText().toString().trim();
                if(title.isEmpty()) { a.toast("名称不能为空");return; }
                Edit look=new Edit();look.paste(e,true,false);
                String key="look-"+title;
                Runnable save=()->{
                    a.preferences.edit().putString(key,look.json().toString()).apply();
                    group=6;switchTab(FILM);controls();a.toast("已保存到「我的」");
                };
                if(a.preferences.contains(key)) confirm("已有同名预设","替换「"+title+"」的调色设置？","替换",save);
                else save.run();
            });q.show();
        });
        s.option("filters","导入 .cube 滤镜","支持 2 至 65 阶三维 LUT",()->a.picker(true,true));
        s.option("photos","复制配方","可从图库批量粘贴调色或水印",()->{a.copied=e.copy();a.toast("已复制配方");});
        if(a.copied!=null) s.option("tune","粘贴调色",null,()->change(v->v.paste(a.copied,true,false)));
        s.option("refresh","重置照片","保留原始文件，可撤销",()->confirm("重置所有调整？","只清空这张图片的编辑设置。","重置",()->{
            Edit before=e;e=new Edit();push(before);autoControl=false;reload();
        }));
        s.option("close","放弃本次修改",null,()->confirm("放弃本次修改？","回到本次打开时的状态。","放弃修改",()->{
            e=initial.copy();a.dismissEditor(true);
        }));
        s.show();
    }
}

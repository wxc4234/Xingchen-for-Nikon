package com.wxc.xingchen;

import android.content.*;
import android.graphics.*;
import android.graphics.drawable.*;
import android.net.*;
import android.text.*;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;
import org.json.*;
import static android.view.Gravity.*;

final class Hub extends Ui {
    final Set<String> selection=new LinkedHashSet<>();
    boolean selecting=false;
    private int filter,sort;
    private String query="",album="";
    private final String[] tags={"全部","RAW","已调色","收藏","星标","未调色","样片"};
    private List<Shot> shown=new ArrayList<>();
    private AlbumGrid grid;
    private LinearLayout galleryBar,footer;
    private View empty;
    private int gridPosition;
    private final Outbox out;
    Hub(MainActivity a) { super(a); out=new Outbox(a); }

    private static final class Ring extends View {
        final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
        Ring(Context c) { super(c); }
        @Override protected void onDraw(Canvas c) {
            float x=getWidth()/2f, y=getHeight()*.46f;
            float r=Math.min(x*.83f,getHeight()*.50f);
            p.setShader(new RadialGradient(x+dp(18),y-dp(15),r,new int[]{0xff6a5740,0xff34322f,0x00313431},
                new float[]{0,.52f,1},Shader.TileMode.CLAMP));
            c.drawCircle(x,y-dp(15),r,p);p.setShader(null);
            p.setStrokeCap(Paint.Cap.ROUND);p.setStrokeWidth(dp(1));
            for(int k=-11;k<=11;k++) {
                for(int s:new int[]{-1,1}) {
                    double u=Math.toRadians(k*3.1);
                    p.setColor(k==0?0xc4ffce28:0x52b4b6ba);
                    float len=dp(k==0?11:k%5==0?6:2);
                    float q=(float)Math.cos(u)*s,t=(float)Math.sin(u);
                    c.drawLine(x+r*q,y+r*t,x+(r-len)*q,y+(r-len)*t,p);
                }
            }
        }
    }

    View home() {
        LinearLayout body=col();pad(body,18,0,18,12);
        LinearLayout header=fill(body,row(),68);
        put(header,glyph("brand",GOLD,29),31,34);gap(header,7);
        TextView title=put(header,label("星辰",23,FG,true),W,40);title.getPaint().setFakeBoldText(true);
        gap(header,9);
        TextView en=flex(header,label("XINGCHEN",9.5f,MUTED,true),38);
        en.setLetterSpacing(.20f);pad(en,0,8,0,0);
        put(header,icon("download","传输队列",FG,true,a.devices::queue),39,39);
        gap(header,10);
        put(header,icon("gear","设置与帮助",FG,true,this::settings),39,39);

        int height=Math.max(244,Math.min(322,Math.round(a.getResources().getConfiguration().screenWidthDp*.749f)));
        FrameLayout hero=fill(body,new FrameLayout(a),height);
        GradientDrawable base=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{0xff1c1e22,0xff272728,0xff1b1c20});
        base.setCornerRadius(dp(24));base.setStroke(1,0xff3c3c3f);
        hero.setBackground(base); hero.setClipToOutline(true);
        layer(hero,new Ring(a),M,M,CENTER);
        ImageView camera=layer(hero,new ImageView(a),M,M,CENTER);
        camera.setScaleType(ImageView.ScaleType.FIT_CENTER);
        pad(camera,28,46,28,78);a.asset(camera,"Camera.png",2);
        CameraLink link=a.camera;
        LinearLayout status=layer(hero,row(),M,56,TOP);
        pad(status,16,6,11,0);
        TextView indicator=put(status,centered(link.status(),12,link.online?GREEN:FG,true),W,30);
        pad(indicator,12,0);indicator.setBackground(round(0x850b0b0c,24));
        stretch(status);
        put(status,icon("bt","蓝牙连接",link.ble.connected?GOLD:MUTED,false,a.devices::bluetooth),43,42);
        put(status,icon("wifi","无线网络",link.online?GOLD:MUTED,false,a.devices::connectionOptions),43,42);
        LinearLayout lower=layer(hero,row(),M,82,BOTTOM);
        pad(lower,18,0,17,9);
        LinearLayout names=flex(lower,col(),W);
        TextView model=fill(names,label(link.model(),22,FG,true),32);
        model.getPaint().setFakeBoldText(true);
        fill(names,label(link.summary(),12,MUTED,false),20);
        gap(lower,6);
        put(lower,action(link.online?"photos":"link",link.online?"相机选片":link.connecting?"查看连接":link.hasQuickConnect()?"一键连接":"连接相机",true,()->{
            if(link.online) a.show(1); else a.devices.connect();
        }),121,44);
        gap(body,13);
        LinearLayout shortcuts=fill(body,row(),90);
        String[] captions={"相机选片","遥控拍摄","边拍边传"},icons={"photos","focus","bolt"};
        for(int j=0;j<3;j++) {
            if(j>0) gap(shortcuts,10);
            int k=j;
            LinearLayout item=flex(shortcuts,col(),M);
            item.setGravity(CENTER); item.setBackground(round(TILE,18));
            put(item,glyph(icons[j],GOLD,24),35,29);
            gap(item,6);
            fill(item,centered(captions[j],13.5f,FG,true),22);
            item.setContentDescription(captions[j]);
            touch(item,()->{ if(k==2) a.devices.autoTransfer(); else if(!link.online) a.devices.connectTo(k+1); else a.show(k+1); });
        }
        gap(body,16);
        fill(body,section("调色样片","＋ 导入照片",this::importMenu),46);
        LinearLayout samples=fill(body,row(),Math.min(142,Math.max(102,height*41/100)));
        for(int i=0;i<Shot.SAMPLES.length;i++) {
            if(i>0) gap(samples,8);
            int index=i;
            FrameLayout thumb=flex(samples,new FrameLayout(a),M);
            clip(thumb,15);
            ImageView pic=layer(thumb,new ImageView(a),M,M,CENTER);
            pic.setScaleType(ImageView.ScaleType.CENTER_CROP);a.asset(pic,Shot.SAMPLES[i],4);
            TextView caption=layer(thumb,label(Shot.LABELS[i],13.5f,Color.WHITE,true),M,48,BOTTOM);
            caption.setGravity(START|BOTTOM);
            pad(caption,10,0,4,11);
            caption.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,new int[]{0,0xb8000000}));
            thumb.setContentDescription("编辑样片"+Shot.LABELS[i]);
            touch(thumb,()->a.sample(index));
        }
        gap(body,9);fill(body,hint("轻点样片试调色，或导入手机与读卡器中的原片"),32);
        List<Shot> recent=a.library.all();
        recent.removeIf(p->p.sample);
        if(!recent.isEmpty()) {
            gap(body,4);
            fill(body,section("最近导入","查看图库  ›",()->{ resetGallery();a.show(3); }),45);
            LinearLayout row=fill(body,row(),85);
            for(int i=0;i<4;i++) {
                if(i>0) gap(row,8);
                if(i>=recent.size()) { flex(row,new Space(a),M); continue; }
                Shot shot=recent.get(i);
                ImageView pic=flex(row,new ImageView(a),M);
                clip(pic,13);pic.setScaleType(ImageView.ScaleType.CENTER_CROP);
                a.thumbnail(pic,shot);touch(pic,()->a.open(shot));
            }
        }
        return scroll(body);
    }

    void settings() {
        Sheet s=new Sheet("星辰  ·  设置与帮助");
        s.head("照片处理");
        s.toggle("导入 RAW 后优先显示机内色彩",pref("embedded"),v->set("embedded",v));
        s.toggle("JPEG 写入拍摄参数",a.preferences.getBoolean("exif",true),v->set("exif",v));
        s.info("照片和配方保存在本机。导出 JPEG 时仅写入拍摄参数与时间，不复制 GPS 定位。分享原件可能含位置。");
        s.head("相机与传输");
        s.toggle("打开应用时自动连接",pref("connect-on-open"),v->set("connect-on-open",v));
        if(a.camera.canRememberReceiver()) s.toggle("下次连上这台相机自动接收新照片",a.camera.rememberReceiver(),a.camera::rememberReceiver);
        s.option("wifi","Z50II 连接指南","Wi-Fi 直连、蓝牙和相机菜单",a.devices::guide);
        s.option("bolt","边拍边传","按格式筛选新照片",a.devices::autoTransfer);
        s.option("filters","尼康云创","在浏览器里挑选相机配方",this::nikon);
        s.head("应用");
        long sum=0;
        for(Shot p:a.library.all()) sum+=p.file.length();
        s.info(String.format(Locale.CHINA,"星辰 Android 1.2.0  ·  图库共 %d 张  ·  原片 %.1f MB",a.library.all().size(),sum/1000000.0));
        s.option("info","开源许可与说明","LibRaw、LiteRT、MediaPipe、字体及样片",this::credits);
        s.show();
    }
    private boolean pref(String key) { return a.preferences.getBoolean(key,false); }
    private void set(String key,boolean value) { a.preferences.edit().putBoolean(key,value).apply(); }
    void nikon() {
        try { a.startActivity(new Intent(Intent.ACTION_VIEW,Uri.parse("https://imagingcloud.nikon.com.cn/"))); }
        catch(ActivityNotFoundException e) { a.toast("请用浏览器打开尼康云创"); }
    }
    void credits() {
        Sheet s=new Sheet("开源许可");
        s.info("RAW 使用 LibRaw（CDDL 1.0）。字体使用 SIL Open Font License。内置样片用于演示，拍摄参数为示例。星辰是独立开发的工具。");
        try {
            for(String group:new String[]{"licenses","fonts"}) for(String f:a.getAssets().list(group)) {
                if(f.endsWith(".ttf")) continue;
                String path=group+"/"+f;
                s.option(null,f,null,()->{
                    try(InputStream in=a.getAssets().open(path); ByteArrayOutputStream buf=new ByteArrayOutputStream()) {
                        Library.copy(in,buf,512000);
                        info(f,buf.toString("UTF-8"));
                    } catch(IOException ex) { a.toast("无法读取说明"); }
                });
            }
        } catch(IOException ignored) {}
        s.show();
    }
    void importMenu() {
        Sheet s=new Sheet("导入照片");
        s.option("folder","文件或读卡器","推荐用于 NEF、DNG 及 RAW + JPEG 原件",()->a.picker(true,false));
        s.option("photos","系统图片和视频","从手机选择照片、MOV、MP4 或 M4V",()->a.picker(false,false));
        s.option("link","USB 直连相机","从 MTP/PTP 相机中选择照片和视频",()->new UsbScreen(a).show());
        s.option("camera","相机选片","连接相机并下载到星辰",()->{ if(a.camera.online)a.show(1);else a.devices.connectTo(1); });
        s.info("原片会复制到星辰图库，同一文件只保存一次。卸载前请把需要的原件另行保存。");
        s.show();
    }
    void export(List<Shot> list,boolean rawOnly) { out.choose(list,rawOnly); }

    void resetGallery() { selecting=false;selection.clear();query=album="";filter=sort=gridPosition=0; }
    void cancelSelection() { selecting=false;selection.clear();redrawGallery(); }
    View gallery() {
        LinearLayout page=col();
        galleryBar=fill(page,col(),W);
        FrameLayout center=put(page,new FrameLayout(a),M,0,1);
        grid=layer(center,new AlbumGrid(a),M,M,CENTER);
        grid.setNumColumns(a.getResources().getConfiguration().screenWidthDp>600?5:3);
        grid.setHorizontalSpacing(dp(4));grid.setVerticalSpacing(dp(4));
        pad(grid,10,4,10,12);
        grid.setClipToPadding(false);grid.setSelector(new ColorDrawable(0));
        LinearLayout blank=col();blank.setGravity(CENTER);
        put(blank,glyph("photos",GOLD,43),56,62);
        fill(blank,centered("这里还没有照片",18,FG,true),42);
        fill(blank,hint("可以从手机或读卡器导入，也可以先试一张样片"),36);
        gap(blank,14);
        put(blank,button("导入照片",true,this::importMenu),180,48);
        put(blank,link("试试人像样片",()->a.sample(1)),190,48);
        empty=layer(center,blank,M,M,CENTER);
        footer=fill(page,col(),W);
        grid.bind(selection,i->shown.get(i).id,()->selecting,()->{
            for(int n=0;n<grid.getChildCount();n++) {
                int pos=grid.getFirstVisiblePosition()+n;
                if(pos>=shown.size()) break;
                FrameLayout cell=(FrameLayout)grid.getChildAt(n);
                Shot item=shown.get(pos);
                boolean checked=selection.contains(item.id);
                if(!Boolean.valueOf(checked).equals(cell.getTag())) {
                    selectionMark(cell,checked);
                    cell.setContentDescription(item.name+(checked?" 已选择":""));
                }
            }
            galleryChrome();
        });
        grid.setOnItemClickListener((p,v,pos,id)->{
            Shot shot=shown.get(pos);
            if(selecting) toggle(shot,(FrameLayout)v,false);
            else inspect(pos);
        });
        grid.setOnItemLongClickListener((p,v,pos,id)->{
            inspect(pos);return true;
        });
        redrawGallery();
        return page;
    }
    private void inspect(int pos) {
        gridPosition=grid.getFirstVisiblePosition();
        new AlbumLightbox(a,shown,null,selection,pos,()->{
            if(!selection.isEmpty()) selecting=true;
            if(a.tab==3&&grid!=null) {
                ((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();
                galleryChrome();
            }
        },null);
    }

    private List<Shot> filteredPhotos() {
        List<Shot> photos=a.library.all();
        photos.removeIf(p-> (filter==1&&!p.raw)||(filter==2&&!p.edit.styled())||(filter==3&&!p.liked)||
            (filter==4&&p.stars==0)||(filter==5&&p.edit.styled())||(filter==6&&!p.sample)||
            (!album.isEmpty()&&!p.group.equals(album))||(!query.isEmpty() &&
               !(p.name+" "+p.camera()+" "+p.spec()+" "+p.lens+" "+p.date("yyyy-MM-dd")+" "+p.group)
                   .toLowerCase(Locale.ROOT).contains(query.toLowerCase(Locale.ROOT))));
        return photos;
    }

    void redrawGallery() {
        if(grid==null||a.tab!=3) return;
        grid.setVisibility(View.VISIBLE);
        shown=filteredPhotos();
        if(sort==1) shown.sort((x,y)->Long.compare(y.taken,x.taken));
        if(sort==2) shown.sort((x,y)->Integer.compare(y.stars,x.stars));
        if(sort==3) shown.sort((x,y)->x.name.compareToIgnoreCase(y.name));
        if(sort==4) Collections.reverse(shown);
        empty.setVisibility(shown.isEmpty()?View.VISIBLE:View.GONE);
        grid.setAdapter(new BaseAdapter() {
            @Override public int getCount() { return shown.size(); }
            @Override public Shot getItem(int index) { return shown.get(index); }
            @Override public long getItemId(int i) { return i; }
            @Override public View getView(int index,View reused,ViewGroup parent) {
                Shot shot=shown.get(index);
                int width=Math.max(dp(64),grid.getColumnWidth());
                String flag=shot.archived?"仅原件":shot.raw?shot.ext():(shot.sample?"样片":"");
                FrameLayout box=tile(width,flag,selecting,selection.contains(shot.id));
                ImageView photo=(ImageView)box.getChildAt(0);
                a.thumbnail(photo,shot);
                String status=(shot.liked?"♥ ":"")+(shot.stars>0?shot.stars+"★ ":"")+(shot.edit.styled()?"已调色":"");
                if(!status.trim().isEmpty()) {
                    TextView overlay=layer(box,label(status,11,GOLD,true),M,35,BOTTOM);
                    pad(overlay,7,9,3,0);
                    overlay.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,new int[]{0,0xb4000000}));
                }
                box.setContentDescription(shot.name+(selection.contains(shot.id)?" 已选择":""));
                return box;
            }
        });
        grid.setSelection(gridPosition);
        galleryChrome();
    }
    static FrameLayout tile(Context ctx,int w) {
        FrameLayout holder=new FrameLayout(ctx);
        holder.setLayoutParams(new AbsListView.LayoutParams(M,w));
        return holder;
    }
    FrameLayout tile(int w,String flag,boolean choosing,boolean active) {
        FrameLayout holder=tile(a,w);
        clip(holder,9);
        ImageView pic=layer(holder,new ImageView(a),M,M,CENTER);
        pic.setScaleType(ImageView.ScaleType.CENTER_CROP);
        if(!flag.isEmpty()) {
            TextView badge=layer(holder,centered(flag,10.5f,FG,true),W,21,TOP|START);
            pad(badge,6,0);badge.setBackground(round(0x94000000,6));
            badge.setTranslationX(dp(5));badge.setTranslationY(dp(5));
        }
        if(choosing) selectionMark(holder,active);
        return holder;
    }
    void selectionMark(FrameLayout holder,boolean active) {
        View old=holder.findViewWithTag("selection-mark");
        if(old!=null) holder.removeView(old);
        Glyph tick=layer(holder,glyph("check",active?DARK:0,14),23,23,TOP|END);
        tick.setTag("selection-mark");
        tick.setTranslationX(-dp(6));tick.setTranslationY(dp(6));
        tick.setBackground(outlined(active?GOLD:0x46000000,15,active?GOLD:FG,1.5f));
        holder.setForeground(active?outlined(0x1affcc25,9,GOLD,2):null);
        holder.setTag(active);
        holder.setSelected(active);
    }
    private void toggle(Shot p,FrameLayout holder,boolean beginning) {
        if(!selection.remove(p.id)) selection.add(p.id);
        if(beginning) ((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();
        else {
            selectionMark(holder,selection.contains(p.id));
            holder.setContentDescription(p.name+(selection.contains(p.id)?" 已选择":""));
        }
        galleryChrome();
    }
    private void smartReview(List<Shot> list) {
        if(list.isEmpty()) { a.toast("请先导入照片"); return; }
        new BurstStudio(a,list,this::selectPhotos).show();
    }
    private void selectPhotos(Set<String> result) {
        selection.clear();
        selection.addAll(result);
        selecting=!selection.isEmpty();
        redrawGallery();
    }
    private void galleryChrome() {
        galleryBar.removeAllViews(); footer.removeAllViews();
        LinearLayout top=fill(galleryBar,header(selecting?"已选 "+selection.size()+" 张":"图库"),58);
        if(selecting) {
            boolean all=!shown.isEmpty() && selection.size()==shown.size();
            put(top,link(all?"取消全选":"全选",()->{
                selection.clear();
                if(!all) for(Shot p:shown) selection.add(p.id);
                ((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();
                galleryChrome();
            }),W,41);
            gap(top,6);put(top,link("取消",this::cancelSelection),W,41);
        } else {
            put(top,icon("card","空间与备份",FG,false,()->new StorageScreen(a).show()),41,41);
            put(top,icon("plus","导入照片",FG,false,this::importMenu),41,41);
            put(top,icon("tune","搜索和排序",FG,false,this::search),41,41);
            gap(top,4);put(top,link("选择",()->{selecting=true;galleryChrome();((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();}),W,42);
            LinearLayout bar=scrollRow(galleryBar,49,14);
            if(!shown.isEmpty()) {
                TextView review=put(bar,chip("智能选片",false,()->smartReview(shown)),W,34);
                review.setTextColor(GOLD);
                pad(review,10,0);
                gap(bar,7);
            }
            int videos=a.library.movies.all().size();
            if(videos>0) {
                TextView movie=put(bar,chip("视频 "+videos,false,()->new MovieScreen(a).show()),W,34);
                pad(movie,10,0);
                gap(bar,7);
            }
            for(int i=0;i<tags.length;i++) {
                int index=i;
                TextView t=put(bar,chip(tags[i],i==filter,()->{filter=index;gridPosition=0;redrawGallery();}),W,34);
                pad(t,10,0);
                if(i==filter && filter!=0) reveal(t);
                gap(bar,7);
            }
            if(!query.isEmpty()||!album.isEmpty()) fill(galleryBar,link("清除筛选  "+query+"  "+album+"   ×",()->{query=album="";redrawGallery();}),37);
        }
        if(selecting) {
            LinearLayout bar=fill(footer,row(),63);
            String[] icons={"tune","mark","upload","auto","more"},labels={"调色","水印","导出","智能选片","更多"};
            for(int i=0;i<icons.length;i++) {
                int index=i;
                flex(bar,tool(icons[i],labels[i],!selection.isEmpty(),()->{
                    List<Shot> items=new ArrayList<>();
                    for(Shot p:shown) if(selection.contains(p.id)) items.add(p);
                    if(items.isEmpty()) { a.toast("请先选中照片");return; }
                    if(index==0) batchGrade(items);
                    else if(index==1) batchMark(items);
                    else if(index==2) export(items,false);
                    else if(index==3) smartReview(items);
                    else more(items);
                }),M);
            }
        } else if(a.library.hasUndo()) {
            fill(footer,link("撤销上次批量调整",()->confirm("撤销批量调整","恢复上一次批量修改前的照片。之后单独编辑过的照片会保留现有设置。","撤销",()->{
                try { a.library.undo();redrawGallery(); } catch(IOException e) { a.toast(e.getMessage()); }
            })),46);
        } else if(!shown.isEmpty()) fill(footer,hint(shown.size()+" 张照片   ·   轻点看大图，点「选择」滑动多选"),32);
    }

    private void search() {
        Sheet s=new Sheet("搜索和排序");
        EditText term=s.input("文件名、机型、镜头或拍摄日期",query);
        s.head("排序方式");
        String[] options={"最近导入","拍摄时间","星级","名称","最早导入"};
        int[] chosen={sort};
        choose(s.body,options,sort,v->chosen[0]=v);
        Set<String> groups=new TreeSet<>();
        for(Shot shot:a.library.all()) if(!shot.group.isEmpty()) groups.add(shot.group);
        String[] group={album};
        if(!groups.isEmpty()) {
            s.head("相簿");
            List<String> names=new ArrayList<>(groups);names.add(0,"全部相簿");
            choose(s.body,names.toArray(new String[0]),Math.max(0,names.indexOf(album)),i->group[0]=i==0?"":names.get(i));
        }
        s.main("查看照片",()->{
            query=term.getText().toString().trim();sort=chosen[0];album=group[0];gridPosition=0;redrawGallery();
        });
        if(!shown.isEmpty()) {
            gap(s.body,12);
            s.option("photos","好友选片","按当前列表匹配文件名清单",
                ()->new FriendPicks(a,this::filteredPhotos,this::selectPhotos).input(""));
        }
        s.show();
    }

    void choose(LinearLayout parent,String[] values,int current,java.util.function.IntConsumer next) {
        LinearLayout row=scrollRow(parent,47,0);
        for(int i=0;i<values.length;i++) {
            int index=i;
            TextView v=put(row,chip(values[i],i==current,()->{
                for(int j=0;j<row.getChildCount();j+=2) {
                    TextView op=(TextView)row.getChildAt(j);
                    boolean on=j==index*2;
                    op.setTextColor(on?DARK:FG);op.setBackground(round(on?GOLD:RAISED,22));op.setSelected(on);
                }
                next.accept(index);
            }),W,35);
            gap(row,8); if(i==current) reveal(v);
        }
    }

    void details(Shot p,Runnable refresh) {
        Sheet s=new Sheet("照片信息");
        s.head(p.name);
        s.info((p.camera().isEmpty()?"未记录机型":p.camera())+(p.sample?"  ·  示例参数":"")+
            (p.lens.isEmpty()?"":"\n"+p.lens)+(p.spec().isEmpty()?"":"\n"+p.spec())+
            "\n"+p.dimensions()+"   ·   "+p.ext()+String.format(Locale.CHINA,"   ·   %.1f MB",p.file.length()/1048576.0)+
            (p.taken<=0?"":"\n"+p.date("yyyy 年 M 月 d 日  HH:mm"))+
            (p.raw?"\n"+(p.decoder.contains("nikon_he")?"尼康高效率压缩":"RAW 原件")+(p.previewW>0?"   ·   机内预览 "+p.previewW+" × "+p.previewH:""):""));
        s.head("星级");
        int[] rating={p.stars};
        choose(s.body,new String[]{"无","1 ★","2 ★","3 ★","4 ★","5 ★"},p.stars,n->rating[0]=n);
        s.head("相簿");
        EditText name=s.input("例如，冬日街拍",p.group);
        s.main("完成",()->{
            p.stars=rating[0];p.group=name.getText().toString().trim();
            try { a.library.save(p);refresh.run(); } catch(IOException e) { a.toast(e.getMessage()); }
        });
        s.show();
    }
    private void more(List<Shot> list) {
        Sheet s=new Sheet("管理 "+list.size()+" 张照片");
        boolean all=true;
        for(Shot p:list) if(!p.liked) all=false;
        boolean enable=!all;
        s.option("heart",enable?"全部收藏":"取消收藏",null,()->changeInfo(list,p->p.liked=enable));
        s.option("folder","归入相簿",null,()->{
            Sheet q=new Sheet("归入相簿");EditText label=q.input("输入相簿名称，留空可移出","");
            q.main("应用",()->{ String v=label.getText().toString().trim();changeInfo(list,p->p.group=v); });q.show();
        });
        s.option("star","批量评级",null,()->{
            Sheet q=new Sheet("批量评级");int[] v={0};
            choose(q.body,new String[]{"无","1 ★","2 ★","3 ★","4 ★","5 ★"},0,k->v[0]=k);
            q.main("应用",()->changeInfo(list,p->p.stars=v[0]));q.show();
        });
        s.option("trash","从星辰移除","仅删除星辰保存的原件副本与编辑记录",()->confirm("移除 "+list.size()+" 张照片？",
            "手机相册或相机中的文件会保留。如果只有星辰里有这些原件，请先导出原件。","确认移除",()->{
                try { for(Shot p:list) a.library.remove(p); }
                catch(IOException e) { a.toast(e.getMessage()); }
                cancelSelection();
            }));
        s.show();
    }
    private void changeInfo(List<Shot> list,java.util.function.Consumer<Shot> update) {
        try { for(Shot p:list) { update.accept(p);a.library.save(p); } }
        catch(IOException e) { a.toast(e.getMessage()); }
        cancelSelection();
    }
    private void batchGrade(List<Shot> list) {
        Sheet s=new Sheet("批量调色");
        if (!a.smartShelf.all().isEmpty() || list.stream().anyMatch(p -> p.edit.smart != null)) {
            s.option("filters", "个人滤镜 · 批量预览", "仅替换智能效果，保留原有调节", () -> new SmartBatch(a).start(list));
        }
        if(a.copied!=null) s.option("bookmark","粘贴调色配方","保留每张照片的裁切和水印",()->batch(list,e->e.paste(a.copied,true,false)));
        s.option("auto","逐张优化","按每张照片的光线分别分析",()->batch(list,e->{e.auto=true;if(e.autoMix==0)e.autoMix=85;}));
        s.option("undo","取消自动优化","保留手动调整",()->batch(list,e->e.auto=false));
        s.head("统一滤镜");
        Set<String> names=new LinkedHashSet<>();names.add("无滤镜");
        for(String[] set:Films.SETS) names.addAll(Arrays.asList(set));
        names.addAll(a.engine.films.custom());
        String[] values=names.toArray(new String[0]);int[] choice={0};
        choose(s.body,values,0,v->choice[0]=v);
        s.main("应用滤镜",()->batch(list,e->{ e.film=choice[0]==0?"":values[choice[0]];e.mix=a.engine.films.amount(e.film); }));
        s.show();
    }


    private void batchMark(List<Shot> list) {
        Sheet s=new Sheet("批量水印");
        Edit temp=new Edit();temp.mark=1;
        s.info("逐张读取各自的机型和拍摄参数。没有可用信息的照片会跳过。");
        choose(s.body,new String[]{"尼康光影","白底","黑底","简洁参数","移除水印"},0,v->temp.mark=v==4?0:v+1);
        s.head("字体");choose(s.body,Frames.FONTS,0,v->temp.font=v);
        s.head("字色");choose(s.body,Frames.COLORS,0,v->temp.ink=v);
        s.head("画幅");choose(s.body,Edit.FORMATS,0,v->temp.format=v);
        if(a.copied!=null && (a.copied.mark>0||a.copied.border>0))
            s.option("bookmark","粘贴复制的边框和水印","保留每张照片各自的参数",()->batch(list,e->e.paste(a.copied,false,true)));
        s.main("应用到所选照片",()->{
            List<Shot> valid=new ArrayList<>(list);
            if(temp.mark>0) valid.removeIf(p->Frames.lines(p,p.edit).isEmpty());
            if(valid.isEmpty()) { a.toast("没有可用参数，请先单张补填");return; }
            batch(valid,e->{e.mark=temp.mark;e.font=temp.font;e.ink=temp.ink;e.format=temp.format;});
        });s.show();
    }
    private void batch(List<Shot> list,Library.Change change) {
        List<Shot> valid=new ArrayList<>(list);valid.removeIf(p->p.archived);
        if(valid.isEmpty()) { a.toast("所选原件暂时无法编辑");return; }
        a.task("正在批量调整",()->{a.library.apply(valid,change);return valid.size();},count->{
            cancelSelection();a.toast("已应用到 "+count+" 张，原件不变");
        });
    }
}

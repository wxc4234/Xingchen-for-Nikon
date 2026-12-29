package com.wxc.xingchen;

import android.content.*;
import android.graphics.*;
import android.graphics.drawable.ColorDrawable;
import android.provider.Settings;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;
import static android.view.Gravity.*;

final class Devices extends Ui {
    private final CameraLink camera;
    private int next=0,showFormat=0,timer;
    private boolean gridOn;
    private final Set<String> picked=new LinkedHashSet<>();
    private List<Ptp.Photo> visible=new ArrayList<>();
    private GridView grid;
    private LinearLayout albumTop,albumActions;
    private Sheet bleSheet;
    private TextView bleNote;
    private LinearLayout bleList;
    private ImageView scene;
    private View guideLines;
    private TextView liveMessage,liveControl;
    private int countdown;
    private boolean armed;
    private TextView shutterNote;
    private final Runnable tick=this::tick;

    Devices(MainActivity activity) { super(activity);camera=a.camera; }
    void reset() {
        grid=null;scene=null;guideLines=null;showFormat=0;picked.clear();cancelTimer();
    }
    void connect() { connectTo(a.tab==3?0:a.tab); }
    void connectTo(int target) {
        next=target;
        if(camera.online||camera.connecting) {
            Sheet s=new Sheet(camera.connecting?"正在连接相机":camera.model());
            s.info(camera.recovering()?camera.error:camera.connecting?"请留意相机屏幕。如有配对提示，请在机身上确认。":camera.status()+"\n"+camera.summary());
            if(camera.online) {
                s.option("photos","相机选片",null,()->a.show(1));
                s.option("focus","遥控拍摄",null,()->a.show(2));
                s.option("bolt","边拍边传",null,this::autoTransfer);
            }
            s.option("close",camera.connecting?"取消连接":"断开连接","保留已下载的照片",camera::disconnect);
            s.show();return;
        }
        Sheet sheet=new Sheet("连接 Nikon Z50II");
        sheet.info("先打开相机的 Wi-Fi 热点，再让手机加入该网络。若系统提示没有互联网，选择保持连接。");
        sheet.option("wifi","选择相机 Wi-Fi","打开系统无线网络设置，连接后回到星辰",this::settingsWifi);
        sheet.head("相机 IP 地址");
        EditText ip=sheet.input("例如 192.168.1.1",a.preferences.getString("camera-ip","192.168.1.1"));
        ip.setInputType(android.text.InputType.TYPE_CLASS_PHONE);
        TextView go=fill(sheet.body,button("连接相机",true,()->{}),48);
        go.setOnClickListener(v->{
            String address=ip.getText().toString().trim();
            try { CameraLink.privateIp(address); }
            catch(IOException ex) {ip.setError(ex.getMessage());return;}
            sheet.close();camera.connect(address,target);
        });
        gap(sheet.body,14);
        sheet.option("bt","查找蓝牙相机","蓝牙发现和基础连接，传原片请使用 Wi-Fi",this::bluetooth);
        sheet.option("info","连接指南","机身菜单与常见连接问题",this::guide);
        sheet.option("camera","体验演示相机","使用内置样片，不访问真实机身",()->camera.demo(target));
        sheet.show();
    }
    private void settingsWifi() {
        try {a.startActivity(new Intent(Settings.Panel.ACTION_WIFI));}
        catch(ActivityNotFoundException ex) { settings(Settings.ACTION_WIFI_SETTINGS); }
    }
    private void settings(String action) {
        try {a.startActivity(new Intent(action));}
        catch(ActivityNotFoundException ex) {a.toast("请手动打开系统设置");}
    }
    void guide() {
        Sheet s=new Sheet("连接指南");
        s.head("1  在机身上开启 Wi-Fi");
        s.info("进入相机网络菜单，选择连接至智能设备，开启 Wi-Fi 连接。菜单名称随固件变化，以机身显示的网络名称、密码和 IP 为准。");
        s.head("2  让手机加入同一网络");
        s.info("手机加入相机热点，保持连接。退出 SnapBridge 等占用相机的应用。填入相机 IP 后连接，按机身提示确认。");
        s.head("3  查看可用功能");
        s.info("星辰通过 PTP/IP 读取相机开放的指令。机身若要求专有配对流程，或当前模式只开放部分功能，可使用读卡器直接导入 NEF。");
        s.head("蓝牙的作用");
        s.info("用于发现设备和建立 BLE 连接。只读取机身公开的机型和电量，不会代替官方配对。拍摄时让星辰停留在前台，避免传输或取景暂停。");
        s.main("去连接",this::connect);s.show();
    }
    void connectionFailure(String reason) {
        Sheet s=new Sheet("相机未连接");
        s.info(reason);
        s.main("重新连接",()->connectTo(next));
        gap(s.body,14);
        s.option("wifi","检查无线网络",null,this::settingsWifi);
        s.option("info","查看连接指南",null,this::guide);
        s.option("folder","改用文件或读卡器",null,()->a.picker(true,false));s.show();
    }
    void bluetooth() {
        BluetoothLink ble=camera.ble;
        Sheet s=new Sheet("蓝牙连接"); bleSheet=s;
        bleNote=s.info(ble.message);
        if(ble.adapter==null) {
            s.info("当前设备没有蓝牙适配器，仍可通过 Wi-Fi 或文件导入。");s.show();return;
        }
        bleList=fill(s.body,col(),W);
        s.option("bt","系统蓝牙设置",null,()->settings(Settings.ACTION_BLUETOOTH_SETTINGS));
        s.info(android.os.Build.VERSION.SDK_INT<31?"此系统需要位置权限并开启定位服务才能扫描低功耗蓝牙。照片不会添加定位。":
            "搜索仅在你点击后进行。若附近设备权限被禁止，可在系统的应用权限里开启。");
        ble.changed=this::bleState;
        s.show();
        s.dialog.setOnDismissListener(d->{
            ble.stopScan();ble.changed=null;bleSheet=null;
            if(a.currentSheet==s) a.currentSheet=null;
            if(a.tab==0) a.refreshCamera();
        });
        bleState();
    }
    private void bleState() {
        if(bleSheet==null) return;
        BluetoothLink ble=camera.ble;
        bleList.removeAllViews();bleNote.setText(ble.message);
        if(ble.connected||ble.connecting) {
            fill(bleList,label(ble.name+(ble.battery>=0?"  ·  "+ble.battery+"%":""),16,FG,true),43);
            fill(bleList,button(ble.connected?"断开蓝牙":"取消连接",false,()->{ble.disconnect();bleState();}),48);
            if(ble.connected) {gap(bleList,8);fill(bleList,button("连接 Wi-Fi 传图",true,this::connect),48);}
        } else {
            if(ble.hasLast()&&!ble.scanning) {
                fill(bleList,button("直连上次的相机",false,ble::last),47);
                gap(bleList,8);
            }
            fill(bleList,button(ble.scanning?"停止搜索":"搜索附近相机",true,()->{
                if(ble.scanning) {ble.stopScan();ble.message="已停止搜索";bleState();}
                else ble.search();
            }),48);
            for(BluetoothLink.Nearby item:new ArrayList<>(ble.nearby.values())) {
                gap(bleList,8);
                fill(bleList,button(item.name+"    "+item.rssi+" dBm",false,()->ble.connect(item)),47);
            }
        }
        gap(bleList,12);
    }
    void permissionResult() {
        if(bleSheet==null) return;
        if(camera.ble.authorized()) camera.ble.search();
        else {
            camera.ble.message="没有授予扫描权限，仍可用 Wi-Fi 连接。";bleState();
        }
    }

    void autoTransfer() {
        Sheet s=new Sheet("边拍边传");
        s.info("只接收开启后拍摄的照片。请让应用停留在前台。机身同时记录 RAW 和 JPEG 时，可以只下载 NEF。");
        int[] choice={camera.format};
        a.hub.choose(s.body,CameraLink.FORMATS,choice[0],v->choice[0]=v);
        if(!camera.online) {
            s.info("请连接后再开启。演示相机只会生成演示 JPEG。");
            s.main("先连接相机",()->{
                camera.format=choice[0];connectTo(0);
            });
        } else {
            if(camera.demo) s.info("演示相机只生成 JPEG。选择「仅 RAW」时没有新照片符合条件。");
            s.main(camera.automatic?"更新接收格式":"开启边拍边传",()->camera.automatic(true,choice[0]));
            if(camera.automatic) fill(s.body,link("关闭边拍边传",()->{ s.close();camera.automatic(false,choice[0]); }),47);
        }
        s.show();
    }

    private View offline(String title,int tab) {
        LinearLayout page=col(),top=fill(page,header(title),58);
        put(top,icon("download","传输队列",FG,true,this::queue),39,39);
        LinearLayout content=put(page,col(),M,0,1);
        content.setGravity(CENTER);pad(content,25,12);
        put(content,glyph(tab==1?"card":"focus",GOLD,48),68,77);
        fill(content,centered(camera.recovering()?camera.error:camera.connecting?"正在连接…":"尚未连接相机",21,FG,true),44);
        fill(content,hint(tab==1?"连上 Wi-Fi 后，在这里浏览和下载原片。":"连上相机后调节参数、实时取景并远程拍摄。"),W);
        gap(content,25);
        put(content,button(camera.connecting?"取消连接":"连接相机",true,()->{
            if(camera.connecting) camera.disconnect(); else connectTo(tab);
        }),196,49);
        if(!camera.connecting) put(content,link("体验演示相机",()->camera.demo(tab)),W,50);
        return page;
    }

    View album() {
        if(!camera.online) return offline("相机相册",1);
        LinearLayout page=col();
        albumTop=fill(page,col(),W);
        int position=grid==null?0:grid.getFirstVisiblePosition();
        LinearLayout filter=scrollRow(page,50,14);
        for(int i=0;i<3;i++) {
            int k=i;
            put(filter,chip(CameraLink.FORMATS[i],i==showFormat,()->{showFormat=k;picked.clear();grid=null;a.show(1);}),W,34);
            gap(filter,8);
        }
        FrameLayout middle=put(page,new FrameLayout(a),M,0,1);
        grid=layer(middle,new GridView(a),M,M,CENTER);
        grid.setNumColumns(3); grid.setHorizontalSpacing(dp(4));grid.setVerticalSpacing(dp(4));
        pad(grid,10,6);grid.setSelector(new ColorDrawable(0));
        visible=new ArrayList<>();
        for(Ptp.Photo p:camera.photos) if(p.matches(showFormat)) visible.add(p);
        if(visible.isEmpty()) {
            TextView empty=layer(middle,hint(camera.loading?"正在读取相机相册…":camera.demo&&showFormat==1?"演示机仅有 JPEG，试试从读卡器导入 NEF":"暂无符合条件的照片"),M,W,CENTER);
            pad(empty,18,10);
        }
        grid.setAdapter(new BaseAdapter(){
            public int getCount(){return visible.size();}
            public Ptp.Photo getItem(int i){return visible.get(i);}
            public long getItemId(int i){return i;}
            public View getView(int i,View recycled,ViewGroup p) {
                Ptp.Photo photo=getItem(i);
                FrameLayout box=a.hub.tile(Math.max(dp(80),grid.getColumnWidth()),photo.ext,true,picked.contains(photo.key));
                box.setContentDescription(photo.name);
                ImageView image=(ImageView)box.getChildAt(0);
                if(photo.sample>=0&&photo.id>4) a.art(image,photo.key,()->Engine.bitmap(camera.captured(photo),null,410));
                else if(photo.sample>=0) a.asset(image,Shot.SAMPLES[photo.sample],4);
                else if(photo.thumb!=null) a.art(image,photo.key,()->Engine.bitmap(null,photo.thumb,410));
                else layer(box,glyph("image",MUTED,30),41,41,CENTER);
                TextView caption=layer(box,centered(a.library.remote(photo.key)==null?photo.name:"✓ 已导入",10.5f,FG,true),M,25,BOTTOM);
                caption.setBackgroundColor(0x95000000);
                return box;
            }
        });
        grid.setOnItemClickListener((p,v,i,id)->{
            String key=visible.get(i).key;if(!picked.remove(key)) picked.add(key);
            a.hub.selectionMark((FrameLayout)v,picked.contains(key));albumBars();
        });
        grid.setOnItemLongClickListener((p,v,i,id)->{ fileInfo(visible.get(i));return true; });
        grid.setSelection(position);
        albumActions=fill(page,col(),W);
        albumBars();return page;
    }
    private void fileInfo(Ptp.Photo photo) {
        Sheet s=new Sheet(photo.name);
        ImageView v=fill(s.body,new ImageView(a),220);
        if(photo.sample>=0&&photo.id>4) a.art(v,photo.key,()->Engine.bitmap(camera.captured(photo),null,840));
        else if(photo.sample>=0) a.asset(v,Shot.SAMPLES[photo.sample],2);
        else if(photo.thumb!=null) a.art(v,photo.key,()->Engine.bitmap(null,photo.thumb,410));
        s.info(String.format(Locale.CHINA,"%s  ·  %.1f MB   %s",photo.ext,photo.length/1000000.0,photo.date));
        Shot local=a.library.remote(photo.key);
        if(local!=null) s.main("打开图库照片",()->a.open(local));
        else s.main("下载原件",()->{camera.add(Collections.singletonList(photo));queue();});
        s.show();
    }
    boolean selecting() {return !picked.isEmpty();}
    void clearSelection() {picked.clear();if(grid!=null && a.tab==1)a.show(1);}
    private void albumBars() {
        albumTop.removeAllViews();albumActions.removeAllViews();
        LinearLayout top=fill(albumTop,header(camera.demo?"演示相册":"相机相册"),56);
        put(top,icon("refresh","刷新相机相册",FG,false,()->{ picked.clear();camera.refresh();a.show(1); }),42,44);
        put(top,icon("download","传输队列",FG,true,this::queue),38,38);
        if(camera.more()||camera.loading) {
            fill(albumActions,link(camera.loading?"正在读取…":"加载下一组",camera::morePhotos),37);
        }
        LinearLayout bar=fill(albumActions,row(),67);pad(bar,14,5,14,9);
        boolean all=!visible.isEmpty()&&picked.size()==visible.size();
        put(bar,link(all?"取消全选":"全选",()->{
            picked.clear();if(!all) for(Ptp.Photo p:visible) picked.add(p.key);
            ((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();albumBars();
        }),79,44);
        gap(bar,7);
        flex(bar,button(picked.isEmpty()?"点选照片后下载":"下载 "+picked.size()+" 张原件",!picked.isEmpty(),()->{
            if(picked.isEmpty()) {a.toast("点选照片，长按可查看详情");return;}
            List<Ptp.Photo> list=new ArrayList<>();
            for(Ptp.Photo p:visible) if(picked.contains(p.key)) list.add(p);
            picked.clear();camera.add(list);a.show(1);queue();
        }),47);
    }

    void queue() {
        Sheet s=new Sheet("传输队列");
        s.info("批量传图请保持前台。断线会尝试重连原相机，支持分段读取时可续传。");
        LinearLayout rows=fill(s.body,col(),W);
        Map<CameraLink.Job,Runnable> meters=new IdentityHashMap<>();
        s.main("前往图库",()->{a.hub.resetGallery();a.show(3);});
        Runnable refresh=()->{
            rows.removeAllViews();
            meters.clear();
            if(camera.jobs.isEmpty()) {fill(rows,hint("还没有传输任务"),68);return;}
            int waiting=camera.waiting();
            String brief="已完成 "+(camera.jobs.size()-waiting)+" / "+camera.jobs.size();
            LinearLayout header=fill(rows,row(),35);
            flex(header,label(brief,14,FG,true),35);
            if(camera.recovering()) put(header,label(camera.error,14,GOLD,true),W,35);
            LinearLayout manage=fill(rows,row(),52);
            if(camera.waiting()>0) {
                boolean retry=camera.paused||!camera.working;
                flex(manage,button(camera.recovering()?"取消重连":!camera.online?"连接原相机":retry?"继续 / 重试":"暂停传输",false,()->{
                    if(camera.recovering()){camera.disconnect();return;}
                    if(!camera.online) {s.close();connect();return;}
                    if(retry) camera.resumeJobs(); else camera.pause();
                }),41);
            }
            gap(manage,8);put(manage,link("清除已完成",camera::clearFinished),W,42);
            List<CameraLink.Job> ordered=new ArrayList<>(camera.jobs);
            ordered.sort(Comparator.comparingInt(j->j.active?0:j.finished?2:1));
            for(CameraLink.Job job:ordered) {
                LinearLayout card=fill(rows,card(),W);
                LinearLayout top=fill(card,row(),30);
                flex(top,label(job.photo.name,14,FG,true),30);
                if(!job.active&&!job.finished) put(top,icon("close","移除任务",MUTED,false,()->camera.discard(job)),32,32);
                ProgressBar progress=job.finished?null:fill(card,new ProgressBar(a,null,android.R.attr.progressBarStyleHorizontal),12);
                TextView detail=fill(card,text("",12,job.failed?RED:job.finished?GREEN:MUTED,false),W);
                Runnable draw=()->{
                    int percent=(int)Math.min(100,100*job.bytes/Math.max(1,job.photo.length));
                    if(progress!=null) progress.setProgress(percent);
                    String state=job.status;
                    if(job.active&&!job.rate.isEmpty()) state=job.rate;
                    if(job.active&&camera.paused) state="正在暂停";
                    if(job.active&&percent>=100) state="正在存入图库";
                    detail.setText(state+String.format(Locale.CHINA,"  ·  %.1f MB  ·  %d%%",job.photo.length/1000000.0,percent));
                };
                meters.put(job,draw);draw.run();
                gap(rows,8);
            }
        };
        // 传输进度只更新对应一行。大量选片时保持列表滚动位置和按钮点击状态。
        camera.queueTick=j->{Runnable draw=meters.get(j);if(draw!=null)draw.run();};
        camera.queueChange=refresh;refresh.run();s.show();
        s.dialog.setOnDismissListener(d->{
            if(camera.queueChange==refresh){camera.queueChange=null;camera.queueTick=null;}
            if(a.currentSheet==s)a.currentSheet=null;
        });
    }

    View remote() {
        if(!camera.online) return offline("遥控拍摄",2);
        LinearLayout page=col();pad(page,0,0,0,14);
        LinearLayout top=fill(page,header(camera.demo?"演示遥控":"遥控拍摄"),55);
        put(top,icon("bolt","边拍边传",camera.automatic?GOLD:FG,false,this::autoTransfer),42,43);
        put(top,icon("download","传输队列",FG,false,this::queue),42,43);
        put(top,icon("refresh","刷新参数",FG,false,()->{ if(camera.demo) a.toast("演示参数已更新");else camera.refreshProps(); }),42,43);
        FrameLayout preview=fill(page,new FrameLayout(a),Math.min(350,Math.max(217,Math.round(a.getResources().getConfiguration().screenWidthDp*.70f))));
        preview.setBackgroundColor(Color.BLACK);
        scene=layer(preview,new ImageView(a),M,M,CENTER);
        scene.setScaleType(ImageView.ScaleType.FIT_CENTER);
        if(camera.live&&camera.liveImage()!=null) scene.setImageBitmap(camera.liveImage());
        guideLines=layer(preview,new View(a){
            @Override protected void onDraw(Canvas canvas) {
                Bitmap source=camera.liveImage();
                if(!gridOn||!camera.live||source==null||source.isRecycled()) return;
                float scale=Math.min(getWidth()/(float)source.getWidth(),getHeight()/(float)source.getHeight());
                float width=source.getWidth()*scale,height=source.getHeight()*scale;
                float left=(getWidth()-width)*.5f,top=(getHeight()-height)*.5f;
                Paint p=new Paint();p.setColor(0x80ffffff);p.setStrokeWidth(1.6f);
                for(int k=1;k<=2;k++) {
                    float x=left+width*k/3f,y=top+height*k/3f;
                    canvas.drawLine(x,top,x,top+height,p);canvas.drawLine(left,y,left+width,y,p);
                }
            }
        },M,M,CENTER);
        liveMessage=layer(preview,hint(""),M,W,CENTER);
        FrameLayout gridIcon=layer(preview,icon("grid","构图线",gridOn?GOLD:FG,true,()->{gridOn=!gridOn;a.show(2);}),36,36,END|TOP);
        gridIcon.setTranslationX(-dp(11));gridIcon.setTranslationY(dp(11));
        TextView badge=layer(preview,centered(camera.demo?"演示模式":camera.model(),12,camera.demo?GOLD:FG,true),W,29,TOP|START);
        badge.setBackground(round(0xb3202125,15));pad(badge,12,0);badge.setTranslationX(dp(12));badge.setTranslationY(dp(14));
        shutterNote=layer(preview,centered("",39,FG,true),M,80,CENTER);
        shutterNote.setShadowLayer(10,0,2,Color.BLACK);
        LinearLayout actions=fill(page,row(),60);pad(actions,14,1);
        liveControl=flex(actions,button("开启取景",false,()->{
            if(camera.live) camera.stopLive();
            else if(camera.canLive()) camera.beginLive();
            else a.toast("机身未开放取景功能");
        }),41);
        gap(actions,9);
        flex(actions,button("自动对焦",false,camera::focus),41);
        gap(actions,9);
        flex(actions,button(timer==0?"定时拍摄":timer+" 秒",false,this::timing),41);
        liveChanged();
        LinearLayout panel=fill(page,col(),W);pad(panel,13,2);
        if(camera.properties.isEmpty()) {
            fill(panel,hint("当前模式没有可读取的参数，请在机身切换模式后刷新。"),64);
        } else {
            LinearLayout line=null;
            for(int i=0;i<camera.properties.size();i++) {
                Ptp.Property p=camera.properties.get(i);
                if(i%3==0) {line=fill(panel,row(),64);gap(panel,7);} else gap(line,7);
                LinearLayout tile=flex(line,col(),M);tile.setGravity(CENTER);tile.setBackground(round(TILE,14));
                boolean can=p.writable&&camera.supports(0x1016);
                fill(tile,centered(p.name()+(can?"  ›":""),11.5f,MUTED,false),22);
                TextView value=fill(tile,centered(p.format(p.current),15,can?GOLD:FG,true),26);
                value.setAutoSizeTextTypeUniformWithConfiguration(10,16,1,android.util.TypedValue.COMPLEX_UNIT_SP);
                tile.setContentDescription(p.name()+" "+p.format(p.current));
                touch(tile,()->{if(can) values(p);else a.toast("该参数当前只读");});
            }
            for(int i=camera.properties.size()%3;i>0&&i<3;i++) {gap(line,7);flex(line,new Space(a),64);}
        }
        LinearLayout fire=fill(page,row(),93);fire.setGravity(CENTER);pad(fire,19,0);
        flex(fire,link("相机相册",()->a.show(1)),46);
        FrameLayout shutter=put(fire,new FrameLayout(a),76,76);
        shutter.setBackground(outlined(0,39,FG,2.4f));
        View inside=layer(shutter,new View(a),63,63,CENTER);
        inside.setBackground(round(camera.demo?GOLD:FG,34));shutter.setContentDescription("拍摄");
        touch(shutter,this::shutter);
        flex(fire,link("连接状态",this::connect),46);
        fill(page,hint(camera.demo?"演示 JPEG  ·  不会触发真实机身":"轻点白色快门只拍一张  ·  以机身确认为准"),29);
        return scroll(page);
    }

    private void values(Ptp.Property setting) {
        Sheet s=new Sheet("调整"+setting.name());
        s.info(camera.demo?"只调整演示画面。":"可选值由相机返回，设置后将再次读取确认。");
        LinearLayout line=null;
        for(int i=0;i<setting.values.size();i++) {
            long n=setting.values.get(i);
            if(i%3==0) {line=fill(s.body,row(),45);gap(s.body,6);} else gap(line,6);
            flex(line,button(setting.format(n),setting.current==n,()->{s.close();camera.apply(setting,n);}),41);
        }
        for(int i=setting.values.size()%3;i>0&&i<3;i++) {gap(line,6);flex(line,new Space(a),41);}
        s.show();
    }
    void frame(Bitmap image) {
        if(scene!=null && a.tab==2 && camera.live) {
            scene.setImageBitmap(image);liveMessage.setVisibility(View.GONE);
            if(guideLines!=null) guideLines.invalidate();
        }
    }
    void liveChanged() {
        if(guideLines!=null) guideLines.invalidate();
        if(liveControl==null||scene==null||a.tab!=2) return;
        liveControl.setText(camera.live?"结束取景":"开启取景");
        liveMessage.setText(camera.live?"正在获取画面…":camera.canLive()?"点击下方「开启取景」":"当前模式不支持实时取景");
        if(!camera.live) scene.setImageDrawable(null);
        liveMessage.setVisibility(camera.live&&camera.liveImage()!=null?View.GONE:View.VISIBLE);
    }
    private void timing() {
        Sheet s=new Sheet("定时拍摄");
        for(int value:new int[]{0,2,5,10}) s.option("timer",value==0?"立即拍摄":value+" 秒",null,()->{
            cancelTimer();timer=value;a.show(2);
        });
        s.info("按下快门后开始倒计时。再按一次取消，离开遥控页也会取消。");
        s.show();
    }
    private void shutter() {
        if(armed) {cancelTimer();a.toast("已取消定时");return;}
        if(!camera.supports(0x9207)&&!camera.supports(0x100e)) {a.toast("当前模式未开放遥控拍摄");return;}
        if(camera.shooting) return;
        countdown=timer;armed=true;tick();
    }
    private void tick() {
        if(!camera.online||a.tab!=2||a.editor!=null) {cancelTimer();return;}
        if(countdown==0) {armed=false;shutterNote.setText("");camera.shoot();return;}
        shutterNote.setText(String.valueOf(countdown));
        a.main.postDelayed(tick,1000);
        countdown--;
    }
    void cancelTimer() {
        a.main.removeCallbacks(tick);countdown=0;armed=false;
        if(shutterNote!=null) shutterNote.setText("");
    }
    void captured() { if(shutterNote!=null) shutterNote.setText(""); }
}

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
    private boolean gridOn, histogramOn, groupShot, reviewOn;
    private int[] histogram;
    private long sampledAt;
    private int remaining;
    private volatile int series;
    private PointF focus;
    private ImageView lastShot;
    private Ptp.Photo postPhoto;
    private Bitmap postImage;
    private View shutterFace;
    private final Runnable clearPoint=()->{focus=null;if (this.guideLines!=null) this.guideLines.invalidate();};
    private final Set<String> picked=new LinkedHashSet<>();
    private List<Ptp.Photo> visible=new ArrayList<>();
    private AlbumGrid grid;
    private boolean selecting;
    private TextView albumEmpty;
    private final Runnable sharpenVisible=this::sharpenVisible;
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
        grid=null;scene=null;guideLines=null;showFormat=0;picked.clear();selecting=false;cancelTimer();
        lastShot=null;postImage=null;postPhoto=null;focus=null;histogram=null;groupShot=false;
        if(a.viewer!=null&&a.viewer.camera()) a.viewer.close();
    }
    void connect() { connectTo(a.tab==3?0:a.tab); }
    void connectionOptions() { showOptions(a.tab==3?0:a.tab); }
    void connectTo(int target) {
        next=target;
        if(camera.canRestore()) {camera.retryAfterWake();return;}
        if(camera.hasQuickConnect()&&!camera.online&&!camera.connecting) {camera.quick(target);return;}
        showOptions(target);
    }

    private void showOptions(int target) {
        next=target;
        if(camera.online||camera.connecting) {
            Sheet s=new Sheet(camera.connecting?"正在连接相机":camera.model());
            s.info(camera.connecting?camera.error:camera.status()+"\n"+camera.summary());
            if(camera.online) {
                if(!camera.timing.isEmpty()&&!camera.demo) s.info(camera.timing);
                s.option("photos","相机选片",null,()->a.show(1));
                s.option("focus","遥控拍摄",null,()->a.show(2));
                s.option("bolt","边拍边传",null,this::autoTransfer);
            } else if(camera.waitingForWiFi()) {
                s.info("保持星辰在前台，等待热点恢复。若系统有提示，请允许加入相机网络。");
                s.option("wifi","已唤醒，立即重试",null,camera::retryAfterWake);
            }
            s.option("close",camera.connecting?"取消连接":"断开连接","保留已下载的照片",camera::disconnect);
            s.show();return;
        }
        Sheet sheet=new Sheet("连接 Nikon Z50II");
        if(camera.savedName()!=null) {
            sheet.info("已记住 "+camera.savedName());
            sheet.main("一键连接",()->camera.useSaved(target));
            gap(sheet.body,12);
            sheet.option("wifi","更换相机或修改密码",null,()->networkForm(target));
            sheet.option("close","忘记网络","只移除星辰记住的密码和网络名",()->confirm("忘记相机网络？","图库和传输记录会保留。","忘记网络",camera::forgetNetwork));
        } else {
            sheet.info("首次请在机身打开「网络菜单 → 连接至智能设备 → Wi-Fi 连接（AP mode）→ 建立 Wi-Fi 连接」。");
            sheet.main("加入并记住相机 Wi-Fi",()->networkForm(target));
            gap(sheet.body,12);
        }
        sheet.option("wifi","路由器 STA",camera.routerAddress()==null?"手机和相机在同一 Wi-Fi 下，保持手机联网":"上次连接 "+camera.routerAddress(),()->router(target));
        sheet.option("camera","已连相机 Wi-Fi，直接连接","使用当前 Wi-Fi 或修改机身 IP",()->currentNetwork(target));
        sheet.option("info","让相机自动开 Wi-Fi","开启「Wi-Fi 始终开启」，待机后半按快门即可恢复热点",this::guide);
        sheet.option("bt","查找蓝牙相机","传原片无需先配对蓝牙",this::bluetooth);
        sheet.option("camera","体验演示相机","使用内置样片，不访问真实机身",()->camera.demo(target));
        sheet.show();
    }

    private void networkForm(int target) {
        Sheet sheet=new Sheet("核对相机网络");
        sheet.info("输入机身 Wi-Fi 页面上的网络名称和密码，允许 Android 连接。下次直接在首页点「一键连接」。");
        EditText ssid=sheet.input("网络名称（SSID）",camera.savedName()==null?"":camera.savedName());
        int type=android.text.InputType.TYPE_CLASS_TEXT;
        ssid.setInputType(type|android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        EditText pass=sheet.input("Wi-Fi 密码","");
        pass.setInputType(type|android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD);
        pass.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
        pass.setSaveEnabled(false);
        pass.setImeOptions(android.view.inputmethod.EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        sheet.toggle("显示密码",false,show->{
            pass.setTransformationMethod(show?null:android.text.method.PasswordTransformationMethod.getInstance());
            pass.setSelection(pass.length());
        });
        CheckBox remember=sheet.toggle("记住这台相机",true,b->{});
        sheet.info("仅在连接成功后加密保存在本机。"+(android.os.Build.VERSION.SDK_INT>=33?
            "系统可能请求附近设备权限。":"当前系统需开启定位服务并允许精确位置才能连接附近设备，星辰不记录位置。"));
        EditText address=sheet.input("相机 IP 地址",camera.savedAddress());
        address.setInputType(android.text.InputType.TYPE_CLASS_PHONE);
        address.setVisibility(View.GONE);
        TextView toggle=fill(sheet.body,link("自定义机身地址",()->address.setVisibility(address.getVisibility()==View.GONE?View.VISIBLE:View.GONE)),38);
        toggle.setTextSize(13);
        TextView go=fill(sheet.body,button("加入热点并连接",true,()->{}),49);
        go.setOnClickListener(v->{
            CameraHotspot.Profile profile=new CameraHotspot.Profile(ssid.getText().toString(),pass.getText().toString(),address.getText().toString().trim());
            String issue=profile.validation();
            if(issue!=null) {
                if(issue.contains("IPv4")) { address.setVisibility(View.VISIBLE); address.setError(issue); }
                else (issue.contains("密码")?pass:ssid).setError(issue);
                return;
            }
            pass.setText("");
            sheet.close();
            camera.join(profile,remember.isChecked(),target);
        });
        fill(sheet.body,link("改用当前 Wi-Fi 或指定 IP",()->{sheet.close();currentNetwork(target);}),46);
        sheet.dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        sheet.show();
    }

    private void router(int target) {
        Sheet sheet=new Sheet("路由器 STA");
        sheet.info("在机身「连接至智能设备 → Wi-Fi 连接（STA mode）→ 创建配置文件」加入手机所在的 Wi-Fi，自动获取 IP。在下方填入机身地址。");
        EditText ip=sheet.input("相机的局域网 IPv4 地址",camera.routerAddress()==null?"":camera.routerAddress());
        ip.setInputType(android.text.InputType.TYPE_CLASS_PHONE);
        TextView go=fill(sheet.body,button("连接并记住地址",true,()->{}),48);
        go.setOnClickListener(v->{
            String host=ip.getText().toString().trim();
            try { CameraLink.privateIp(host); } catch(IOException ex) {ip.setError(ex.getMessage());return;}
            sheet.close();camera.connectRouter(host,target);
        });
        if(camera.routerAddress()!=null) fill(sheet.body,link("忘记路由器连接",()->{sheet.close();camera.forgetRouter();}),45);
        sheet.show();
    }

    private void currentNetwork(int target) {
        Sheet sheet=new Sheet("使用当前 Wi-Fi");
        sheet.info("手机已加入相机热点时可直接连接。同一路由器下可填写机身的 IPv4 地址。");
        EditText ip=sheet.input("例如 192.168.1.1",a.preferences.getString("camera-ip","192.168.1.1"));
        ip.setInputType(android.text.InputType.TYPE_CLASS_PHONE);
        TextView go=fill(sheet.body,button("连接相机",true,()->{}),48);
        go.setOnClickListener(v->{
            String address=ip.getText().toString().trim();
            try { CameraLink.privateIp(address); }
            catch(IOException ex) {ip.setError(ex.getMessage());return;}
            sheet.close();camera.connect(address,target);
        });
        gap(sheet.body,12);
        sheet.option("wifi","在系统设置里选择网络","回到星辰后尝试连接",()->settingsWifi(ip.getText().toString().trim()));
        sheet.show();
    }

    private String settingsAddress;
    private void settingsWifi(String address) {
        settingsAddress=address;
        try {a.startActivityForResult(new Intent(Settings.Panel.ACTION_WIFI),MainActivity.WIFI_SETTINGS);}
        catch(ActivityNotFoundException ex) {
            try {a.startActivityForResult(new Intent(Settings.ACTION_WIFI_SETTINGS),MainActivity.WIFI_SETTINGS);}
            catch(ActivityNotFoundException ignored) {settingsAddress=null;a.toast("请手动打开系统设置");}
        }
    }

    void returnFromWifi() {
        String address=settingsAddress;
        settingsAddress=null;
        if(address!=null&&!camera.online&&!camera.connecting) camera.connect(address,next);
    }

    private void settings(String action) {
        try {a.startActivity(new Intent(action));}
        catch(ActivityNotFoundException ex) {a.toast("请手动打开系统设置");}
    }

    void guide() {
        Sheet s=new Sheet("让相机自动开 Wi-Fi");
        s.head("1  开机自动开启热点");
        s.info("Z50II C 固件 1.10 起，在「网络菜单 → 连接至智能设备 → Wi-Fi 连接（AP mode）→ Wi-Fi 始终开启」选择 ON。");
        s.head("2  首次加入并记住网络");
        s.info("首次在星辰填入机身的网络名称和密码，允许系统连接。之后点首页「一键连接」。传图无需先连接蓝牙。");
        s.head("3  延长待机时间");
        s.info("大批传图时在「自定义设定菜单 → c3 电源关闭延迟 → 待机定时器」选择较长的时间，耗电会增加。");
        s.head("4  待机后半按快门");
        s.info("待机时机身会停发 Wi-Fi。半按快门唤醒后，让星辰保持前台等待重连，并按系统提示确认。");
        s.main("连接设置",this::connectionOptions);s.show();
    }

    void connectionFailure(String reason) {
        Sheet s=new Sheet("相机未连接");
        s.info(reason);
        s.main(camera.canRestore()?"重新连接并恢复传图":"连接设置",()->{
            if(camera.canRestore()) camera.retryAfterWake();else showOptions(next);
        });
        gap(s.body,14);
        s.option("wifi","核对相机网络和密码",null,()->networkForm(next));
        s.option("camera","使用当前 Wi-Fi",null,()->currentNetwork(next));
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
        s.info("只接收开启后新增的文件。请保持前台。「全部照片」包含 RAW 和 JPEG，接收视频时请单独选「视频」。");
        int[] choice={camera.receiverFormat()};
        a.hub.choose(s.body,new String[]{"全部照片","仅 RAW","JPEG / HEIF","视频"},choice[0],v->choice[0]=v);
        if(!camera.online) {
            s.info("请连接后再开启。演示相机只会生成演示 JPEG。");
            s.main("先连接相机",()->{
                camera.format=choice[0];connectTo(0);
            });
        } else {
            if(camera.demo) s.info("演示相机只生成 JPEG。选择「仅 RAW」或「视频」时没有符合条件的文件。");
            if(camera.canRememberReceiver()) s.toggle("下次连上这台相机自动接收所选格式",camera.rememberReceiver(),camera::rememberReceiver);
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
        fill(content,centered(camera.connecting?camera.error:"尚未连接相机",camera.connecting?16:21,FG,true),58);
        fill(content,hint(tab==1?"连上 Wi-Fi 后，在这里浏览和下载原片。":"连上相机后调节参数、实时取景并远程拍摄。"),W);
        gap(content,25);
        put(content,button(camera.connecting?"取消连接":"连接相机",true,()->{
            if(camera.connecting) camera.disconnect(); else connectTo(tab);
        }),196,49);
        if(camera.waitingForWiFi()) put(content,link("已唤醒，立即重试",camera::retryAfterWake),W,50);
        if(!camera.connecting) put(content,link("体验演示相机",()->camera.demo(tab)),W,50);
        return page;
    }

    View album() {
        if(!camera.online) return offline("相机相册",1);
        LinearLayout page=col();
        albumTop=fill(page,col(),W);
        int position=grid==null?0:grid.getFirstVisiblePosition();
        LinearLayout filter=scrollRow(page,50,14);
        for(int i=0;i<CameraLink.FORMATS.length;i++) {
            int k=i;
            put(filter,chip(CameraLink.FORMATS[i],i==showFormat,()->{
                showFormat=k;grid=null;a.show(1);
            }),W,34);
            gap(filter,8);
        }
        FrameLayout middle=put(page,new FrameLayout(a),M,0,1);
        grid=layer(middle,new AlbumGrid(a),M,M,CENTER);
        grid.setNumColumns(3); grid.setHorizontalSpacing(dp(4));grid.setVerticalSpacing(dp(4));
        pad(grid,10,6);grid.setSelector(new ColorDrawable(0));
        visible=new ArrayList<>();
        albumEmpty=layer(middle,hint(""),M,W,CENTER);pad(albumEmpty,18,10);
        grid.setAdapter(new BaseAdapter(){
            public int getCount(){return visible.size();}
            public Ptp.Photo getItem(int i){return visible.get(i);}
            public long getItemId(int i){return getItem(i).id;}
            public boolean hasStableIds(){return true;}
            public View getView(int i,View recycled,ViewGroup p) {
                Ptp.Photo photo=getItem(i);
                FrameLayout box=a.hub.tile(Math.max(dp(80),grid.getColumnWidth()),photo.ext,selecting,picked.contains(photo.key));
                box.setContentDescription(photo.name+(picked.contains(photo.key)?" 已选择":""));
                ImageView image=(ImageView)box.getChildAt(0);
                if(photo.sample>=0&&photo.id>4) a.art(image,photo.key,()->Engine.bitmap(camera.captured(photo),null,550));
                else if(photo.sample>=0) a.asset(image,Shot.SAMPLES[photo.sample],2);
                else if(photo.thumb!=null) {
                    byte[] small=photo.thumb;
                    a.art(image,photo.key+":"+small.length,()->Engine.bitmap(null,small,620));
                }
                TextView caption=layer(box,centered(camera.imported(photo)?"✓ 已导入":photo.name,10.5f,FG,true),M,25,BOTTOM);
                caption.setTag("imported:"+photo.key);
                caption.setBackgroundColor(0x95000000);
                return box;
            }
        });
        grid.bind(picked,i->visible.get(i).key,()->selecting,()->{
            for(int n=0;n<grid.getChildCount();n++) {
                int pos=grid.getFirstVisiblePosition()+n;
                if(pos>=visible.size()) break;
                FrameLayout cell=(FrameLayout)grid.getChildAt(n);
                Ptp.Photo item=visible.get(pos);
                boolean checked=picked.contains(item.key);
                if(!Boolean.valueOf(checked).equals(cell.getTag())) {
                    a.hub.selectionMark(cell,checked);
                    cell.setContentDescription(item.name+(checked?" 已选择":""));
                }
            }
            albumBars();
        });
        grid.setOnItemClickListener((p,v,i,id)->{
            if(!selecting) {inspect(i);return;}
            Ptp.Photo item=visible.get(i);
            String key=item.key;if(!picked.remove(key)) picked.add(key);
            a.hub.selectionMark((FrameLayout)v,picked.contains(key));
            v.setContentDescription(item.name+(picked.contains(key)?" 已选择":""));albumBars();
        });
        grid.setOnItemLongClickListener((p,v,i,id)->{ inspect(i);return true; });
        albumActions=fill(page,col(),W);
        updateAlbums();
        grid.setSelection(position);
        grid.setOnScrollListener(new AbsListView.OnScrollListener(){
            public void onScrollStateChanged(AbsListView view,int state) {
                if(view!=grid) return;
                camera.cancelTiles();
                if(state==SCROLL_STATE_IDLE) scheduleGrid();
            }
            public void onScroll(AbsListView view,int first,int count,int total) {
                if(view==grid&&first+count+9>=total) view.post(Devices.this::nearEnd);
            }
        });
        return page;
    }

    boolean refreshAlbum() {
        if(grid==null||!grid.isAttachedToWindow()) return false;
        updateAlbums();
        return true;
    }
    private void updateAlbums() {
        // 增量刷新原 GridView；不能在到达分页边界时重建页面并打断手指正在进行的选择。
        List<Ptp.Photo> latest=new ArrayList<>();
        for(Ptp.Photo p:camera.photos) if(p.matches(showFormat)) latest.add(p);
        if(!visible.equals(latest)) {
            visible.clear();visible.addAll(latest);
            ((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();
        }
        albumEmpty.setVisibility(visible.isEmpty()?View.VISIBLE:View.GONE);
        albumEmpty.setText(camera.loading?"正在读取相机相册…":camera.demo&&showFormat==1?"演示机仅有 JPEG，试试从读卡器导入 NEF":showFormat==3?"暂无可传入的视频":"暂无符合条件的文件");
        albumBars();
        if(a.viewer!=null&&a.viewer.camera()) a.viewer.updateList();
        grid.post(this::nearEnd);scheduleGrid();
    }
    private void nearEnd() {
        if(grid==null||!grid.isAttachedToWindow()||a.tab!=1||!camera.online||camera.loading||
            camera.working||!camera.more()||!camera.error.isEmpty()||a.viewer!=null) return;
        if(visible.isEmpty()||grid.getLastVisiblePosition()+10>=visible.size()) camera.morePhotos();
    }
    private void scheduleGrid() {
        a.main.removeCallbacks(sharpenVisible);
        a.main.postDelayed(sharpenVisible,170);
    }
    private void sharpenVisible() {
        if(grid==null||!grid.isAttachedToWindow()||a.tab!=1||!camera.online||camera.demo||
            camera.working||camera.loading||a.viewer!=null) return;
        camera.cancelTiles();
        for(int i=grid.getFirstVisiblePosition();i>=0&&i<=grid.getLastVisiblePosition()&&i<visible.size();i++) {
            Ptp.Photo file=visible.get(i);
            final int pos=i;
            camera.sharpen(file,data->{
                if(grid==null||pos>=visible.size()||visible.get(pos)!=file||data==file.thumb) return;
                file.thumb=data;
                View child=grid.getChildAt(pos-grid.getFirstVisiblePosition());
                if(child instanceof FrameLayout) {
                    ImageView image=(ImageView)((FrameLayout)child).getChildAt(0);
                    a.art(image,file.key+":"+data.length,()->Engine.bitmap(null,data,620));
                }
            });
        }
    }
    private void inspect(int i) {
        if(i<0||i>=visible.size()) return;
        camera.cancelTiles();
        new AlbumLightbox(a,null,visible,picked,i,()->{
            if(grid==null||!camera.online) return;
            if(!picked.isEmpty()) selecting=true;
            ((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();
            updateAlbums();
        },photo->{camera.add(Collections.singletonList(photo));queue();});
    }

    boolean selecting() {return selecting;}
    void clearSelection() {
        picked.clear();selecting=false;
        if(grid!=null&&a.tab==1) {((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();albumBars();}
    }
    void markImported(Ptp.Photo photo) {
        if (grid==null || !grid.isAttachedToWindow()) return;
        // 只更新在屏的标签，避免一次下载完成就重建网格、打断手指滑选。
        TextView caption=grid.findViewWithTag("imported:"+photo.key);
        if (caption!=null && camera.imported(photo)) caption.setText("✓ 已导入");
    }

    static final class CardSelection {
        final List<Ptp.Photo> files=new ArrayList<>();
        final Set<String> visibleKeys=new HashSet<>();
        final int hidden;
        final boolean allVisible;
        CardSelection(List<Ptp.Photo> loaded,List<Ptp.Photo> visible,Set<String> picked) {
            for(Ptp.Photo file:visible) visibleKeys.add(file.key);
            int others=0;
            for(Ptp.Photo file:loaded) if(picked.contains(file.key)) {
                files.add(file);
                if(!visibleKeys.contains(file.key)) others++;
            }
            hidden=others;
            allVisible=!visible.isEmpty() && picked.containsAll(visibleKeys);
        }
        void toggleVisible(Set<String> picked) {
            if(allVisible) picked.removeAll(visibleKeys); else picked.addAll(visibleKeys);
        }
    }

    private void albumBars() {
        albumTop.removeAllViews();albumActions.removeAllViews();
        CardSelection selection=selecting?new CardSelection(camera.photos,visible,picked):null;
        String unit=(selecting?selection.files:visible).stream().anyMatch(p->p.movie)?" 项":" 张";
        LinearLayout top=fill(albumTop,header(selecting?"已选 "+selection.files.size()+unit:camera.demo?"演示相册":"相机相册"),56);
        put(top,link(selecting?"取消":"选择",()->{
            if(selecting) clearSelection();
            else {selecting=true;((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();albumBars();}
        }),W,44);
        if(!selecting) put(top,icon("refresh","刷新相机相册",FG,false,()->{ picked.clear();camera.refresh(); }),42,44);
        put(top,icon("download","传输队列",FG,true,this::queue),38,38);
        if(!selecting) {
            String caption=camera.loading?"正在读取…  ·  "+visible.size()+unit:
                showFormat==3?"轻点看封面  ·  下载后到图库回放":"轻点看大图  ·  点「选择」后可滑动多选";
            fill(albumActions,hint(caption),37);
            return;
        }
        if(selection.hidden>0) fill(albumActions,hint("已选的 "+selection.hidden+" 项在其他筛选中，将一并传入"),29);
        LinearLayout bar=fill(albumActions,row(),67);pad(bar,14,5,14,9);
        put(bar,link(selection.allVisible?"取消全选":camera.more()?"全选已加载":"全选",()->{
            selection.toggleVisible(picked);
            ((BaseAdapter)grid.getAdapter()).notifyDataSetChanged();albumBars();
        }),W,44).setEnabled(!visible.isEmpty());
        gap(bar,7);
        flex(bar,button(selection.files.isEmpty()?"横向滑动多选":"下载 "+selection.files.size()+unit+"原件",!selection.files.isEmpty(),()->{
            if(selection.files.isEmpty()) {a.toast("横向起划，停在边缘可以继续滚动");return;}
            clearSelection();camera.add(selection.files);queue();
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
            if(camera.recovering()) fill(rows,hint(camera.error),W);
            if(camera.waitingForWiFi()) fill(rows,link("已唤醒，立即重试",camera::retryAfterWake),46);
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
        put(top,icon("hist","实时直方图",histogramOn?GOLD:FG,false,()->{
            histogramOn=!histogramOn;
            sampledAt=0;
            a.show(2);
        }),38,43);
        put(top,icon("bolt","边拍边传",camera.automatic?GOLD:FG,false,this::autoTransfer),38,43);
        put(top,icon("download","传输队列",FG,false,this::queue),38,43);
        put(top,icon("refresh","刷新参数",FG,false,()->{ if(camera.demo) a.toast("演示参数已更新");else camera.refreshProps(); }),38,43);
        FrameLayout preview=fill(page,new FrameLayout(a),Math.min(350,Math.max(217,Math.round(a.getResources().getConfiguration().screenWidthDp*.70f))));
        preview.setBackgroundColor(Color.BLACK);
        scene=layer(preview,new ImageView(a),M,M,CENTER);
        scene.setScaleType(ImageView.ScaleType.FIT_CENTER);
        if(camera.live&&camera.liveImage()!=null) scene.setImageBitmap(camera.liveImage());
        guideLines=layer(preview,new View(a){
            @Override protected void onDraw(Canvas canvas) {
                Bitmap source=camera.liveImage();
                if(!camera.live||source==null||source.isRecycled()) return;
                float scale=Math.min(getWidth()/(float)source.getWidth(),getHeight()/(float)source.getHeight());
                float width=source.getWidth()*scale,height=source.getHeight()*scale;
                float left=(getWidth()-width)*.5f,top=(getHeight()-height)*.5f;
                Paint p=new Paint();p.setColor(0x80ffffff);p.setStrokeWidth(1.6f);
                if(gridOn) for(int k=1;k<=2;k++) {
                    float x=left+width*k/3f,y=top+height*k/3f;
                    canvas.drawLine(x,top,x,top+height,p);canvas.drawLine(left,y,left+width,y,p);
                }
                if (histogramOn && histogram!=null && histogram[128]>0) {
                    int bottom=getHeight()-dp(14), x=dp(14), w=dp(113), h=dp(46);
                    p.setColor(0x90000000);
                    canvas.drawRoundRect(x-dp(4),bottom-h-dp(4),x+w+dp(4),bottom+dp(4),dp(7),dp(7),p);
                    p.setColor(FG);
                    p.setStrokeWidth(w/128f+1);
                    for(int i=0;i<128;i++) {
                        float pos=x+i*w/128f;
                        canvas.drawLine(pos,bottom,pos,bottom-h*(float)Math.sqrt(histogram[i]/(double)histogram[128]),p);
                    }
                }
                if (focus!=null) {
                    float x=left+focus.x*width, y=top+focus.y*height;
                    p.setColor(GOLD);
                    p.setStyle(Paint.Style.STROKE);
                    p.setStrokeWidth(dp(2));
                    canvas.drawRoundRect(x-dp(22),y-dp(19),x+dp(22),y+dp(19),dp(5),dp(5),p);
                }
            }
        },M,M,CENTER);
        scene.setContentDescription("相机取景画面");
        GestureDetector taps=new GestureDetector(a,new GestureDetector.SimpleOnGestureListener(){
            @Override public boolean onDown(MotionEvent event) {return true;}
            @Override public boolean onSingleTapUp(MotionEvent event) {
                if (armed) return true;
                if (!camera.live) { if (camera.canLive()) camera.beginLive(); return true; }
                Bitmap image = camera.liveImage();
                if (image==null || image.isRecycled()) return true;
                float scale=Math.min(scene.getWidth()/(float)image.getWidth(),scene.getHeight()/(float)image.getHeight());
                float w=image.getWidth()*scale,h=image.getHeight()*scale;
                float u=(event.getX()-(scene.getWidth()-w)*.5f)/w,v=(event.getY()-(scene.getHeight()-h)*.5f)/h;
                if(u>=0 && u<=1 && v>=0 && v<=1) camera.tapFocus(u,v);
                return true;
            }
        });
        scene.setOnTouchListener((v,event)->taps.onTouchEvent(event));
        lastShot=layer(preview,new ImageView(a),62,62,END|BOTTOM);
        lastShot.setTranslationX(-dp(10));lastShot.setTranslationY(-dp(10));
        lastShot.setBackground(outlined(BG,11,GOLD,2));pad(lastShot,3,3);
        lastShot.setScaleType(ImageView.ScaleType.CENTER_CROP);
        lastShot.setContentDescription("回看新照片");
        touch(lastShot,this::review);
        showCapture();
        if(camera.live && camera.liveImage()!=null) sample(camera.liveImage());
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
        flex(actions,button(groupShot?"合影 10 秒":timer==0?"定时拍摄":timer+" 秒",false,this::timing),41);
        liveChanged();
        LinearLayout options=fill(page,row(),42);
        pad(options,14,0);
        flex(options,chip(groupShot?"退出合影":"合影 · 10 秒后拍 3 张",groupShot,()->{
            if(armed) return;
            groupShot=!groupShot;
            if(groupShot) reviewOn=true;
            a.show(2);
        }),34);
        gap(options,8);
        put(options,chip("拍后回看",reviewOn,()->{
            if(armed) return;
            reviewOn=!reviewOn;
            if(!reviewOn){postImage=null;postPhoto=null;}
            a.show(2);
        }),W,34);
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
        shutterFace=inside;
        shutterFace.setBackground(round(armed?RED:camera.demo?GOLD:FG,34));shutter.setContentDescription(armed?"停止拍摄":"拍摄");
        shutter.setKeepScreenOn(armed);
        touch(shutter,this::shutter);
        flex(fire,link("连接状态",this::connect),46);
        fill(page,hint(groupShot?"倒计时后每隔 2 秒拍一张 · 再次点按停止":camera.demo?"演示 JPEG  ·  不会触发真实机身":"取景时可点按画面对焦 · 以机身确认为准"),29);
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
            sample(image);
            if(guideLines!=null) guideLines.invalidate();
        }
    }
    void liveChanged() {
        if(guideLines!=null) guideLines.invalidate();
        if(liveControl==null||scene==null||a.tab!=2) return;
        liveControl.setText(camera.live?"结束取景":"开启取景");
        liveMessage.setText(camera.live?"正在获取画面…":camera.canLive()?"点击下方「开启取景」":"当前模式不支持实时取景");
        if(!camera.live) { scene.setImageDrawable(null);focus=null;histogram=null;sampledAt=0; }
        liveMessage.setVisibility(camera.live&&camera.liveImage()!=null?View.GONE:View.VISIBLE);
    }
    private void timing() {
        if(armed) return;
        Sheet s=new Sheet("定时拍摄");
        for(int value:new int[]{0,2,5,10}) s.option("timer",value==0?"立即拍摄":value+" 秒",null,()->{
            cancelTimer();timer=value;groupShot=false;a.show(2);
        });
        s.info("按下快门后开始倒计时。再按一次取消，离开遥控页也会取消。");
        s.show();
    }
    private void sample(Bitmap image) {
        long now=android.os.SystemClock.elapsedRealtime();
        if(histogramOn && now-sampledAt>=320) {
            histogram=PreviewPipeline.histogram(image);
            sampledAt=now;
        }
    }

    void focusMark(float x,float y) {
        focus=new PointF(x,y);
        if(guideLines!=null) guideLines.invalidate();
        a.main.removeCallbacks(clearPoint);
        a.main.postDelayed(clearPoint,1300);
    }

    private void showCapture() {
        if(lastShot==null) return;
        lastShot.setImageBitmap(postImage);
        lastShot.setVisibility(reviewOn && postImage!=null ? View.VISIBLE : View.GONE);
    }
    void postview(int token,Ptp.Photo photo,Bitmap image) {
        if(!currentSeries(token) || !camera.online || !reviewOn || a.tab!=2) return;
        postPhoto=photo;
        postImage=image;
        showCapture();
    }
    private void review() {
        if(postPhoto==null || postImage==null) return;
        Ptp.Photo shot=postPhoto;
        int token=series;
        Sheet s=new Sheet("拍后回看");
        ImageView frame=fill(s.body,new ImageView(a),254);
        frame.setImageBitmap(postImage);
        frame.setScaleType(ImageView.ScaleType.FIT_CENTER);
        fill(s.body,centered(shot.name,15,FG,true),36);
        s.info("相机新增文件的缩略图 · 请在原片中确认细节");
        s.main("传入这张原片",()->{
            if(camera.online && currentSeries(token)) camera.add(Collections.singletonList(shot));
        });
        s.show();
    }
    private void shutter() {
        if(armed) {cancelTimer();a.toast("已取消尚未发出的快门");return;}
        if(!camera.supports(0x9207)&&!camera.supports(0x100e)) {a.toast("当前模式未开放遥控拍摄");return;}
        if(camera.shooting) return;
        if(groupShot && !camera.demo) {
            int token=series;
            confirm("合影拍摄","10 秒后拍 3 张，每张间隔 2 秒。再次点击快门可停止后续拍摄。","开始拍摄",()->{
                if (currentSeries(token) && !armed && groupShot) startShutter();
            });
        } else startShutter();
    }
    private void startShutter() {
        series++;
        remaining=groupShot?3:1;
        countdown=groupShot?10:timer;
        armed=true;
        postImage=null;
        postPhoto=null;
        showCapture();
        syncShutter();
        tick();
    }
    private void syncShutter() {
        if(shutterFace==null) return;
        View button=(View)shutterFace.getParent();
        button.setContentDescription(armed?"停止拍摄":"拍摄");
        button.setKeepScreenOn(armed);
        shutterFace.setBackground(round(armed?RED:camera.demo?GOLD:FG,34));
    }
    private void tick() {
        if(!armed || !camera.online || a.tab!=2 || a.editor!=null) {cancelTimer();return;}
        String step=groupShot?"   "+(4-remaining)+"/3":"";
        if(countdown==0) {
            shutterNote.setText("拍摄中"+step);
            camera.shoot(series,reviewOn && remaining==1);
            return;
        }
        shutterNote.setText(countdown+" s"+step);
        a.main.postDelayed(tick,1000);
        countdown--;
    }
    boolean currentSeries(int candidate) { return candidate==series; }
    void cancelTimer() {
        series++;
        a.main.removeCallbacks(tick);
        countdown=remaining=0;
        armed=false;
        if(shutterNote!=null) shutterNote.setText("");
        syncShutter();
    }
    void captured(int token) {
        if(!currentSeries(token) || !armed) return;
        if (--remaining>0) { countdown=2;tick();return; }
        armed=false;
        if(shutterNote!=null) shutterNote.setText("");
        syncShutter();
    }
}

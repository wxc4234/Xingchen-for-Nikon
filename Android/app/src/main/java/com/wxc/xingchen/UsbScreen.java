package com.wxc.xingchen;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.hardware.usb.*;
import android.os.Build;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;

final class UsbScreen extends Ui {
    private final UsbManager manager;
    private final String access;
    private final ExecutorService serial=Executors.newSingleThreadExecutor();
    private final Set<Integer> chosen=new HashSet<>();
    private final List<CableImport.Entry> visible=new ArrayList<>();
    private List<CableImport.Entry> items=Collections.emptyList();
    private UsbDevice device;
    private CableImport cable;
    private Dialog dialog;
    private LinearLayout body, controls;
    private TextView status, submit;
    private ListView list;
    private PendingIntent permission;
    private boolean registered, busy, added;
    private volatile boolean canceled, stopped;
    private volatile int session;
    private int filter;

    UsbScreen(MainActivity a) {
        super(a);
        manager=a.getSystemService(UsbManager.class);
        access=a.getPackageName()+".USB."+UUID.randomUUID();
    }

    private final BroadcastReceiver receiver=new BroadcastReceiver() {
        @Override public void onReceive(Context context,Intent signal) {
            if(stopped || manager==null) return;
            String action=signal.getAction();
            if(access.equals(action) && permission!=null && device!=null) {
                permission.cancel();
                permission=null;
                // 回调仅用于唤醒。以系统当前的设备和授权状态为准。
                if(attached() && manager.hasPermission(device)) open();
                else scan("尚未允许访问，请重新选择设备并授权。");
            } else if(UsbManager.ACTION_USB_DEVICE_DETACHED.equals(action)) {
                if(device==null || !attached()) scan("设备已断开。已导入的文件仍在图库中。");
            } else if(UsbManager.ACTION_USB_DEVICE_ATTACHED.equals(action) && device==null) scan("");
        }
    };

    private boolean attached() {
        if(device==null) return false;
        UsbDevice current=manager.getDeviceList().get(device.getDeviceName());
        return current!=null && current.getDeviceId()==device.getDeviceId()
            && current.getProductId()==device.getProductId() && current.getVendorId()==device.getVendorId();
    }

    void show() {
        if(a.usb!=null) {serial.shutdown();return;}
        a.usb=this;
        body=col();
        dialog=fullPage("USB 直连相机",body);
        dialog.setOnDismissListener(d->stop());
        IntentFilter events=new IntentFilter(access);
        events.addAction(UsbManager.ACTION_USB_DEVICE_DETACHED);
        events.addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED);
        try {
            if(Build.VERSION.SDK_INT>=33) a.registerReceiver(receiver,events,Context.RECEIVER_NOT_EXPORTED);
            else a.registerReceiver(receiver,events);
            registered=true;
            scan("");
        } catch(SecurityException denied) {scan("系统不允许访问 USB，请改用文件或读卡器。");}
    }

    void stop() {
        if(stopped) return;
        stopped=true;
        disconnect();
        if(registered) a.unregisterReceiver(receiver);
        serial.shutdown();
        a.usb=null;
        if(dialog.isShowing()) dialog.dismiss();
        if(!a.isFinishing() && !a.isDestroyed()) {
            if(added) {a.hub.resetGallery();a.show(3);}
            else a.hub.redrawGallery();
        }
    }
    private void disconnect() {
        ++session;
        canceled=true;
        if(permission!=null) {permission.cancel();permission=null;}
        if(dialog!=null) dialog.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        device=null;
        CableImport current=cable;
        cable=null;
        if(current!=null) serial.execute(current::close);
        chosen.clear();
        items=Collections.emptyList();
        visible.clear();
        busy=false;
        filter=0;
    }
    private void resetBody() {
        while(body.getChildCount()>1) body.removeViewAt(1);
    }
    private void scan(String notice) {
        disconnect();
        resetBody();
        ScrollView scroll=put(body,new ScrollView(a),M,0,1);
        LinearLayout box=col();
        scroll.addView(box);
        pad(box,20,16);
        fill(box,glyph("link",GOLD,32),62);
        fill(box,centered("连接 USB 相机",20,FG,true),46);
        if(!notice.isEmpty()) {fill(box,hint(notice),W);gap(box,14);}
        if(manager!=null && registered) {
            try {
                for(UsbDevice dev:manager.getDeviceList().values()) {
                    if(!CableImport.camera(dev)) continue;
                    String name=dev.getProductName();
                    if(name==null || name.isEmpty()) name="USB 相机 "+dev.getDeviceId();
                    fill(box,action("camera",name,true,()->choose(dev)),48);
                    gap(box,12);
                }
            } catch(SecurityException denied) {fill(box,hint("系统限制了 USB 访问"),W);}
        }
        fill(box,hint("使用数据线连接相机，打开机身并选择 MTP/PTP 模式。点击设备名称后授权访问。"),W);
        gap(box,16);
        fill(box,hint("星辰只读取选中的原件，不删除存储卡上的文件。若设备使用大容量存储模式，请改用文件导入。"),W);
        gap(box,24);
        fill(box,button("重新检测",false,()->scan("")),48);
        gap(box,6);
        fill(box,link("从文件或读卡器导入",()->{dialog.dismiss();a.picker(true,false);}),44);
    }

    private void choose(UsbDevice camera) {
        device=camera;
        resetBody();
        status=fill(body,hint("正在请求设备授权…"),W);
        pad(status,16,12);
        controls=fill(body,row(),46);
        list=put(body,new ListView(a),M,0,1);
        LinearLayout footer=fill(body,col(),W);
        pad(footer,16,8);
        submit=fill(footer,button("返回设备列表",false,()->scan("")),46);
        try {
            if(manager.hasPermission(camera)) {open();return;}
            Intent intent=new Intent(access).setPackage(a.getPackageName());
            permission=PendingIntent.getBroadcast(a,0,intent,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_ONE_SHOT);
            manager.requestPermission(camera,permission);
        } catch(RuntimeException error) {scan(MainActivity.explain(error));}
    }

    private boolean expired(int token) {return stopped || token!=session;}
    private void post(int token,Runnable action) {
        a.main.post(()->{if(!expired(token)) action.run();});
    }
    private void open() {
        int token=session;
        UsbDevice selected=device;
        canceled=false;
        status.setText("正在读取相机文件目录…");
        serial.execute(()->{
            CableImport opened=null;
            try {
                opened=new CableImport(manager,selected);
                List<CableImport.Entry> rows=opened.catalog(()->expired(token),
                    count->post(token,()->status.setText("已读取 "+count+" 个文件…")));
                CableImport connection=opened;
                a.main.post(()->{
                    if(expired(token)) {connection.close();return;}
                    cable=connection;
                    items=rows;
                    status.setText(rows.isEmpty()?"没有找到可导入的照片和视频":"共 "+rows.size()+" 个文件");
                    display();
                });
            } catch(Exception|OutOfMemoryError problem) {
                if(opened!=null) opened.close();
                post(token,()->scan(MainActivity.explain(problem)));
            }
        });
    }
    private void display() {
        visible.clear();
        for(CableImport.Entry item:items) if(filter==0 || item.movie==(filter==2)) visible.add(item);
        controls.removeAllViews();
        String[] tags={"全部","照片","视频"};
        pad(controls,10,4);
        for(int i=0;i<tags.length;i++) {
            int type=i;
            flex(controls,chip(tags[i],filter==i,()->{if(!busy){filter=type;display();}}),34);
            gap(controls,5);
        }
        boolean all=!visible.isEmpty();
        for(CableImport.Entry item:visible) if(!chosen.contains(item.handle)) {all=false;break;}
        boolean uncheck=all;
        put(controls,link(all?"取消全选":"全选",()->{
            if(busy) return;
            for(CableImport.Entry item:visible) {
                if(uncheck) chosen.remove(item.handle);
                else chosen.add(item.handle);
            }
            display();
        }),72,38);
        int position=list.getFirstVisiblePosition();
        list.setAdapter(rows);
        if(position<visible.size()) list.setSelection(position);
        submit.setText(chosen.isEmpty()?"返回设备列表":"导入已选 "+chosen.size()+" 个文件");
        submit.setTextColor(chosen.isEmpty()?FG:DARK);
        submit.setBackground(round(chosen.isEmpty()?RAISED:GOLD,34));
        touch(submit,()->{if(chosen.isEmpty()) scan("");else download();});
    }
    private final BaseAdapter rows=new BaseAdapter() {
        public int getCount(){return visible.size();}
        public long getItemId(int i){return getItem(i).handle;}
        public CableImport.Entry getItem(int i){return visible.get(i);}
        public View getView(int index,View recycled,ViewGroup parent) {
            CableImport.Entry item=getItem(index);
            LinearLayout line=row();
            pad(line,16,10);
            FrameLayout frame=put(line,new FrameLayout(a),62,52);
            clip(frame,8);
            layer(frame,glyph(item.movie?"play":"image",MUTED,19),M,M,Gravity.CENTER);
            ImageView image=layer(frame,new ImageView(a),M,M,Gravity.CENTER);
            image.setScaleType(ImageView.ScaleType.CENTER_CROP);
            preview(image,item);
            gap(line,14);
            LinearLayout data=flex(line,col(),W);
            fill(data,label(item.name,14,FG,true),26);
            fill(data,label(MovieStore.sizeLabel(item.size),12,MUTED,false),22);
            boolean on=chosen.contains(item.handle);
            put(line,glyph(on?"done":"plus",on?GOLD:MUTED,21),32,44);
            line.setSelected(on);
            touch(line,()->{
                if(busy) return;
                if(!chosen.add(item.handle)) chosen.remove(item.handle);
                display();
            });
            return line;
        }
    };

    private void preview(ImageView target,CableImport.Entry item) {
        int token=session;
        CableImport source=cable;
        String key="usb-"+access+"-"+token+"-"+item.handle;
        Bitmap cached=a.thumbs.get(key);
        if(cached!=null) {target.setImageBitmap(cached);return;}
        target.postDelayed(()->{
            if(expired(token) || busy || source==null || !target.isAttachedToWindow()) return;
            serial.execute(()->{
                if(expired(token)) return;
                try {
                    byte[] bytes=source.thumbnail(item);
                    if(bytes==null) return;
                    BitmapFactory.Options opts=new BitmapFactory.Options();
                    opts.inJustDecodeBounds=true;
                    BitmapFactory.decodeByteArray(bytes,0,bytes.length,opts);
                    if(opts.outWidth<1 || opts.outHeight<1 || opts.outWidth>32000 || opts.outHeight>32000) return;
                    opts.inJustDecodeBounds=false;
                    opts.inSampleSize=1;
                    while(Math.max(opts.outWidth,opts.outHeight)/opts.inSampleSize>360) opts.inSampleSize*=2;
                    Bitmap thumb=BitmapFactory.decodeByteArray(bytes,0,bytes.length,opts);
                    if(thumb!=null) post(token,()->{
                        a.thumbs.put(key,thumb);
                        if(target.isAttachedToWindow()) target.setImageBitmap(thumb);
                    });
                } catch(RuntimeException|OutOfMemoryError ignored) {}
            });
        },180);
    }

    private void download() {
        if(busy || cable==null) return;
        int token=session;
        CableImport source=cable;
        List<CableImport.Entry> selected=new ArrayList<>();
        for(CableImport.Entry item:items) if(chosen.contains(item.handle)) selected.add(item);
        canceled=false;
        busy=true;
        dialog.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        submit.setText("停止导入");
        touch(submit,()->{canceled=true;submit.setText("正在停止…");});
        serial.execute(()->{
            int imported=0, skipped=0, failed=0, index=0;
            String first="";
            for(CableImport.Entry item:selected) {
                if(canceled || expired(token)) break;
                String label=(++index)+" / "+selected.size()+" · "+item.name;
                post(token,()->status.setText(label));
                try {
                    int[] previous={-1};
                    boolean result=source.download(item,a.library,()->canceled || expired(token),percent->{
                        if(previous[0]!=percent) post(token,()->status.setText(label+" · "+percent+"%"));
                        previous[0]=percent;
                    });
                    if(result) imported++; else skipped++;
                    post(token,()->{added|=result;chosen.remove(item.handle);});
                } catch(InterruptedIOException cancel) {break;}
                catch(Exception|OutOfMemoryError problem) {
                    failed++;
                    if(first.isEmpty()) first="\n"+item.name+" · "+MainActivity.explain(problem);
                }
            }
            String summary=(canceled?"已停止 · ":"")+"导入 "+imported+" 个，重复 "+skipped+" 个，失败 "+failed+" 个"+first;
            post(token,()->{
                dialog.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                busy=false;
                status.setText(summary);
                display();
            });
        });
    }
}

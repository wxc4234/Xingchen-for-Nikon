package com.wxc.xingchen;

import android.Manifest;
import android.annotation.SuppressLint;
import android.bluetooth.*;
import android.bluetooth.le.*;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.*;
import java.util.*;

@SuppressLint("MissingPermission")
final class BluetoothLink {
    static final String[] NEW_PERMISSIONS={Manifest.permission.BLUETOOTH_SCAN,Manifest.permission.BLUETOOTH_CONNECT};
    static final String[] OLD_PERMISSIONS={Manifest.permission.ACCESS_FINE_LOCATION};
    static final UUID BATTERY=shortUUID("180f"), LEVEL=shortUUID("2a19"), INFO=shortUUID("180a"), MODEL=shortUUID("2a24");
    static UUID shortUUID(String n) { return UUID.fromString("0000"+n+"-0000-1000-8000-00805f9b34fb"); }
    final MainActivity a;
    final BluetoothAdapter adapter;
    final Map<String,Nearby> nearby=new LinkedHashMap<>();
    Runnable changed;
    boolean scanning,connecting,connected;
    String name="",message="在相机上打开「配对（Bluetooth）→ 开始配对」，再点搜索。";
    int battery=-1;
    private BluetoothLeScanner scanner;
    private BluetoothGatt link;
    private Nearby previous;
    private boolean active=true;
    private final Deque<Long> retries=new ArrayDeque<>();
    private final Runnable retry=()->{
        if(active&&previous!=null&&!connected&&link==null) {
            retries.addLast(SystemClock.elapsedRealtime());
            start(previous);
        }
    };
    private final Handler main=new Handler(Looper.getMainLooper());
    private final Runnable stopSearch=()->{
        stopScan();message=nearby.isEmpty()?"没有发现尼康。请靠近相机，确认机身处于配对状态。":"请选择自己的相机。";notifyUi();
    };
    private final Runnable timeout=()->{
        if(connecting) ended("蓝牙连接超时，请检查机身配对提示");
    };
    static final class Nearby {
        final BluetoothDevice device;
        final String name;
        final int rssi;
        Nearby(BluetoothDevice d,String s,int r) {device=d;name=s;rssi=r;}
    }
    BluetoothLink(MainActivity activity) {
        a=activity;
        BluetoothManager manager=(BluetoothManager)a.getSystemService(Context.BLUETOOTH_SERVICE);
        adapter=manager==null?null:manager.getAdapter();
    }
    String[] permissions() { return Build.VERSION.SDK_INT>=31?NEW_PERMISSIONS:OLD_PERMISSIONS; }
    boolean authorized() {
        for(String p:permissions()) if(a.checkSelfPermission(p)!=PackageManager.PERMISSION_GRANTED) return false;
        return true;
    }
    void notifyUi() {
        if(a.isDestroyed()) return;
        if(changed!=null) changed.run();
        else if(a.tab==0) a.refreshCamera();
    }
    boolean hasLast() {
        return authorized()&&adapter!=null&&BluetoothAdapter.checkBluetoothAddress(a.preferences.getString("last-ble",""));
    }
    void last() {
        if(!hasLast()) return;
        try {
            BluetoothDevice last=adapter.getRemoteDevice(a.preferences.getString("last-ble",""));
            connect(new Nearby(last,a.preferences.getString("ble-name","上次的相机"),0));
        } catch(RuntimeException e) {message="请重新搜索相机";notifyUi();}
    }
    void foreground(boolean enabled) {
        active=enabled;
        if(!enabled) {stopScan();main.removeCallbacks(retry);}
        else if(link==null&&previous!=null) recover();
    }
    private final ScanCallback scanCallback=new ScanCallback() {
        @Override public void onScanResult(int type,ScanResult result) {
            try {
                if(!scanning||!authorized()) return;
                BluetoothDevice device=result.getDevice();
                String label=result.getScanRecord()==null?null:result.getScanRecord().getDeviceName();
                if(label==null) label=device.getName();
                if(label==null||!label.toLowerCase(Locale.ROOT).matches(".*(nikon|z[ _-]?[0-9]|z[ ]?fc|coolpix).*")) return;
                String addr=device.getAddress(); Nearby prev=nearby.put(addr,new Nearby(device,label,result.getRssi()));
                if(prev==null || Math.abs(prev.rssi-result.getRssi())>=8) notifyUi();
            } catch(SecurityException e) { stopScan();message="请允许附近设备权限";notifyUi(); }
        }
        @Override public void onScanFailed(int code) {
            stopScan();message="扫描未能开始，请稍后重试（"+code+"）";notifyUi();
        }
    };
    void search() {
        if(scanning||connecting) return;
        stopScan();nearby.clear();
        try {
            if(adapter==null) {message="这台设备没有可用的低功耗蓝牙";notifyUi();return;}
            if(!authorized()) {a.requestPermissions(permissions(),MainActivity.BT);return;}
            if(!adapter.isEnabled()) { message="请开启系统蓝牙后重试";notifyUi();return; }
            scanner=adapter.getBluetoothLeScanner();
            if(scanner==null) {message="蓝牙扫描暂不可用";notifyUi();return;}
            scanning=true;message="正在搜索附近的尼康相机…";
            ScanSettings settings=new ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build();
            scanner.startScan(null,settings,scanCallback);
            main.postDelayed(stopSearch,14000);notifyUi();
        } catch(RuntimeException ex) {
            stopScan();message="请确认蓝牙权限和系统蓝牙开关";notifyUi();
        }
    }
    void stopScan() {
        main.removeCallbacks(stopSearch);
        if(scanning && scanner!=null) try { scanner.stopScan(scanCallback); } catch(RuntimeException ignored){}
        scanning=false;
    }
    void connect(Nearby entry) {
        disconnect();
        start(entry);
    }
    private void start(Nearby entry) {
        if(!authorized()) {message="请先允许附近设备权限";notifyUi();return;}
        try {
            name=entry.name;connecting=true;
            message="正在连接 "+name+"…";
            link=entry.device.connectGatt(a,false,gattCallback,BluetoothDevice.TRANSPORT_LE);
            if(link==null) throw new IllegalStateException();
            main.postDelayed(timeout,15000);notifyUi();
        } catch(RuntimeException e) { ended("蓝牙连接失败"); }
    }
    void disconnect() {
        previous=null;retries.clear();main.removeCallbacks(retry);
        clearLink();
        name="";message="蓝牙已断开";
    }
    private void clearLink() {
        stopScan();main.removeCallbacks(timeout);
        BluetoothGatt old=link;link=null;
        if(old!=null) try { old.disconnect();old.close(); }catch(RuntimeException ignored){}
        connecting=false;connected=false;battery=-1;
    }
    private void ended(String reason) {
        clearLink();
        message=reason;
        if(previous!=null) recover();else notifyUi();
    }
    private void recover() {
        main.removeCallbacks(retry);
        long[] delays={1000,2000,5000};
        long now=SystemClock.elapsedRealtime();
        while(!retries.isEmpty()&&now-retries.peekFirst()>80000) retries.removeFirst();
        if(!authorized()||retries.size()>=delays.length) {
            previous=null;connecting=false;message="蓝牙已断开，请靠近机身后再试。Wi-Fi 仍可独立传图。";
        } else {
            connecting=true;
            message="正在恢复蓝牙连接 "+(retries.size()+1)+"/"+delays.length;
            if(active) main.postDelayed(retry,delays[retries.size()]);
        }
        notifyUi();
    }

    private boolean read(BluetoothGatt g,UUID service,UUID value) {
        try {
            BluetoothGattService s=g.getService(service);
            BluetoothGattCharacteristic ch=s==null?null:s.getCharacteristic(value);
            return ch!=null && (ch.getProperties()&BluetoothGattCharacteristic.PROPERTY_READ)!=0 && g.readCharacteristic(ch);
        } catch(RuntimeException e) {return false;}
    }
    private final BluetoothGattCallback gattCallback=new BluetoothGattCallback() {
        @Override public void onConnectionStateChange(BluetoothGatt g,int status,int state) {
            main.post(()->{
                if(link!=g) return;
                if(status==BluetoothGatt.GATT_SUCCESS&&state==BluetoothProfile.STATE_CONNECTED) {
                    main.removeCallbacks(timeout);connecting=false;connected=true;
                    message="低功耗蓝牙已连接。原片传输和遥控请连接相机 Wi-Fi。";
                    try {
                        previous=new Nearby(g.getDevice(),name,0);
                        a.preferences.edit().putString("last-ble",g.getDevice().getAddress()).putString("ble-name",name).apply();
                        g.discoverServices();
                    } catch(SecurityException ignored) {}
                } else if(state==BluetoothProfile.STATE_DISCONNECTED || status!=BluetoothGatt.GATT_SUCCESS) {
                    ended("设备已断开，请检查机身配对状态");return;
                }
                notifyUi();
            });
        }
        @Override public void onServicesDiscovered(BluetoothGatt g,int status) {
            main.post(()->{
                if(link!=g||status!=BluetoothGatt.GATT_SUCCESS) return;
                if(!read(g,BATTERY,LEVEL)) read(g,INFO,MODEL);
            });
        }
        @Override public void onCharacteristicRead(BluetoothGatt g,BluetoothGattCharacteristic ch,int status) {
            update(g,ch.getUuid(),ch.getValue(),status);
        }
        @Override public void onCharacteristicRead(BluetoothGatt g,BluetoothGattCharacteristic ch,byte[] bytes,int status) {
            update(g,ch.getUuid(),bytes,status);
        }
        private void update(BluetoothGatt g,UUID type,byte[] data,int status) {
            main.post(()->{
                if(link!=g) return;
                if(status==BluetoothGatt.GATT_SUCCESS&&data!=null&&data.length!=0) {
                    if(type.equals(LEVEL)&&(data[0]&255)<=100) battery=data[0]&255;
                    if(type.equals(MODEL)) {
                        String title=new String(data,java.nio.charset.StandardCharsets.UTF_8).replace("\0","").trim();
                        if(!title.isEmpty()&&title.length()<60) name=title;
                    }
                }
                if(type.equals(LEVEL)) read(g,INFO,MODEL);
                notifyUi();
            });
        }
    };
}

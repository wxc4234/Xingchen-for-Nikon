package com.wxc.xingchen;

import android.Manifest;
import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.net.wifi.WifiManager;
import android.net.wifi.WifiNetworkSpecifier;
import android.os.Build;
import android.os.Handler;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

// 只把相机套接字交给 Android 返回的专用网络，不重定向应用或手机的其他流量。
final class CameraHotspot {
    static final class Profile {
        final String ssid, password, address;
        Profile(String ssid, String password, String address) {
            this.ssid=ssid;
            this.password=password;
            this.address=address;
        }
        String validation() {
            if(ssid.trim().isEmpty() || ssid.getBytes(StandardCharsets.UTF_8).length>32 ||
                ssid.chars().anyMatch(Character::isISOControl)) return "请核对机身显示的网络名称（SSID）";
            if(!password.matches("[ -~]{8,63}")) return "密码应为 8 至 63 个英文字符、数字或符号";
            try { CameraLink.privateIp(address); }
            catch(Exception e) { return "请核对相机的局域网 IPv4 地址"; }
            return null;
        }
    }

    // 使用 Android Keystore 的不可导出密钥，偏好文件只保存带完整性校验的密文。
    static final class Vault {
        private final SharedPreferences prefs;
        private final String alias;
        Vault(Context context, String name) {
            prefs=context.getSharedPreferences(name,Context.MODE_PRIVATE);
            alias=context.getPackageName()+"."+name;
        }
        private SecretKey key(boolean create) throws Exception {
            KeyStore store=KeyStore.getInstance("AndroidKeyStore");
            store.load(null);
            SecretKey key=(SecretKey)store.getKey(alias,null);
            if(key!=null || !create) return key;
            KeyGenerator generator=KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES,"AndroidKeyStore");
            generator.init(new KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT|KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build());
            return generator.generateKey();
        }
        boolean save(Profile value) {
            if(value.validation()!=null) return false;
            try {
                Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(Cipher.ENCRYPT_MODE,key(true));
                String text=value.ssid+"\n"+value.password+"\n"+value.address;
                byte[] sealed=cipher.doFinal(text.getBytes(StandardCharsets.UTF_8));
                prefs.edit().putString("iv",Base64.encodeToString(cipher.getIV(),Base64.NO_WRAP))
                    .putString("sealed",Base64.encodeToString(sealed,Base64.NO_WRAP)).apply();
                return true;
            } catch(Exception ignored) { return false; }
        }
        Profile read() {
            try {
                String sealed=prefs.getString("sealed",null), iv=prefs.getString("iv",null);
                if(sealed==null || iv==null) return null;
                Cipher cipher=Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(Cipher.DECRYPT_MODE,key(false),new GCMParameterSpec(128,Base64.decode(iv,Base64.NO_WRAP)));
                String[] parts=new String(cipher.doFinal(Base64.decode(sealed,Base64.NO_WRAP)),StandardCharsets.UTF_8).split("\n",-1);
                if(parts.length!=3) return null;
                Profile value=new Profile(parts[0],parts[1],parts[2]);
                return value.validation()==null?value:null;
            } catch(Exception ignored) { return null; }
        }
        void clear() {
            prefs.edit().clear().apply();
            try {
                KeyStore store=KeyStore.getInstance("AndroidKeyStore");
                store.load(null);
                store.deleteEntry(alias);
            } catch(Exception ignored) { /* 偏好中的密文已清除。 */ }
        }
    }

    interface Events {
        void ready();
        void lost();
        void failed(String message);
    }

    private final Context context;
    private final Handler main;
    private final ConnectivityManager manager;
    private final Events events;
    private ConnectivityManager.NetworkCallback callback;
    private Network available;

    CameraHotspot(Context context, Handler main, Events events) {
        this.context=context;
        this.main=main;
        this.events=events;
        manager=context.getSystemService(ConnectivityManager.class);
    }

    static String[] permissions() {
        if(Build.VERSION.SDK_INT>=33) return new String[]{Manifest.permission.NEARBY_WIFI_DEVICES};
        return new String[]{Manifest.permission.ACCESS_COARSE_LOCATION,Manifest.permission.ACCESS_FINE_LOCATION};
    }

    boolean authorized() {
        for(String name:permissions()) if(context.checkSelfPermission(name)!=PackageManager.PERMISSION_GRANTED) return false;
        return true;
    }

    static NetworkRequest request(Profile profile) {
        WifiNetworkSpecifier specifier=new WifiNetworkSpecifier.Builder().setSsid(profile.ssid)
            .setWpa2Passphrase(profile.password).build();
        return new NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(specifier).build();
    }

    boolean enabled() {
        WifiManager wifi=context.getApplicationContext().getSystemService(WifiManager.class);
        return wifi!=null && wifi.isWifiEnabled();
    }
    Network network() { return available; }
    boolean pending() { return callback!=null && available==null; }

    void join(Profile profile) {
        if(callback!=null) return;
        if(!authorized()) { events.failed("请允许星辰连接附近的 Wi-Fi 设备，或使用当前 Wi-Fi。"); return; }
        if(manager==null || !enabled()) { events.failed("请打开手机 Wi-Fi 后再连接。"); return; }
        if(Build.VERSION.SDK_INT<33) {
            android.location.LocationManager location=context.getSystemService(android.location.LocationManager.class);
            if(location==null || !location.isLocationEnabled()) {
                events.failed("此 Android 版本需要打开定位服务才能申请连接附近设备。也可直接使用当前 Wi-Fi。");
                return;
            }
        }
        callback=new ConnectivityManager.NetworkCallback() {
            @Override public void onAvailable(Network network) {
                if(callback!=this || available!=null) return;
                available=network;
                events.ready();
            }
            @Override public void onLost(Network network) {
                if(callback!=this || !network.equals(available)) return;
                release();
                events.lost();
            }
            @Override public void onUnavailable() {
                if(callback!=this) return;
                callback=null;
                available=null;
                events.failed("未加入相机热点。请半按快门唤醒相机，核对密码并在系统提示中允许连接。");
            }
        };
        try {
            manager.requestNetwork(request(profile),callback,main,120_000);
        } catch(RuntimeException ignored) {
            release();
            events.failed("系统未能申请此热点。请检查 Wi-Fi 权限，或使用当前 Wi-Fi。");
        }
    }

    void release() {
        ConnectivityManager.NetworkCallback old=callback;
        callback=null;
        available=null;
        if(old!=null) {
            try { manager.unregisterNetworkCallback(old); }
            catch(RuntimeException ignored) { /* 系统可能已取消该请求。 */ }
        }
    }
}

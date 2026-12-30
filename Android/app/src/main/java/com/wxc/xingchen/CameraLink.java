package com.wxc.xingchen;

import android.content.Context;
import android.graphics.*;
import android.net.*;
import android.os.SystemClock;
import android.view.WindowManager;
import org.json.*;
import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.*;
import javax.net.SocketFactory;

final class CameraLink {
    static final String[] FORMATS={"全部","仅 RAW","JPEG / HEIF","视频"};
    private final MainActivity a;
    private final ExecutorService wire=Executors.newSingleThreadExecutor();
    final BluetoothLink ble;
    private final CardPictures pictures=new CardPictures();
    private volatile int inspection,tiles;
    private String routerAddress;
    private boolean router,smart,tryHotspot;
    private long startedAt,connectedAt;
    String timing="";
    private final CameraHotspot hot;
    private final CameraHotspot.Vault vault;
    private CameraHotspot.Profile saved,desired;
    private boolean remember,awaitingPermission,waitingNetwork,opening;
    private long waitingUntil;
    private volatile Ptp ptp;
    private volatile int epoch;
    volatile boolean online,connecting,demo,paused,live,working,automatic;
    boolean loading,shooting,changing;
    int format;
    private int demoFormat;
    int receiverFormat() {return demo?demoFormat:format;}
    String error="";
    private String identity="Nikon Z50II";
    private int destination;
    private final List<Integer> remaining=new ArrayList<>();
    private final Set<Integer> known=new HashSet<>();
    private final Map<Integer,Integer> pendingSizes=new HashMap<>();
    private int receiverSession;
    final List<Ptp.Photo> photos=new ArrayList<>();
    final List<Ptp.Property> properties=new ArrayList<>();
    final List<Job> jobs=new ArrayList<>();
    private final Map<Integer,Ptp.Property> sampleProps=new LinkedHashMap<>();
    private int demoNumber=4;
    private Bitmap scene;
    Runnable queueChange;
    Consumer<Job> queueTick;
    private boolean polling;
    private boolean baseline;
    private boolean refreshAfterQueue;
    private boolean propsAfterQueue;
    private boolean checking;
    private final Deque<Long> retries=new ArrayDeque<>();
    private String address;
    private Recovery recovery;
    private final Set<Integer> events=new LinkedHashSet<>();
    private final Runnable reconnect=this::tryAgain;
    private final Runnable heartbeat=this::probe;
    private final Runnable arrival=this::eventPhotos;
    private final android.util.LruCache<String,byte[]> previews=new android.util.LruCache<String,byte[]>(12*Ptp.MIB) {
        @Override protected int sizeOf(String key,byte[] value) {return Math.max(1,value.length);}
    };
    private volatile int liveToken;
    private volatile int focusSequence;
    private Ptp.LiveArea liveArea;
    private volatile boolean foreground=true;
    private final Runnable poll=()->poll(false);
    private final Runnable liveNext=this::liveTick;
    private static final class Recovery {
        final String serial,model;
        final boolean watch,continueQueue;
        final Set<Integer> previous;
        Recovery(Ptp.Device device,boolean watch,boolean resume,Set<Integer> known) {
            serial=device.identity();model=device.model;this.watch=watch;continueQueue=resume;
            previous=new HashSet<>(known);
        }
    }
    static final class Job {
        final Ptp.Photo photo;
        volatile long bytes;
        String status="等待中";
        volatile boolean finished;
        boolean failed,active;
        volatile String rate="";
        Job(Ptp.Photo p) { photo=p; }
    }
    CameraLink(MainActivity activity) {
        a=activity;ble=new BluetoothLink(activity);
        vault=new CameraHotspot.Vault(activity,"camera-network");
        saved=vault.read();
        routerAddress=a.preferences.getString("router-ip",null);
        hot=new CameraHotspot(a,a.main,new CameraHotspot.Events() {
            @Override public void ready() { tryAgain(); }
            @Override public void lost() { wirelessLost(); }
            @Override public void failed(String message) { networkFailed(message); }
        });
        format=a.preferences.getInt("transfer-format",1);
        try {
            JSONArray list=new JSONArray(a.preferences.getString("queue","[]"));
            for(int i=0;i<list.length();i++) {
                JSONObject j=list.getJSONObject(i);
                Ptp.Photo p=new Ptp.Photo(j.getInt("id"),j.getString("name"),j.getString("date"),j.getLong("size"),j.getString("camera"));
                Job task=new Job(p);task.bytes=Ptp.verified(partial(p));task.status="已暂停";
                jobs.add(task);
            }
            paused=!jobs.isEmpty();
        } catch(JSONException ignored) {jobs.clear();}
    }
    private void saveQueue() {
        JSONArray records=new JSONArray();
        try {
            for(Job task:jobs) if(!task.finished && task.photo.sample<0) {
                Ptp.Photo p=task.photo;
                records.put(new JSONObject().put("id",p.id).put("name",p.name).put("date",p.date)
                    .put("size",p.length).put("camera",p.cameraKey));
            }
            a.preferences.edit().putString("queue",records.toString()).apply();
        } catch(JSONException ex) {a.toast("未能保存选片记录");}
    }
    boolean recovering() {return recovery!=null&&connecting;}
    private void post(int token,Runnable callback) {
        a.main.post(()->{ if(epoch==token&&!a.isDestroyed()) callback.run(); });
    }
    String model() {return online?identity:"Nikon Z50II";}
    String status() {
        if(connecting) return recovery==null?"●  连接中":"●  正在重连";
        if(demo) return "●  演示模式";
        if(online) return "●  Wi-Fi 已连接";
        if(ble.connected) return "●  蓝牙已连接";
        return "●  未连接";
    }
    String summary() {
        if(connecting||recovery!=null) return error;
        if(online) return (demo?"本地体验":router?"路由器 STA":"相机 Wi-Fi")+(automatic?"  ·  边拍边传":"");
        if(ble.connected) return ble.name+(ble.battery>=0?"  ·  "+ble.battery+"%":"");
        return routerAddress!=null&&saved!=null?"已记住 STA 和相机热点":routerAddress!=null?"已记住路由器连接":saved!=null?"已记住相机 Wi-Fi":"Wi-Fi   ·   蓝牙";
    }
    boolean supports(int op) {return demo || (online&&ptp!=null&&ptp.device!=null&&ptp.device.has(op));}
    boolean canLive() {return supports(0x9201)&&supports(0x9202)&&supports(0x9203);}
    boolean more() {return !remaining.isEmpty();}
    int waiting() { int count=0; for(Job j:jobs) if(!j.finished) count++; return count; }

    static InetAddress privateIp(String host) throws IOException {
        if(!host.matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}")) throw new IOException("请填写相机屏幕显示的局域网 IPv4 地址");
        byte[] octets=new byte[4];
        String[] parts=host.split("\\.");
        for(int i=0;i<4;i++) {
            int n=Integer.parseInt(parts[i]);
            if(n>255) throw new IOException("地址超出范围");
            octets[i]=(byte)n;
        }
        InetAddress address=InetAddress.getByAddress(octets);
        if(!address.isSiteLocalAddress()&&!address.isLinkLocalAddress()) throw new IOException("请填写相机的局域网地址");
        return address;
    }
    private SocketFactory wifi(InetAddress address) throws IOException {
        ConnectivityManager manager=(ConnectivityManager)a.getSystemService(Context.CONNECTIVITY_SERVICE);
        Network candidate=null;
        for(Network network:manager.getAllNetworks()) {
            NetworkCapabilities caps=manager.getNetworkCapabilities(network);
            if(caps==null || !caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) continue;
            candidate=network;
            LinkProperties link=manager.getLinkProperties(network);
            if(link!=null) for(RouteInfo route:link.getRoutes()) if(!route.isDefaultRoute()&&route.matches(address))
                return network.getSocketFactory();
        }
        if(candidate==null) throw new IOException("请先在系统设置里加入相机 Wi-Fi，提示无互联网时选择保持连接");
        return candidate.getSocketFactory();
    }
    boolean canRestore() { return recovery!=null&&!connecting; }
    String savedName() { return saved==null?null:saved.ssid; }
    String savedAddress() { return saved==null?"192.168.1.1":saved.address; }
    boolean waitingForWiFi() { return connecting && waitingNetwork; }
    String routerAddress() { return routerAddress; }
    boolean hasQuickConnect() {return saved!=null || routerAddress!=null;}
    private String bodyMark(Ptp.Device device) {
        return device.identity().isEmpty()?"":Library.key(device.model+"|"+device.identity());
    }
    private boolean sameCamera() {
        String ap=a.preferences.getString("ap-body","");
        return !ap.isEmpty()&&ap.equals(a.preferences.getString("sta-body",""));
    }
    private boolean localRoute(String endpoint) {
        try {
            InetAddress host=privateIp(endpoint);
            ConnectivityManager cm=(ConnectivityManager)a.getSystemService(Context.CONNECTIVITY_SERVICE);
            for(Network n:cm.getAllNetworks()) {
                NetworkCapabilities caps=cm.getNetworkCapabilities(n);
                if(caps==null||!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)||!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) continue;
                LinkProperties link=cm.getLinkProperties(n);
                if(link!=null) for(RouteInfo route:link.getRoutes()) if(!route.isDefaultRoute()&&route.matches(host)) return true;
            }
        } catch(Exception ignored) {}
        return false;
    }
    void forgetRouter() {
        if(connecting||online) return;
        routerAddress=null;router=false;recovery=null;
        a.preferences.edit().remove("sta-body").remove("router-ip").remove("router-preferred").apply();
        a.refreshCamera();
    }
    void quick(int target) {
        if(connecting||online) return;
        if(canRestore()) {retryAfterWake();return;}
        boolean both=routerAddress!=null&&saved!=null&&sameCamera();
        if(routerAddress!=null&&(saved==null||(both?localRoute(routerAddress):a.preferences.getBoolean("router-preferred",false)))) {
            connectCurrent(routerAddress,target,true,true);
        } else if(saved!=null) join(saved,true,target,true);
    }
    void autoConnect() {
        if(a.preferences.getBoolean("connect-on-open",false)&&hasQuickConnect()&&a.tab==0) quick(0);
    }
    boolean canRememberReceiver() {return online&&!demo&&ptp!=null&&ptp.device!=null&&!bodyMark(ptp.device).isEmpty();}
    boolean rememberReceiver() {
        return canRememberReceiver()&&bodyMark(ptp.device).equals(a.preferences.getString("auto-camera",""));
    }
    void rememberReceiver(boolean enabled) {
        if(!canRememberReceiver()) return;
        if(enabled) a.preferences.edit().putString("auto-camera",bodyMark(ptp.device)).apply();
        else a.preferences.edit().remove("auto-camera").apply();
    }
    void forgetNetwork() {
        if(connecting||online) return;
        vault.clear();saved=null;desired=null;recovery=null;error="";
        a.preferences.edit().remove("ap-body").apply();
        a.refreshCamera();
    }

    void connect(String address,int target) {connectCurrent(address,target,false,false);}
    void connectRouter(String address,int target) {connectCurrent(address,target,true,false);}
    private void connectCurrent(String address,int target,boolean sta,boolean quick) {
        if(connecting||online) return;
        router=sta;smart=quick;tryHotspot=sta&&quick&&saved!=null&&sameCamera();
        hot.release();
        desired=null;
        recovery=null;
        destination=target;
        this.address=address.trim();
        retries.clear();
        beginConnection();
    }

    void useSaved(int target) {
        if(saved!=null) join(saved,true,target);
    }

    void join(CameraHotspot.Profile profile,boolean remember,int target) {join(profile,remember,target,false);}
    private void join(CameraHotspot.Profile profile,boolean remember,int target,boolean quick) {
        if(connecting||online) return;
        router=false;smart=quick;tryHotspot=false;
        String issue=profile.validation();
        if(issue!=null) {a.toast(issue);return;}
        hot.release();
        recovery=null;
        desired=profile;
        this.remember=remember;
        destination=target;
        address=profile.address;
        retries.clear();
        beginConnection();
    }

    private void beginConnection() {
        startedAt=SystemClock.elapsedRealtime();
        timing="";
        connecting=true;
        waitingNetwork=true;
        waitingUntil=SystemClock.elapsedRealtime()+120_000;
        keepAwake();
        if(desired!=null&&!hot.authorized()) {
            awaitingPermission=true;
            error="请允许访问附近的 Wi-Fi 设备";
            a.refreshCamera();
            a.requestPermissions(CameraHotspot.permissions(),MainActivity.WIFI);
            return;
        }
        tryAgain();
    }

    void permissionResult() {
        if(!awaitingPermission||!connecting) return;
        awaitingPermission=false;
        if(!hot.authorized()) {
            networkFailed("没有获得连接附近 Wi-Fi 设备的权限。可以手动加入相机热点，再使用当前 Wi-Fi。");
            return;
        }
        tryAgain();
    }

    private void networkFailed(String reason) {
        if(!connecting) return;
        a.main.removeCallbacks(reconnect);
        hot.release();
        connecting=waitingNetwork=awaitingPermission=false;
        keepAwake();
        error=reason+(recovery!=null?" 已保留传输进度。":"");
        if(recovery==null) desired=null;
        notifyQueue();a.refreshCamera();
        if(a.editor==null&&!a.busy&&foreground) a.devices.connectionFailure(error);
        else a.toast(error);
    }

    void retryAfterWake() {
        if(online||opening||awaitingPermission||(!waitingForWiFi()&&!canRestore())) return;
        a.main.removeCallbacks(reconnect);
        hot.release();
        retries.clear();
        beginConnection();
    }

    private void wirelessLost() {
        if(desired==null) return;
        if(online||opening) lost("相机热点已断开，请半按快门唤醒相机。");
        else if(connecting) networkFailed("相机热点已断开，请唤醒相机后重试。");
    }

    private void tryAgain() {
        if(!connecting||!foreground||opening||ptp!=null||awaitingPermission||a.isDestroyed()) return;
        a.main.removeCallbacks(reconnect);
        if(SystemClock.elapsedRealtime()>=waitingUntil) {
            networkFailed("未等到相机热点。请半按快门唤醒机身后重试。");
            return;
        }
        if(recovery!=null&&!hot.enabled()) {
            if(!waitingNetwork||!error.contains("手机 Wi-Fi")) {
                waitingNetwork=true;
                error="正在等待手机 Wi-Fi 恢复";
                a.refreshCamera();notifyQueue();
            }
            a.main.postDelayed(reconnect,1000);
            return;
        }
        if(desired!=null && hot.network()==null) {
            waitingNetwork=true;
            error="等待相机热点，请半按快门唤醒";
            a.refreshCamera();notifyQueue();
            if(!hot.pending()) hot.join(desired);
            return;
        }
        if(recovery!=null && desired==null) {
            // 手机可能仍在切换 Wi-Fi。等到局域网可用后再计算 PTP 重试次数。
            try { wifi(privateIp(address)); }
            catch(Exception ignored) {
                if(!waitingNetwork) {
                    waitingNetwork=true;
                    error="等待 Wi-Fi，请半按快门唤醒";
                    a.refreshCamera();notifyQueue();
                }
                a.main.postDelayed(reconnect,1000);
                return;
            }
        }
        if(recovery!=null) retries.addLast(SystemClock.elapsedRealtime());
        waitingNetwork=false;
        open();
    }

    private void open() {
        int token=++epoch;
        connecting=true;
        opening=true;
        error=recovery==null?"正在确认机身":"正在重连原相机";
        final Network chosen=hot.network();
        final boolean scoped=desired!=null;
        a.refreshCamera();
        String id=a.preferences.getString("guid",null);
        if(id==null) {id=UUID.randomUUID().toString();a.preferences.edit().putString("guid",id).apply();}
        UUID guid=UUID.fromString(id);
        String hostAddress=address;
        wire.execute(()->{
            try {
                InetAddress host=privateIp(hostAddress);
                if(scoped&&chosen==null) throw new IOException("请重新加入相机热点");
                SocketFactory factory=scoped?chosen.getSocketFactory():wifi(host);
                Ptp p=new Ptp(factory,new InetSocketAddress(host,Ptp.PORT),guid);
                if(epoch!=token) {p.close();return;}
                ptp=p;
                if(epoch!=token) {p.close();return;}
                Ptp.Device device=p.open(()->post(token,()->lost("相机连接已断开，请检查 Wi-Fi")),
                    handle->post(token,()->event(handle)));
                if(epoch!=token) {p.close();return;}
                post(token,()->{
                    if(recovery!=null&&(!device.identity().equals(recovery.serial)||!device.model.equals(recovery.model))) {
                        p.close();recovery=null;
                        lost("这不是刚才的相机，已保留暂停的任务。请检查 Wi-Fi。");
                        return;
                    }
                    String body=bodyMark(device);
                    String expected=a.preferences.getString(router?"sta-body":"ap-body","");
                    if(smart&&recovery==null&&!expected.isEmpty()&&!body.equals(expected)) {
                        p.close();lost("这台相机已更换，请在连接设置中重新确认机身。");return;
                    }
                    if(desired!=null&&remember&&desired!=saved) {
                        if(vault.save(desired)) saved=desired;
                        else a.toast("已连接，但无法安全保存热点密码");
                    }
                    if(router) {
                        routerAddress=hostAddress;
                        a.preferences.edit().putString("router-ip",hostAddress).putString("sta-body",body)
                            .putBoolean("router-preferred",true).apply();
                    } else if(desired!=null&&desired==saved&&remember) {
                        a.preferences.edit().putString("ap-body",body).putBoolean("router-preferred",false).apply();
                    }
                    tryHotspot=false;
                    identity=displayName(device.model);
                    a.preferences.edit().putString("camera-ip",hostAddress).apply();
                    connected(false);
                });
            } catch(Exception ex) {
                post(token,()->{
                    if(tryHotspot&&smart&&router&&recovery==null&&sameCamera()&&saved!=null&&
                        (ex instanceof SocketTimeoutException||ex instanceof ConnectException||ex instanceof NoRouteToHostException)) {
                        resetSession(true);join(saved,true,destination,true);return;
                    }
                    lost(message(ex));
                });
            }
        });
    }

    private String displayName(String model) {
        if(model.toLowerCase(Locale.ROOT).replaceAll("[^0-9a-z]","").matches(".*z50(ii|2)")) return "Nikon Z50II";
        return model.replaceFirst("(?i)^nikon ","Nikon ");
    }
    private String message(Exception e) {
        if(e instanceof SocketTimeoutException || e instanceof ConnectException || e instanceof NoRouteToHostException)
            return "相机未响应。请确认手机已加入相机 Wi-Fi，核对机身 IP，并关闭其他图传应用。";
        if(e instanceof EOFException||e instanceof SocketException) return "连接中断，请检查相机是否休眠或已被其他软件占用";
        return MainActivity.explain(e);
    }
    private void lost(String reason) {
        Recovery saved=recovery;
        Ptp p=ptp;
        if(online&&!demo&&p!=null&&p.device!=null&&!p.device.identity().isEmpty()) {
            saved=new Recovery(p.device,automatic&&baseline,!paused,known);
        }
        if(p!=null) p.close();
        boolean wasOnline=online;
        resetSession(saved==null);
        if(saved!=null) {
            recovery=saved;
            if(wasOnline) waitingUntil=SystemClock.elapsedRealtime()+120_000;
            scheduleRetry();
        } else {
            error=reason;
            if(a.editor==null&&!a.busy&&foreground) a.devices.connectionFailure(reason);
            else a.toast(reason);
        }
    }
    private void scheduleRetry() {
        a.main.removeCallbacks(reconnect);
        connecting=true;
        long now=SystemClock.elapsedRealtime();
        while(!retries.isEmpty()&&now-retries.peekFirst()>100_000) retries.removeFirst();
        long[] delays=router?new long[]{600,1600,3500,7000,10000,15000,20000,25000,30000}:new long[]{600,1600,3500,7000};
        if(retries.size()>=delays.length) {
            networkFailed("暂时连不上原相机，请唤醒机身并检查 Wi-Fi。");
            return;
        } else {
            keepAwake();
            error=foreground?"正在重连 "+(retries.size()+1)+"/"+delays.length:"回到前台后自动重连";
            if(foreground) a.main.postDelayed(reconnect,delays[retries.size()]);
        }
        notifyQueue();a.refreshCamera();
    }
    private void nextProbe() {
        a.main.removeCallbacks(heartbeat);
        if(foreground&&online&&!demo) a.main.postDelayed(heartbeat,5000);
    }
    private void probe() {
        if(!foreground||!online||demo) return;
        if(working||checking||polling||loading||live||changing||!supports(0x1004)) {nextProbe();return;}
        int token=epoch;Ptp p=ptp;checking=true;
        wire.execute(()->{
            try {p.call(0x1004);}
            catch(IOException ex) {if(!p.alive()){post(token,()->lost(message(ex)));return;}}
            post(token,()->{checking=false;nextProbe();});
        });
    }
    private void failure(Exception ex) {
        if(!demo && (ptp==null||!ptp.alive())) lost(message(ex));
        else {error=message(ex);a.toast(error);a.refreshCamera();}
    }

    void demo(int target) {
        if(connecting||online) return;
        recovery=null;desired=null;hot.release();
        destination=target;epoch++;identity="Nikon Z50II";
        demoFormat=0;
        sampleProps.clear();
        sample(0x5007,280,180,200,280,350,400,560,800,1100,1600);
        sample(0x500d,40,5,10,20,40,80,167,333,1000,10000);
        sample(0x500f,100,0,100,200,400,800,1600,3200,6400,12800);
        sample(0x5010,0,-2000,-1000,-667,-333,0,333,667,1000,2000);
        sample(0x5005,2,2,4,5,6,7,0x8010,0x8011);
        sample(0x500e,1,1,2,3,4);
        sample(0x500a,0x8010,1,0x8010,0x8011);
        sample(0x500b,3,1,2,3,4);
        sample(0x5001,96);
        properties.clear();properties.addAll(sampleProps.values());
        photos.clear();
        for(int i=0;i<4;i++) {
            long bytes=0;
            try(InputStream input=a.getAssets().open(Shot.SAMPLES[i])) { bytes=input.available(); }catch(IOException ignored){}
            Ptp.Photo p=new Ptp.Photo(i+1,Shot.LABELS[i]+".jpg","演示",bytes,"demo");
            p.sample=i;photos.add(p);
        }
        connected(true);
    }
    private void sample(int id,long current,long... values) {
        List<Long> options=new ArrayList<>();
        for(long v:values) options.add(v);
        sampleProps.put(id,new Ptp.Property(id,4,current,true,options));
    }
    private void connected(boolean local) {
        Recovery plan=recovery;
        recovery=null;
        demo=local;online=true;connecting=false;opening=false;waitingNetwork=false;error="";
        automatic=plan!=null&&plan.watch;
        keepAwake();
        if(plan!=null) {known.addAll(plan.previous);baseline=plan.watch;}
        paused=waiting()>0&&(plan==null||!plan.continueQueue);
        if(!paused) {
            for(Job j:jobs) if(!j.failed&&!j.finished) j.status="等待中";
            pump();
        }
        if(!demo) {
            connectedAt=SystemClock.elapsedRealtime();
            timing=String.format(Locale.CHINA,"连接 %.1f 秒",Math.max(0,connectedAt-startedAt)/1000.0);
            nextProbe();refresh();deferSettings(epoch);
            if(automatic) schedule();
            else if(plan==null&&rememberReceiver()) automatic(true,format);
        }
        if(plan==null) a.show(destination);else a.refreshCamera();
        a.toast(local?"演示模式已开启，不操作真实相机":plan==null?"已连接 "+identity:"已重新连接原相机");
    }

    private void deferSettings(int token) {
        if(token!=epoch||!online||demo) return;
        if(loading&&photos.size()<3&&SystemClock.elapsedRealtime()-connectedAt<2000) {
            a.main.postDelayed(()->deferSettings(token),70);
        } else refreshProps();
    }
    void disconnect() { resetSession(true); }
    private void resetSession(boolean releaseNetwork) {
        ++epoch;++liveToken;++inspection;++tiles;
        liveArea=null;
        wire.execute(pictures::reset);
        if(releaseNetwork) { hot.release();desired=null;router=smart=tryHotspot=false; }
        awaitingPermission=waitingNetwork=opening=false;
        recovery=null;
        a.main.removeCallbacks(reconnect);a.main.removeCallbacks(heartbeat);a.main.removeCallbacks(arrival);
        a.main.removeCallbacks(poll);a.main.removeCallbacks(liveNext);
        boolean stopLive=live;
        live=automatic=polling=online=connecting=demo=shooting=changing=loading=working=false;
        scene=null;paused=true;error="";known.clear();remaining.clear();photos.clear();properties.clear();
        baseline=refreshAfterQueue=propsAfterQueue=checking=false;
        events.clear();pendingSizes.clear();receiverSession++;
        for(Job j:jobs) if(!j.finished&&!j.failed) {j.active=false;j.status="已暂停";j.rate="";}
        keepAwake();
        Ptp p=ptp;ptp=null;
        if(p!=null) {
            if(p.device==null||!p.alive()) p.close();
            else {
                wire.execute(()->{
                    try { if(stopLive) p.call(0x9202); } catch(IOException ignored) {}
                    p.end();
                });
                a.main.postDelayed(p::close,1500);
            }
        }
        if(a.devices!=null) a.devices.reset();
        if(!a.isDestroyed()) a.refreshCamera();
        notifyQueue();
    }
    void background() {
        foreground=false;
        ble.foreground(false);
        a.main.removeCallbacks(reconnect);a.main.removeCallbacks(heartbeat);a.main.removeCallbacks(arrival);
        if(a.devices!=null) a.devices.cancelTimer();
        a.main.removeCallbacks(poll);
        if(live) stopLive();
        keepAwake();
    }
    void resume() {
        foreground=true;
        ble.foreground(true);
        if(connecting&&ptp==null&&!opening) {
            keepAwake();
            if(!hot.pending()&&!awaitingPermission) tryAgain();
            return;
        }
        pump();keepAwake();
        if(online&&!demo) probe();
        if(automatic) schedule();
    }
    private void keepAwake() {
        if(foreground&&(working||connecting||(!demo&&(live||automatic)))) a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        else a.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }
    void close() {
        disconnect();ble.disconnect();wire.shutdown();
    }

    void refresh() {
        if(!online||demo||loading) { if(demo) a.refreshCamera();return; }
        if(working||!foreground) {refreshAfterQueue=true;return;}
        refreshAfterQueue=false;
        loading=true;error="";
        int token=epoch;Ptp p=ptp;
        wire.execute(()->{
            try {
                List<Integer> ids=p.handles();
                post(token,()->{
                    if(!automatic) {known.clear();known.addAll(ids);baseline=true;}
                    remaining.clear();remaining.addAll(ids);
                    photos.clear();loading=false;
                    morePhotos();
                });
            } catch(Exception ex) {post(token,()->{loading=false;failure(ex);});}
        });
    }

    void morePhotos() {
        if(!online||demo||loading) return;
        if(remaining.isEmpty()) {a.refreshCamera();return;}
        List<Integer> page=new ArrayList<>(remaining.subList(0,Math.min(remaining.size(),32)));
        loading=true;
        fetch(page,false);
    }
    private void fetch(List<Integer> page,boolean incoming) {
        fetchPage(page,incoming,0,epoch,receiverSession);
    }
    private void fetchPage(List<Integer> page,boolean incoming,int at,int token,int receiver) {
        if(epoch!=token||demo||!online || (incoming && receiver!=receiverSession)) return;
        if(at>=page.size()) {
            if(incoming) {polling=false;schedule();}
            else {
                loading=false;
                if(photos.isEmpty()&&!remaining.isEmpty()) morePhotos();
            }
            if(a.tab==1) a.refreshCamera();
            return;
        }
        if(working||!foreground) {
            // 不在原片队列里塞入整页缩略图事务。恢复后继续缺少的部分。
            if(!foreground) {
                if(incoming) {polling=false;events.addAll(page.subList(at,page.size()));}
                else {loading=false;refreshAfterQueue=true;}
            } else a.main.postDelayed(()->fetchPage(page,incoming,at,token,receiver),350);
            return;
        }
        Ptp p=ptp;
        wire.execute(()->{
            if(token!=epoch) return;
            try {
                List<Ptp.Photo> batch=new ArrayList<>();
                List<Integer> finished=new ArrayList<>();
                List<Ptp.Photo> writing=new ArrayList<>();
                int stop=Math.min(at+(incoming||at==0?1:3),page.size());
                for(int i=at;i<stop&&!working&&foreground;i++) {
                    if(token!=epoch) return;
                    int id=page.get(i);
                    try {
                        Ptp.Photo photo=p.photo(id,incoming);
                        if(photo!=null) {
                            // 新增文件事件可能在写卡完成前到达。长度未知时跳过本轮，不能计入 known。
                            if(incoming && photo.waitingForSize()) {writing.add(photo);continue;}
                            boolean reusable=!photo.date.isEmpty()&&!p.device.identity().isEmpty();
                            if(reusable) photo.thumb=previews.get(photo.key);
                            if(!working&&photo.thumb==null) {
                                try {
                                    byte[] preview=p.thumbnail(id);
                                    if(preview.length>0) {
                                        Bitmap small=Engine.bitmap(null,preview,600);
                                        ByteArrayOutputStream sink=new ByteArrayOutputStream();
                                        small.compress(Bitmap.CompressFormat.JPEG,90,sink);
                                        small.recycle();photo.thumb=sink.toByteArray();
                                        if(reusable) previews.put(photo.key,photo.thumb);
                                    }
                                } catch(IOException ex) {if(!p.alive()) throw ex;}
                            }
                            batch.add(photo);
                        }
                        finished.add(id);
                    } catch(Ptp.Reply ex) {
                        if(ex.code!=0x2009 && !(incoming && ex.code==0x2019)) throw ex;
                        if(!incoming) finished.add(id);
                    }
                }
                post(token,()->{
                    if(incoming) {
                        if(receiver!=receiverSession) return;
                        for(Ptp.Photo item:writing) {
                            if(pendingSizes.merge(item.id,1,Integer::sum)<12) continue;
                            finished.add(item.id);
                            if(automatic && item.receives(format)) a.toast(item.name+" 尚无有效长度，请写卡完成后在相机相册重试");
                        }
                        for(int id:finished) pendingSizes.remove(id);
                        known.addAll(finished);
                        for(Ptp.Photo item:batch) {
                            photos.removeIf(v->v.id==item.id);photos.add(0,item);
                            if(automatic&&item.receives(format)) add(Collections.singletonList(item));
                        }
                    } else {
                        remaining.removeAll(finished);
                        for(Ptp.Photo photo:batch) if(photos.stream().noneMatch(v->v.id==photo.id)) photos.add(photo);
                    }
                    if(!incoming&&photos.size()<=batch.size()&&!batch.isEmpty()&&batch.get(0).thumb!=null&&!timing.contains("首图")) {
                        timing+=String.format(Locale.CHINA,"  ·  首图 %.1f 秒",(SystemClock.elapsedRealtime()-connectedAt)/1000.0);
                    }
                    if(!incoming) {
                        int until=photos.size()-100;
                        for(int i=Math.max(0,until-batch.size());i<until;i++) photos.get(i).thumb=null;
                    }
                    if(a.tab==1&&!batch.isEmpty()) a.refreshCamera();
                    int next=incoming?at+1:at+finished.size();
                    fetchPage(page,incoming,next,token,receiver);
                });
            } catch(Exception ex) {
                post(token,()->{
                    if(incoming && receiver!=receiverSession) return;
                    if(incoming) polling=false;else loading=false;
                    failure(ex);
                    if(automatic) schedule();
                });
            }
        });
    }
    void cancelInspection() {++inspection;}
    void cancelTiles() {++tiles;}
    void inspect(Ptp.Photo photo,boolean fine,Consumer<CardPictures.Detail> receive,Consumer<String> failed) {
        if(!online) {failed.accept("相机已断开");return;}
        int token=epoch,request=++inspection;
        ++tiles;
        Ptp p=ptp;
        BooleanSupplier canceled=()->epoch!=token||request!=inspection||!foreground;
        wire.execute(()->{
            if(canceled.getAsBoolean()) return;
            try {
                CardPictures.Detail detail;
                if (photo.movie) {
                    byte[] poster=photo.thumb==null?p.thumbnail(photo.id):photo.thumb;
                    detail=new CardPictures.Detail(Engine.bitmap(null,poster,720),"视频封面 · 传入后可回放",false);
                } else detail=pictures.read(a,p,photo,fine,canceled);
                post(token,()->{
                    if(request==inspection) receive.accept(detail);
                    else detail.image.recycle();
                });
            } catch(Exception|OutOfMemoryError ex) {
                post(token,()->{
                    if(p!=null&&!p.alive()) {lost("相机连接中断，正在恢复");return;}
                    if(request==inspection) failed.accept(ex instanceof Exception?message((Exception)ex):"可用内存不足，请稍后重试");
                });
            }
        });
    }
    void sharpen(Ptp.Photo photo,Consumer<byte[]> receive) {
        if(photo.movie||working||!foreground||!online||demo||ptp==null) return;
        int token=epoch,sequence=tiles;
        Ptp p=ptp;
        BooleanSupplier canceled=()->epoch!=token||sequence!=tiles||!foreground||working;
        wire.execute(()->{
            if(canceled.getAsBoolean()) return;
            try {
                byte[] tile=pictures.grid(p,photo,canceled);
                if(tile!=null) post(token,()->{if(sequence==tiles) receive.accept(tile);});
            } catch(Exception|OutOfMemoryError ex) {
                if(!p.alive()) post(token,()->lost("相机连接中断，正在恢复"));
            }
        });
    }

    private void event(int handle) {
        if(!automatic||handle==0||handle==-1||(baseline && known.contains(handle))||events.size()>=100) return;
        events.add(handle);a.main.removeCallbacks(arrival);
        a.main.postDelayed(arrival,200);
    }
    private void eventPhotos() {
        if(!online||!automatic||!foreground||events.isEmpty()) return;
        if(working||polling||!baseline) {a.main.postDelayed(arrival,600);return;}
        events.removeAll(known);
        if(events.isEmpty()) return;
        List<Integer> page=new ArrayList<>(events);events.clear();
        polling=true;fetch(page,true);
    }
    void automatic(boolean desired,int style) {
        if(!online) {a.toast("请先连接相机");return;}
        // 演示相机的格式只在本次会话内生效，避免覆盖实机的边拍边传设置。
        if(demo) demoFormat=style;
        else {
            format=style;
            a.preferences.edit().putInt("transfer-format",style).apply();
        }
        if(desired&&!automatic) baseline=false;
        if(desired!=automatic) {
            receiverSession++;
            polling=false;
            pendingSizes.clear();
        }
        automatic=desired;
        keepAwake();
        a.main.removeCallbacks(poll);
        if(!desired) {events.clear();a.main.removeCallbacks(arrival);}
        if(desired) {
            if(!demo&&!baseline) {
                int token=epoch, receiver=receiverSession;Ptp p=ptp;
                wire.execute(()->{
                    try {
                        List<Integer> ids=p.handles();
                        post(token,()->{
                            if(!automatic || receiver!=receiverSession) return;
                            known.clear();known.addAll(ids);
                            // 首次枚举期间收到的新增事件也属于本轮边拍边传。
                            known.removeAll(events);baseline=true;
                            eventPhotos();
                        });
                    } catch(Exception ex) {post(token,()->{
                        if(receiver==receiverSession) {automatic=false;keepAwake();failure(ex);}
                    });}
                });
            }
            schedule();
        }
        a.toast(!desired?"已关闭边拍边传":style==3?"只接收接下来新拍的视频":"只接收接下来新拍的照片");a.refreshCamera();
    }
    private void schedule() {
        a.main.removeCallbacks(poll);
        if(automatic&&online&&foreground&&!demo) a.main.postDelayed(poll,5000);
    }
    private void poll(boolean forced) {
        if(!online||demo||(!automatic&&!forced)||!foreground) return;
        if(polling||working||!baseline) {schedule();return;}
        polling=true;
        int token=epoch, receiver=receiverSession;Ptp p=ptp;
        wire.execute(()->{
            try {
                List<Integer> ids=p.handles();
                post(token,()->{
                    if(receiver!=receiverSession) return;
                    List<Integer> added=new ArrayList<>();
                    for(int id:ids) if(!known.contains(id)) added.add(id);
                    Set<Integer> present=new HashSet<>(ids);
                    known.retainAll(present);
                    pendingSizes.keySet().retainAll(present);
                    if(added.size()>100) {
                        automatic=false;polling=false;
                        a.toast("存储卡内容变化较大，请刷新相册后重新开启");return;
                    }
                    if(added.isEmpty()) {polling=false;schedule();}
                    else fetch(added,true);
                });
            }catch(Exception e) {post(token,()->{
                if(receiver==receiverSession) {polling=false;failure(e);schedule();}
            });}
        });
    }

    boolean imported(Ptp.Photo photo) {
        if(photo.sample<0&&(photo.date.isEmpty()||photo.cameraKey.contains("||"))) return false;
        if(photo.movie) return a.library.movies.imported(photo.key,photo.length);
        Shot previous=a.library.remote(photo.key);
        return previous!=null&&previous.file.isFile()&&previous.file.length()==photo.length;
    }
    void add(List<Ptp.Photo> selected) {
        for(Ptp.Photo photo:selected) {
            Job j=null;
            for(Job job:jobs) if(job.photo.key.equals(photo.key)) {j=job;break;}
            if(j==null) {j=new Job(photo);jobs.add(j);}
            if(j.active) continue;
            // 重复选片复用同一条记录。若之前的图库副本已删除，这次选择允许重新传入。
            j.failed=false;
            j.finished=imported(photo);
            j.bytes=j.finished?photo.length:Ptp.verified(partial(photo));
            j.status=j.finished?"图库已有":paused?"已暂停":"等待中";
        }
        if(waiting()==0) paused=false;
        saveQueue();notifyQueue();pump();
    }
    void pause() {
        paused=true;
        for(Job j:jobs) if(!j.finished&&!j.failed&&!j.active) j.status="已暂停";
        notifyQueue();
    }
    void resumeJobs() {
        if(!online) { a.toast("请先重新连接这台相机");return; }
        for(Job j:jobs) if(!j.finished) {j.failed=false;if(!j.active)j.status="等待中";}
        paused=false;notifyQueue();pump();
    }
    void clearFinished() { jobs.removeIf(j->j.finished);if(jobs.isEmpty()) paused=false;notifyQueue(); }
    private File partial(Ptp.Photo p) { return new File(a.library.inbox,Library.key(p.key)+".part"); }
    File captured(Ptp.Photo p) {return new File(a.getCacheDir(),Library.key(p.key)+".demo");}
    void discard(Job j) {
        if(j.active) return;
        jobs.remove(j);File file=partial(j.photo);
        file.delete();Ptp.checkpoint(file).delete();
        if(waiting()==0) paused=false;
        saveQueue();notifyQueue();
    }
    private void notifyQueue() {if(queueChange!=null) queueChange.run();}
    private void pump() {
        keepAwake();
        if(working||!online||!foreground) return;
        if(paused) {afterQueue();return;}
        for(Job job:jobs) if(!job.failed&&!job.finished&&!job.active) {
            if((job.photo.sample>=0)!=demo||(!demo&&!job.photo.cameraKey.startsWith(ptp.device.model+"|"+ptp.device.identity()+"|"))) {
                job.status="等待连接原来的相机";job.failed=true;notifyQueue();continue;
            }
            working=true;job.active=true;job.status="正在传输";job.rate="";keepAwake();notifyQueue();
            int token=epoch;Ptp p=ptp;
            wire.execute(()->transfer(job,token,p));
            return;
        }
        notifyQueue();
        afterQueue();
        if(a.tab==1||a.tab==3) a.refreshCamera();
    }
    private void afterQueue() {
        if(refreshAfterQueue) refresh();
        if(propsAfterQueue) refreshProps();
        if(!events.isEmpty()) {a.main.removeCallbacks(arrival);eventPhotos();}
    }
    private void transfer(Job job,int token,Ptp p) {
        Ptp.Photo photo=job.photo;
        File file=partial(photo);
        try {
            if(token!=epoch) return;
            if(imported(photo)) {file.delete();Ptp.checkpoint(file).delete();post(token,()->finished(job,true));return;}
            boolean ready;
            if(photo.sample>=0) {
                if(photo.id<=4) {
                    try(InputStream src=a.getAssets().open(Shot.SAMPLES[photo.sample]);
                        FileOutputStream out=new FileOutputStream(file)) { Library.copy(src,out,Library.MAX_BYTES); }
                } else {
                    File shot=captured(photo);
                    if(!shot.isFile()) throw new IOException("样片已过期，请再次拍摄");
                    try(InputStream in=new FileInputStream(shot);FileOutputStream out=new FileOutputStream(file)) {
                        Library.copy(in,out,Library.MAX_BYTES);
                    }
                }
                ready=true;
            } else {
                if (!photo.movie) pictures.reuse(photo,file);
                long[] timing={-1,0,0};
                ready=p.download(photo,file,bytes->{
                    job.bytes=bytes;
                    long now=SystemClock.elapsedRealtime();
                    if(timing[0]<0||bytes<timing[0]) {timing[0]=bytes;timing[1]=now;}
                    if(now-timing[2]<240&&bytes!=photo.length) return;
                    timing[2]=now;
                    if(now-timing[1]>300 && bytes>timing[0]) {
                        double rate=(bytes-timing[0])*1000.0/(now-timing[1]);
                        job.rate=rate>=1_000_000?String.format(Locale.US,"%.1f MB/s",rate/1e6):
                            String.format(Locale.US,"%.0f KB/s",rate/1000);
                    }
                    post(token,()->{if(queueTick!=null) queueTick.accept(job);});
                },()->paused||!foreground||epoch!=token);
            }
            if(token!=epoch) return;
            if(!ready) {
                post(token,()->{working=false;job.active=false;job.status="已暂停";notifyQueue();pump();});
                return;
            }
            if(file.length()!=photo.length) throw new IOException("文件长度与相机记录不符");
            boolean duplicate;
            if(photo.movie) {
                try {
                    duplicate=!a.library.movies.receiveDownload(file,photo.name,photo.key,()->paused||!foreground||epoch!=token);
                } catch(InterruptedIOException stopped) {
                    if(!paused && foreground && epoch==token) throw stopped;
                    post(token,()->{working=false;job.active=false;job.status="已暂停";notifyQueue();pump();});
                    return;
                }
            } else try(InputStream in=new FileInputStream(file)) {
                duplicate=!a.library.receivePhoto(in,photo.name,photo.sample,photo.key).saved;
            }
            file.delete();
            post(token,()->finished(job,duplicate));
        } catch(Exception | OutOfMemoryError e) {
            post(token,()->{
                if(p!=null&&!p.alive()) {
                    job.bytes=Ptp.verified(file);
                    lost("传输中断，重连后可从队列继续");return;
                }
                job.active=false;job.failed=true;job.status=MainActivity.explain(e);
                working=false;notifyQueue();
                pump();
            });
        }
    }
    private void finished(Job job,boolean duplicate) {
        working=false;job.finished=true;job.active=false;job.bytes=job.photo.length;
        job.status=duplicate?"图库已有":"已存入图库";
        a.devices.markImported(job.photo);
        saveQueue();notifyQueue();pump();
    }

    private List<Ptp.Property> readProps(Ptp p) throws IOException {
        List<Ptp.Property> values=new ArrayList<>();
        if(!p.device.has(0x1014)) return values;
        for(int code:Ptp.Property.ORDER) {
            if(code==0x500d && values.stream().anyMatch(v->v.id==0xd100&&v.writable)) continue;
            if(!p.device.props.contains(code)) continue;
            try {
                Ptp.Property value=p.read(code);
                if(code==0x500d) values.removeIf(v->v.id==0xd100);
                values.add(value);
            } catch(IOException ex) {if(!p.alive()) throw ex;}
        }
        return values;
    }
    void refreshProps() {
        if(demo||!online||changing) return;
        if(working||!foreground) {propsAfterQueue=true;return;}
        propsAfterQueue=false;
        int token=epoch; Ptp p=ptp;changing=true;
        wire.execute(()->{
            try {
                List<Ptp.Property> props=readProps(p);
                post(token,()->{changing=false;properties.clear();properties.addAll(props);a.refreshCamera();});
            } catch(Exception e) {post(token,()->{changing=false;failure(e);});}
        });
    }
    void apply(Ptp.Property item,long choice) {
        if(!online||changing||!item.writable||!item.values.contains(choice)||!supports(0x1016)) return;
        if(demo) {
            sampleProps.put(item.id,new Ptp.Property(item.id,item.type,choice,true,item.values));
            properties.clear();properties.addAll(sampleProps.values());
            if(live) updateDemo();
            a.refreshCamera();return;
        }
        changing=true;int token=epoch;Ptp p=ptp;
        wire.execute(()->{
            try {
                if(token!=epoch||!foreground) {post(token,()->changing=false);return;}
                p.set(item.id,choice);
                List<Ptp.Property> values=readProps(p);
                post(token,()->{properties.clear();properties.addAll(values);changing=false;a.toast("已从相机确认参数");a.refreshCamera();});
            } catch(Exception e) {post(token,()->{changing=false;failure(e);refreshProps();});}
        });
    }
    void tapFocus(float x,float y) {
        if (!live || !online || !foreground || shooting || working) return;
        int[] coords = liveArea==null ? null : liveArea.point(x,y);
        if (!supports(0x9205) || coords==null) { a.toast("机身未提供可用的触控对焦区域");return; }
        a.devices.focusMark(x,y);
        if (demo) return;
        Ptp p = ptp;
        int token = epoch, run = liveToken, request = ++focusSequence;
        wire.execute(()->{
            if (token!=epoch || run!=liveToken || focusSequence!=request || !foreground || !live) return;
            try {
                p.call(0x9205,coords);
                if (run!=liveToken || focusSequence!=request || !foreground) return;
                if (p.device.has(0x90c1)) p.call(0x90c1);
                else post(token,()->a.toast("已移动对焦区，请在机身确认合焦"));
            } catch (Exception e) {
                post(token,()->{ if (run==liveToken && request==focusSequence) failure(e); });
            }
        });
    }
    void focus() {
        if(!online||!supports(0x90c1)) {a.toast("当前模式不支持自动对焦");return;}
        if(demo) {a.toast("演示对焦完成");return;}
        Ptp p=ptp;int token=epoch;
        wire.execute(()->{
            if(token!=epoch||!foreground) return;
            try {p.call(0x90c1);post(token,()->a.toast("已发送自动对焦")); }
            catch(Exception e){post(token,()->failure(e));}
        });
    }

    private Edit demoExposure() {
        Edit e=new Edit();
        double iso=sampleProps.get(0x500f).current,ap=sampleProps.get(0x5007).current,shutter=sampleProps.get(0x500d).current;
        double exposure=Math.log((iso==0?100:iso)/100.0*shutter/40*Math.pow(280/ap,2))/Math.log(2);
        e.knobs[0]=(int)Math.max(-170,Math.min(170,exposure*36+sampleProps.get(0x5010).current*.1));
        long wb=sampleProps.get(0x5005).current;
        e.knobs[9]=wb==6?-38:wb==0x8010?27:wb==0x8011?45:wb==5?-15:wb==4?8:0;
        return e;
    }
    private Bitmap sampleScene(Edit e,int size) throws IOException {
        Bitmap source;
        try(InputStream in=a.getAssets().open(Shot.SAMPLES[2])) { source=BitmapFactory.decodeStream(in); }
        Bitmap reduced=Engine.fit(source,size);
        if(source!=reduced) source.recycle();
        return a.engine.compose(reduced,null,e,null,e,false,true);
    }
    private void updateDemo() {
        int token=epoch;Edit spec=demoExposure();
        wire.execute(()->{
            try {
                Bitmap image=sampleScene(spec,980);
                post(token,()->{
                    if(live) {
                        liveArea=new Ptp.LiveArea(0,0,image.getWidth()*4,image.getHeight()*4);
                        scene=image;a.devices.frame(image);
                    }
                });
            }catch(Exception e){post(token,()->failure(e));}
        });
    }
    Bitmap liveImage() {return scene;}
    void beginLive() {
        if(!online||live||!canLive()) return;
        live=true;
        keepAwake();
        int run=++liveToken;
        a.devices.liveChanged();
        if(demo) { updateDemo();return; }
        int token=epoch;Ptp p=ptp;
        wire.execute(()->{
            try {
                p.call(0x9201);
                post(token,()->{ if(run==liveToken&&live) liveTick(); });
            } catch(Exception e) {
                post(token,()->{if(run==liveToken) {live=false;keepAwake();failure(e);}});
            }
        });
    }
    private int busyResponses;
    private void liveTick() {
        if(!live||demo||!online) return;
        if(working) {a.main.postDelayed(liveNext,250);return;}
        int run=liveToken,token=epoch; Ptp p=ptp;
        wire.execute(()->{
            try {
                Ptp.LiveFrame frame=p.liveFrame();
                BitmapFactory.Options bounds = new BitmapFactory.Options();
                bounds.inJustDecodeBounds=true;
                BitmapFactory.decodeByteArray(frame.jpeg,0,frame.jpeg.length,bounds);
                Ptp.LiveArea area=Ptp.LiveArea.read(frame.header,frame.header.length,bounds.outWidth,bounds.outHeight);
                Bitmap image=Engine.bitmap(null,frame.jpeg,1400);
                post(token,()->{
                    if(!live||run!=liveToken) return;
                    busyResponses=0;scene=image;liveArea=area;a.devices.frame(image);
                    a.main.postDelayed(liveNext,65);
                });
            } catch(Exception e) {
                post(token,()->{
                    if(!live||run!=liveToken) return;
                    if(e instanceof Ptp.Reply&&((Ptp.Reply)e).code==0x2019&&busyResponses++<12) {
                        a.main.postDelayed(liveNext,180);return;
                    }
                    stopLive();failure(e);
                });
            }
        });
    }
    void stopLive() {
        if(!live) return;
        live=false;liveToken++;scene=null;liveArea=null;busyResponses=0;
        keepAwake();
        a.main.removeCallbacks(liveNext);
        if(!demo && ptp!=null) {
            Ptp p=ptp;
            wire.execute(()->{try{p.call(0x9202);}catch(IOException ignored){}});
        }
        if(a.devices!=null) a.devices.liveChanged();
    }

    private void review(int token,int series,Ptp p,Set<Integer> before,int remaining) {
        if (token!=epoch || !foreground || !a.devices.currentSeries(series)) return;
        if (remaining<=0) { a.toast("未读到新缩略图，请在相机相册确认");return; }
        a.main.postDelayed(()->{
            if (token!=epoch || !foreground || !a.devices.currentSeries(series)) return;
            if (working) { review(token,series,p,before,remaining-1);return; }
            wire.execute(()->{
                if (token!=epoch || !foreground || !a.devices.currentSeries(series)) return;
                try {
                    Ptp.Photo photo=p.latestPhoto(before);
                    if (photo!=null) {
                        Bitmap image=Engine.bitmap(null,photo.thumb,620);
                        post(token,()->a.devices.postview(series,photo,image));
                        return;
                    }
                } catch (IOException | RuntimeException | OutOfMemoryError ignored) {}
                post(token,()->review(token,series,p,before,remaining-1));
            });
        },650);
    }

    void shoot(int series,boolean postview) {
        if(shooting||!online||!foreground||(!supports(0x100e)&&!supports(0x9207))) {
            a.devices.cancelTimer();
            return;
        }
        shooting=true;
        int token=epoch;
        Ptp p=ptp;
        boolean example=demo;
        Edit exp=example?demoExposure():null;
        long iso=example?sampleProps.get(0x500f).current:0;
        long aperture=example?sampleProps.get(0x5007).current:0;
        long shutter=example?sampleProps.get(0x500d).current:0;
        int id=example?++demoNumber:0;
        wire.execute(()->{
            try {
                if(token!=epoch||!foreground||!a.devices.currentSeries(series)) {post(token,()->shooting=false);return;}
                if(example) {
                    Bitmap result=sampleScene(exp,1800);
                    String date=new java.text.SimpleDateFormat("yyyyMMdd'T'HHmmss",Locale.US).format(new Date());
                    String name=String.format(Locale.US,"演示_%04d.jpg",id);
                    File draft=File.createTempFile("captured",".jpg",a.getCacheDir());
                    try(FileOutputStream out=new FileOutputStream(draft)) {
                        if(!result.compress(Bitmap.CompressFormat.JPEG,96,out)) throw new IOException("保存演示照片失败");
                    } finally { result.recycle(); }
                    android.media.ExifInterface meta=new android.media.ExifInterface(draft.getAbsolutePath());
                    meta.setAttribute(android.media.ExifInterface.TAG_USER_COMMENT,"Demo "+System.currentTimeMillis());
                    meta.setAttribute(android.media.ExifInterface.TAG_MAKE,"Nikon");
                    meta.setAttribute(android.media.ExifInterface.TAG_MODEL,"Z50_2");
                    meta.setAttribute(android.media.ExifInterface.TAG_FOCAL_LENGTH,"24/1");
                    meta.setAttribute(android.media.ExifInterface.TAG_ISO_SPEED_RATINGS,String.valueOf(iso));
                    meta.setAttribute(android.media.ExifInterface.TAG_F_NUMBER,String.valueOf(aperture/100.0));
                    meta.setAttribute(android.media.ExifInterface.TAG_EXPOSURE_TIME,String.valueOf(shutter/10000.0));
                    meta.saveAttributes();
                    Ptp.Photo photo=new Ptp.Photo(id,name,date,draft.length(),"demo");
                    photo.sample=2;
                    if(!draft.renameTo(captured(photo))) throw new IOException("演示存储不足");
                    post(token,()->{
                        shooting=false;photos.add(0,photo);
                        if(automatic&&photo.receives(receiverFormat())) add(Collections.singletonList(photo));
                        a.toast("演示拍摄完成，已加入演示相册");
                        a.devices.captured(series);
                    });
                    if (postview) {
                        try {
                            Bitmap image=Engine.bitmap(captured(photo),null,620);
                            post(token,()->a.devices.postview(series,photo,image));
                        } catch (IOException | OutOfMemoryError ignored) {}
                    }
                } else {
                    Set<Integer> prior = null;
                    if (postview && !working && p.device.has(0x1004) && p.device.has(0x1007) && p.device.has(0x1008)
                        && (p.device.has(0x100a) || p.device.has(0x90c4))) {
                        try { prior = new HashSet<>(p.handles()); } catch (Ptp.Reply ignored) {}
                    }
                    if (token!=epoch || !foreground || !a.devices.currentSeries(series)) { post(token,()->shooting=false);return; }
                    Set<Integer> before = prior;
                    p.shoot();
                    post(token,()->{
                        shooting=false;
                        a.toast(postview && before==null ? "机身已接受快门指令，暂不能回看，请在相机相册确认" : "相机已确认快门指令");
                        a.main.postDelayed(()->{ if(epoch==token) poll(true); },1300);
                        a.devices.captured(series);
                        if(before!=null) review(token,series,p,before,7);
                    });
                }
            }catch(Exception e) {post(token,()->{shooting=false;a.devices.cancelTimer();failure(e);});}
        });
    }
}

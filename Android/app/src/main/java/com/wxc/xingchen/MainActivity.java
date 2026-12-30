package com.wxc.xingchen;

import android.app.*;
import android.content.*;
import android.graphics.*;
import android.net.Uri;
import android.os.*;
import android.util.LruCache;
import android.view.*;
import android.widget.*;
import android.window.OnBackInvokedDispatcher;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Consumer;

public final class MainActivity extends Activity {
    static final int IMPORT=11, CUBE=12, BT=13, WIFI=14, WIFI_SETTINGS=15;
    final ExecutorService files=Executors.newSingleThreadExecutor();
    final ExecutorService images=Executors.newFixedThreadPool(2);
    final ExecutorService develop=Executors.newSingleThreadExecutor();
    final ExecutorService previews=Executors.newSingleThreadExecutor();
    final Handler main=new Handler(Looper.getMainLooper());
    final LruCache<String,Bitmap> thumbs=new LruCache<String,Bitmap>(24*1024*1024) {
        @Override protected int sizeOf(String key,Bitmap b) { return b.getAllocationByteCount(); }
    };
    FrameLayout root;
    Library library;
    Engine engine;
    SharedPreferences preferences;
    Publisher publisher;
    Ui.Sheet currentSheet;
    AlbumLightbox viewer;
    EditScreen editor;
    SmartStudio smartStudio;
    SmartShelf smartShelf;
    UsbScreen usb;
    Hub hub;
    Devices devices;
    CameraLink camera;
    Edit copied;
    int tab;
    volatile boolean ready;
    boolean busy;
    volatile boolean cancel;
    TextView taskNote;
    FrameLayout mask;
    private Toast last;
    private Uri[] pending;
    private String restoreId;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        preferences=getSharedPreferences("star",MODE_PRIVATE);
        smartShelf = new SmartShelf(preferences);
        library=new Library(this);
        engine=new Engine(new Films(this));
        publisher=new Publisher(this,engine);
        hub=new Hub(this);
        camera=new CameraLink(this);
        devices=new Devices(this);
        if(state!=null) { tab=state.getInt("tab"); restoreId=state.getString("photo"); }
        if(Build.VERSION.SDK_INT>=30) getWindow().setDecorFitsSystemWindows(false);
        else getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE|
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
        root=new FrameLayout(this);
        root.setBackgroundColor(Ui.BG);
        root.setOnApplyWindowInsetsListener((v,windowInsets)->{
            Insets area=bars(windowInsets);
            v.setPadding(area.left,area.top,area.right,area.bottom);
            return windowInsets;
        });
        setContentView(root);
        if(Build.VERSION.SDK_INT>=33) getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
            OnBackInvokedDispatcher.PRIORITY_DEFAULT,this::back);
        root.addView(new ProgressBar(this),new FrameLayout.LayoutParams(Ui.dp(38),Ui.dp(38),Gravity.CENTER));
        if(state==null) incoming(getIntent());
        files.execute(()->{
            library.load();
            main.post(()->{
                if(isDestroyed()) return;
                ready=true; show(tab);
                if(library.warning!=null) toast(library.warning);
                if(pending!=null) importUris(Arrays.asList(pending));
                else if(restoreId!=null && library.get(restoreId)!=null) open(library.get(restoreId));
                else if(state==null) camera.autoConnect();
            });
        });
    }

    static Insets bars(WindowInsets in) {
        if(Build.VERSION.SDK_INT>=30) {
            return in.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout()|WindowInsets.Type.ime());
        }
        return in.getSystemWindowInsets();
    }
    @Override protected void onSaveInstanceState(Bundle b) {
        super.onSaveInstanceState(b);
        b.putInt("tab",tab);
        if(editor!=null) b.putString("photo",editor.shot.id);
    }
    @Override public void onConfigurationChanged(android.content.res.Configuration c) {
        super.onConfigurationChanged(c);
        root.post(()->{
            if(!ready||busy) return;
            if(editor!=null) editor.mount(); else show(tab);
            if (smartStudio != null) smartStudio.mount();
        });
    }
    @Override protected void onNewIntent(Intent i) { super.onNewIntent(i); incoming(i); }
    private void incoming(Intent i) {
        if(i==null) return;
        List<Uri> uris=new ArrayList<>();
        try {
            if(Intent.ACTION_SEND.equals(i.getAction())) {
                Object obj=i.getParcelableExtra(Intent.EXTRA_STREAM);
                if(obj instanceof Uri) uris.add((Uri)obj);
            } else if(Intent.ACTION_SEND_MULTIPLE.equals(i.getAction())) {
                ArrayList<?> values=i.getParcelableArrayListExtra(Intent.EXTRA_STREAM);
                if(values!=null) for(Object obj:values) if(obj instanceof Uri) uris.add((Uri)obj);
            }
        } catch(RuntimeException ignored) {}
        if(uris.isEmpty()) return;
        if(editor!=null || busy) { toast("请先完成当前任务，再分享照片到星辰");return; }
        if(ready) importUris(uris); else pending=uris.toArray(new Uri[0]);
    }

    void show(int target) {
        if(busy || editor!=null || !ready || isDestroyed()) return;
        if(tab==2 && target!=2) { camera.stopLive(); devices.cancelTimer(); }
        if(tab==1&&target!=1) camera.cancelTiles();
        if(tab==3&&target!=3) hub.selecting=false;
        tab=target;
        if(tab!=3) hub.selection.clear();
        root.removeAllViews();
        LinearLayout page=hub.col();
        root.addView(page,new FrameLayout.LayoutParams(Ui.M,Ui.M));
        View content;
        if(tab==0) content=hub.home();
        else if(tab==3) content=hub.gallery();
        else if(tab==1) content=devices.album();
        else content=devices.remote();
        hub.put(page,content,Ui.M,0,1);
        hub.line(page);
        LinearLayout nav=hub.fill(page,hub.row(),61);
        nav.setBackgroundColor(Ui.BAR);
        String[] icons={"camera","card","focus","photos"}, names={"设备","相机相册","遥控","图库"};
        for(int j=0;j<4;j++) {
            final int k=j;
            hub.flex(nav,hub.tool(icons[j],names[j],tab==j,()->show(k)),Ui.M);
        }
    }
    void refreshCamera() {
        if(editor==null && !busy && ready && !isDestroyed()) {
            if(tab==1&&camera.online&&devices.refreshAlbum()) return;
            if(tab!=3) show(tab);
            else if(!hub.selecting) hub.redrawGallery();
        }
    }
    void open(Shot p) {
        if(p==null||busy) return;
        if(p.archived) { hub.export(Collections.singletonList(p),true);return; }
        camera.stopLive();
        if(editor!=null) editor.stop();
        editor=new EditScreen(this,p);
        editor.mount();
        editor.start();
    }
    void dismissEditor(boolean save) {
        if(editor==null||busy) return;
        if(save&&!editor.persist()) return;
        editor.stop();editor=null;
        show(tab);
    }
    private void back() {
        if(busy) { cancel=true;taskNote.setText("正在结束当前文件…");return; }
        if(editor!=null) { editor.back(); return; }
        if(tab==3 && hub.selecting) { hub.cancelSelection();return; }
        if(tab==1 && devices.selecting()) { devices.clearSelection();return; }
        if(tab!=0) { show(0); return; }
        moveTaskToBack(true);
    }
    @Override public void onBackPressed() { back(); }

    @Override protected void onResume() {
        super.onResume();
        if(camera!=null) camera.resume();
    }
    @Override protected void onStop() {
        if(editor!=null && !isFinishing()) editor.checkpoint();
        camera.background();
        super.onStop();
    }
    @Override protected void onDestroy() {
        if(editor!=null) editor.stop();
        if(viewer!=null) viewer.close();
        if(usb!=null) usb.stop();
        camera.close();
        cancel=true;
        files.shutdown();images.shutdownNow();previews.shutdownNow();develop.shutdown();
        super.onDestroy();
    }

    void toast(String s) {
        if(isFinishing()||isDestroyed()) return;
        if(last!=null) last.cancel();
        last=Toast.makeText(this,s,Toast.LENGTH_SHORT);last.show();
    }
    static String explain(Throwable e) {
        if(e instanceof OutOfMemoryError) return "内存不足，请降低导出尺寸或切到机内色彩";
        if(e instanceof SecurityException) return "权限不足，请重新选择原件或在系统设置中授权";
        String s=e.getMessage();
        return s==null || s.length()>140 ? "处理失败，请检查文件或连接后重试" : s;
    }
    interface Job<T> { T run() throws Exception; }
    <T> void task(String title,Job<T> job,Consumer<T> then) {
        if(busy) { toast("请等待当前任务结束");return; }
        busy=true;cancel=false;
        mask=new FrameLayout(this);mask.setBackgroundColor(0xa5000000);mask.setClickable(true);
        LinearLayout card=hub.card();
        card.setGravity(Gravity.CENTER);
        hub.put(card,new ProgressBar(this),34,34);hub.gap(card,10);
        taskNote=hub.fill(card,hub.hint(title),Ui.W);
        hub.gap(card,6);
        hub.fill(card,hub.link("停止",()->{cancel=true;taskNote.setText("正在结束当前文件…");}),41);
        hub.layer(mask,card,240,Ui.W,Gravity.CENTER);
        root.addView(mask,new FrameLayout.LayoutParams(Ui.M,Ui.M));
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        files.execute(()->{
            try {
                T result=job.run();
                main.post(()->{ if(finishTask()) then.accept(result); });
            } catch(Exception | OutOfMemoryError failure) {
                main.post(()->{ if(finishTask()) hub.info("操作未完成",explain(failure)); });
            }
        });
    }
    private boolean finishTask() {
        if(isDestroyed()) return false;
        busy=false;
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        root.removeView(mask);mask=null;return true;
    }
    void progress(String message) { main.post(()->{ if(busy) taskNote.setText(message); }); }
    void picker(boolean raw,boolean lut) {
        Intent i=new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE);
        i.setType("*/*");
        if(!raw && !lut) i.putExtra(Intent.EXTRA_MIME_TYPES,new String[]{"image/*","video/*"});
        i.putExtra(Intent.EXTRA_ALLOW_MULTIPLE,!lut);
        try { startActivityForResult(i,lut?CUBE:IMPORT); } catch(ActivityNotFoundException ex) { toast("系统文件选择器不可用"); }
    }
    @Override protected void onActivityResult(int request,int result,Intent data) {
        super.onActivityResult(request,result,data);
        if(request==WIFI_SETTINGS) {devices.returnFromWifi();return;}
        if(request==StorageScreen.EXPORT || request==StorageScreen.RESTORE) {
            new StorageScreen(this).result(request,result,data);
            return;
        }
        if (smartStudio != null && smartStudio.result(request, result, data)) return;
        if(result!=RESULT_OK||data==null) return;
        if(request==CUBE && data.getData()!=null && editor!=null) {
            Uri uri=data.getData();
            task("导入滤镜",()->{
                if(!"content".equals(uri.getScheme())) throw new IOException("文件无效");
                try(InputStream input=getContentResolver().openInputStream(uri)) {
                    if(input==null) throw new IOException("读取失败");
                    return engine.films.install(Library.display(this,uri),input);
                }
            },name->{ if(editor!=null) editor.useLut(name); });
        } else if(request==IMPORT) {
            List<Uri> uris=new ArrayList<>();
            if(data.getClipData()!=null) {
                for(int i=0;i<data.getClipData().getItemCount();i++) {
                    Uri u=data.getClipData().getItemAt(i).getUri();
                    if(u!=null) uris.add(u);
                }
            } else if(data.getData()!=null) uris.add(data.getData());
            if(!uris.isEmpty()) importUris(uris);
        }
    }
    @Override public void onRequestPermissionsResult(int request,String[] names,int[] results) {
        super.onRequestPermissionsResult(request,names,results);
        if(request==BT) devices.permissionResult();
        if(request==WIFI) camera.permissionResult();
    }
    void sample(int index) {
        task("准备样片",()->library.sample(index),this::open);
    }
    private void importUris(List<Uri> list) {
        pending=null;
        if(list.size()>150) { hub.info("文件太多","请每次选择 150 个以内的文件。");return; }
        ArrayList<String> errors=new ArrayList<>();
        int[] videos={0,0};
        task("正在导入",()->{
            List<Shot> imported=new ArrayList<>();
            for(int i=0;i<list.size()&&!cancel;i++) {
                progress("正在导入  "+(i+1)+" / "+list.size());
                try {
                    Uri uri=list.get(i);
                    if(!"content".equals(uri.getScheme())) throw new IOException("请从系统文件选择器选择");
                    String name=Library.display(this,uri);
                    String mime=getContentResolver().getType(uri);
                    if (MovieStore.accepts(name) || (mime!=null && mime.startsWith("video/"))) {
                        if (!MovieStore.accepts(name) && !name.contains("."))
                            name+="video/quicktime".equals(mime)?".mov":".mp4";
                        try(InputStream input=getContentResolver().openInputStream(uri)) {
                            if(input==null) throw new IOException("无法打开视频");
                            if(library.movies.receive(input,name,"",()->cancel)) videos[0]++;
                            else videos[1]++;
                        }
                    } else imported.add(library.importUri(uri));
                } catch(InterruptedIOException stopped) { break; }
                catch(Exception e) { errors.add(explain(e)); }
            }
            return imported;
        },shots->{
            hub.resetGallery();
            show(3);
            if(!errors.isEmpty()) {
                hub.info("已读取 "+shots.size()+" 张照片和 "+videos[0]+" 个视频",errors.size()+" 个文件无法导入\n"+errors.get(0));return;
            }
            if(videos[0]+videos[1]>0) toast((cancel?"已停止，":"")+"已读取 "+shots.size()+" 张照片，新增 "+videos[0]+" 个视频，跳过 "+videos[1]+" 个重复视频");
            else if(shots.size()==1 && !cancel) open(shots.get(0));
            else toast((cancel?"导入已停止，":"")+"已读取 "+shots.size()+" 张，相同原件自动去重");
        });
    }

    void art(ImageView v,String key,Job<Bitmap> job) {
        v.setTag(key);
        Bitmap existing=thumbs.get(key);
        if(existing!=null) { v.setImageBitmap(existing);return; }
        images.execute(()->{
            try {
                Bitmap result=thumbs.get(key);
                if(result==null) result=job.run();
                if(result==null) return;
                thumbs.put(key,result);
                Bitmap value=result;
                main.post(()->{ if(!isDestroyed()&&key.equals(v.getTag())) v.setImageBitmap(value); });
            } catch(Exception | OutOfMemoryError ignored) {}
        });
    }
    void asset(ImageView v,String name,int sample) {
        art(v,name+"-"+sample,()->{
            BitmapFactory.Options opt=new BitmapFactory.Options(); opt.inSampleSize=sample;
            try(InputStream in=getAssets().open(name)) { return BitmapFactory.decodeStream(in,null,opt); }
        });
    }
    // 快速滚动或更换滤镜时，离屏的候选图不应继续排队显影，尤其不要堵住大图的 RAW 解码。
    void proof(ImageView v, Shot shot, Edit snapshot, int edge) {
        String key = "proof:" + edge + ":" + shot.id + snapshot.previewKey();
        Bitmap cached = thumbs.get(key);
        if (cached != null) { v.setImageBitmap(cached); return; }
        View.OnAttachStateChangeListener binding = new View.OnAttachStateChangeListener() {
            private volatile int generation;
            @Override public void onViewAttachedToWindow(View target) {
                if (isDestroyed()) return;
                int ticket = ++generation;
                art(v, key, () -> {
                    if (generation != ticket) return null;
                    try { return engine.proof(shot, snapshot, edge); }
                    catch (IOException | OutOfMemoryError error) {
                        main.post(() -> {
                            if (generation == ticket && key.equals(v.getTag())) {
                                v.setImageResource(android.R.drawable.ic_menu_report_image);
                                v.setContentDescription("预览不可用");
                            }
                        });
                        return null;
                    }
                });
            }
            @Override public void onViewDetachedFromWindow(View target) { generation++; }
        };
        v.addOnAttachStateChangeListener(binding);
        if (v.isAttachedToWindow()) binding.onViewAttachedToWindow(v);
    }

    void thumbnail(ImageView v,Shot p) {
        if (p.archived) return;
        Edit snapshot=p.edit.copy();
        if (snapshot.styled()) proof(v,p,snapshot,406);
        else art(v,p.id+snapshot.previewKey(),()->Library.preview(p,406));
    }
}

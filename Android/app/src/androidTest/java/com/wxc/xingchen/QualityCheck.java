package com.wxc.xingchen;

import android.app.*;
import android.content.Context;
import android.graphics.Bitmap;
import android.os.Bundle;
import android.util.Log;
import java.io.*;
import java.security.DigestInputStream;
import java.security.MessageDigest;
import java.util.*;

public final class QualityCheck extends Instrumentation {
    private final StringBuilder evidence=new StringBuilder();
    private Bundle args;
    @Override public void onCreate(Bundle params) {
        super.onCreate(params);
        args=params;
        start();
    }
    void record(String s) {
        Log.i("XingchenQA",s);
        evidence.append("\n").append(s);
    }
    static void check(boolean ok,String label) {
        if(!ok) throw new AssertionError(label);
    }
    @Override public void onStart() {
        int result=Activity.RESULT_OK;
        try {
            Context ctx=getTargetContext();
            if(args!=null && "wifi".equals(args.getString("only"))) {
                wifi(ctx);
            } else if (args != null && "receive".equals(args.getString("only"))) {
                ReceiverChecks.run(this, this::record);
            } else if (args != null && "precision".equals(args.getString("only"))) {
                PrecisionChecks.run(ctx, this::record);
            } else if (args != null && "burst".equals(args.getString("only"))) {
                BurstChecks.run(ctx, this::record);
            } else if (args != null && "movies".equals(args.getString("only"))) {
                MovieChecks.run(ctx, this::record);
            } else if (args != null && "usb".equals(args.getString("only"))) {
                USBImportChecks.run(ctx, this::record);
            } else if (args != null && "archive".equals(args.getString("only"))) {
                ArchiveChecks.run(ctx, this::record);
            } else if (args != null && "portable".equals(args.getString("only"))) {
                PortableColorChecks.run(ctx, this::record);
            } else if (args != null && "smart".equals(args.getString("only"))) {
                SmartChecks.run(ctx, this::record);
            } else {
                photos(ctx);
            }
            record("PASS");
        } catch(Throwable e) {
            result=Activity.RESULT_CANCELED;
            record(Log.getStackTraceString(e));
        }
        Bundle bundle=new Bundle();
        bundle.putString("stream",evidence.toString()+"\n");
        finish(result,bundle);
    }

    private void wifi(Context ctx) throws Exception {
        CameraHotspot.Profile profile=new CameraHotspot.Profile("Z50II_TEST","SampleOnly88","10.0.2.2");
        check(profile.validation()==null,"valid network");
        check(new CameraHotspot.Profile("",profile.password,profile.address).validation()!=null,"reject blank SSID");
        check(new CameraHotspot.Profile("camera","short",profile.address).validation()!=null,"reject short password");
        check(new CameraHotspot.Profile("camera",profile.password,"8.8.8.8").validation()!=null,"reject public endpoint");
        android.net.NetworkRequest request=CameraHotspot.request(profile);
        if(android.os.Build.VERSION.SDK_INT>=31) {
            check(request.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI),"Wi-Fi transport");
            check(!request.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_INTERNET),"local camera does not require internet");
            check(request.getNetworkSpecifier() instanceof android.net.wifi.WifiNetworkSpecifier,"exact AP request");
        }
        CameraHotspot.Vault vault=new CameraHotspot.Vault(ctx,"qa-camera-network");
        android.content.SharedPreferences prefs=ctx.getSharedPreferences("qa-camera-network",Context.MODE_PRIVATE);
        try {
            vault.clear();
            check(vault.read()==null,"empty");
            check(vault.save(profile),"save to keystore");
            check(!prefs.getAll().toString().contains(profile.password)&&!prefs.getAll().toString().contains(profile.ssid),"no plaintext");
            CameraHotspot.Profile loaded=new CameraHotspot.Vault(ctx,"qa-camera-network").read();
            check(loaded!=null && loaded.ssid.equals(profile.ssid) && loaded.password.equals(profile.password)
                && loaded.address.equals(profile.address),"restore from new instance");
            vault.clear();
            check(vault.read()==null,"forget");
        } finally {vault.clear();}
        record("Wi-Fi profile validation, local-only network request, encrypted persistence and removal");
    }

    private void photos(Context ctx) throws Exception {
        Library lib=new Library(ctx);
        lib.load();
        Engine engine=new Engine(new Films(ctx));
        if(args==null || !"skip".equals(args.getString("raw"))) raw(ctx,lib,engine);
        colors(lib,engine);
        watermarks(lib);
    }

    private void raw(Context ctx,Library lib,Engine engine) throws Exception {
        File dir=ctx.getExternalFilesDir("fixtures");
        String[] names={"DSC_0060_DX_Lossless.NEF","DSC_0061_DX_HE_Star.NEF","DSC_0062_DX_HE.NEF"};
        for(String name:names) {
            File file=new File(dir,name);
            check(file.length()>1000000,"Missing NEF fixture "+file);
            Shot p;
            MessageDigest hash=Library.digester();
            try(InputStream in=new DigestInputStream(new FileInputStream(file),hash)) { p=lib.receive(in,name,-1,""); }
            check(p.raw && !p.archived,"raw readable");
            check(p.file.length()==file.length() && Library.hex(hash.digest()).equals(p.id),"original checksum");
            check(p.width==5568 && p.height==3712 && p.iso==100 && p.camera().equals("Nikon Z 50II"),"metadata "+p.camera()+" "+p.spec());
            Edit edit=new Edit();
            long start=System.nanoTime();
            Bitmap sensor=Engine.source(p,edit,1440);
            long spent=(System.nanoTime()-start)/1000000;
            edit.camera=true;
            Bitmap builtIn=Engine.source(p,edit,1440);
            check(sensor!=null && builtIn!=null && sensor.getWidth()==1440 && builtIn.getWidth()==1440,"both views");
            check(!sensor.sameAs(builtIn),"must demosaic sensor pixels");
            File evidence=ctx.getExternalFilesDir("checks");
            save(sensor,evidence,name+"-develop.jpg");
            save(builtIn,evidence,name+"-embedded.jpg");
            int mid=sensor.getPixel(444,399);
            sensor.recycle(); builtIn.recycle();
            edit.camera=false;
            edit.raw[0]=100;
            Bitmap changed=Engine.source(p,edit,1440);
            check(changed.getPixel(444,399)!=mid,"sensor exposure");
            changed.recycle();
            edit.raw[0]=0;
            start=System.nanoTime();
            Bitmap large=engine.export(p,edit,0);
            check(large.getWidth()==5568 && large.getHeight()==3712,"full resolution development");
            long full=(System.nanoTime()-start)/1000000;
            large.recycle();
            if(name.equals(names[0])) {
                File tif=new File(evidence,"develop.tif");
                check(Engine.tiff(p,edit,tif) && tif.length()==5568L*3712*6+152,"RGB16 TIFF");
                edit.mark=1;
                Bitmap card=engine.export(p,edit,1600);
                save(card,evidence,"Nikon.jpg");
                card.recycle();
            }
            record(name+" "+p.decoder+" "+p.dimensions()+" "+p.spec()+" preview="+spent+"ms full="+full+"ms");
        }
    }
    private void colors(Library lib, Engine engine) throws Exception {
        Shot p=lib.sample(1);
        Bitmap source=Engine.source(p,new Edit(),840);
        Tone tone=Tone.measure(source);
        Edit spec=new Edit();
        spec.film="奶油"; spec.mix=78;
        Bitmap before=engine.grade(source,spec,tone,null);
        spec.auto=true;
        Bitmap after=engine.grade(source,spec,tone,null);
        check(!before.sameAs(after),"optimized result");
        spec.auto=false;
        Bitmap undo=engine.grade(source,spec,tone,null);
        check(before.sameAs(undo),"exact toggle");
        before.recycle(); after.recycle(); undo.recycle();
        Set<String> styles=new LinkedHashSet<>();
        for(String[] set:Films.SETS) styles.addAll(Arrays.asList(set));
        check(styles.size()==19,"preset count");
        long start=System.nanoTime();
        for(String style:styles) {
            spec.film=style;
            Bitmap render=engine.grade(source,spec,tone,null);
            check(!source.sameAs(render),"style "+style);
            render.recycle();
        }
        long time=(System.nanoTime()-start)/1000000;
        long live=System.nanoTime();
        for(int i=0;i<24;i++) {
            spec.knobs[1]=i;
            engine.grade(source,spec,tone,null).recycle();
        }
        record("Auto "+tone.summary+", reversible, 19 LUTs "+time+"ms, 840px warm frame "+(System.nanoTime()-live)/24000000+"ms");
        source.recycle();
    }
    private void watermarks(Library lib) throws Exception {
        Shot shot=lib.sample(1);
        Bitmap source=Engine.source(shot,new Edit(),840);
        Edit chosen=new Edit();
        chosen.crop.set(.1f,.25f,.85f,.75f);
        Bitmap cropped=Engine.layout(source,chosen,false);
        check(cropped.getWidth()==Math.round(source.getWidth()*.85f)-Math.round(source.getWidth()*.1f),"manual crop width");
        check(cropped.getHeight()==source.getHeight()/2,"manual crop height");
        chosen.mark=1;chosen.sourceChosen=true;
        Set<Integer> fingerprints=new HashSet<>();
        for(int i=0;i<Frames.FONTS.length;i++) {
            chosen.font=i;
            Edit restored=Edit.read(chosen.json());
            check(restored.font==i && restored.sourceChosen && !restored.camera,"recipe persistence");
            Bitmap out=Frames.draw(cropped,shot,restored);
            int width=out.getWidth(),height=out.getHeight(),rows=height/5;
            int[] band=new int[width*rows];
            out.getPixels(band,0,width,0,height-rows,width,rows);
            fingerprints.add(Arrays.hashCode(band));out.recycle();
        }
        check(fingerprints.size()==9,"9 distinct type treatments");
        Edit target=new Edit();
        chosen.body="custom";chosen.specs="sample";chosen.ink=3;
        target.paste(chosen,false,true);
        check(target.font==8&&target.ink==3&&target.body.isEmpty()&&target.specs.isEmpty(),"per-photo EXIF");
        check(target.crop.width()==1f&&!target.sourceChosen,"do not paste framing or raw mode");
        source.recycle();cropped.recycle();
        record("Free crop, nine watermark fonts, per-photo metadata and source persistence PASS");
    }
    static void save(Bitmap bitmap,File dir,String name) throws IOException {
        try(OutputStream out=new FileOutputStream(new File(dir,name))) {
            check(bitmap.compress(Bitmap.CompressFormat.JPEG,94,out),"encode");
        }
    }
}

package com.wxc.xingchen;

import android.content.*;
import android.net.Uri;
import android.text.InputType;
import android.widget.*;
import java.io.*;
import java.util.*;

final class Outbox extends Ui {
    Outbox(MainActivity a) { super(a); }

    void choose(List<Shot> shots,boolean onlyOriginal) {
        if(shots.isEmpty()) return;
        Publisher.Options opt=new Publisher.Options();
        opt.exif=a.preferences.getBoolean("exif",true);
        boolean allowTiff=true;
        for(Shot p:shots) {
            if(p.archived) onlyOriginal=true;
            if(!p.raw||p.edit.camera) allowTiff=false;
        }
        if(onlyOriginal) opt.type=Publisher.ORIGINAL;
        Sheet s=new Sheet("保存与分享");
        Shot first=shots.get(0);
        s.info(shots.size()==1?first.name+"  ·  "+first.dimensions():"已选择 "+shots.size()+" 张，逐张导出");
        if(onlyOriginal) s.info("包含暂时只支持存档的照片，本次按原件导出。");
        TextView details=text("",13,MUTED,false);
        LinearLayout options=col();
        Runnable describe=()->{
            options.removeAllViews();
            if(opt.type==Publisher.ORIGINAL) {
                details.setText("原文件逐字节保存至「下载 / 星辰」。不带编辑和水印，可能包含定位信息。");
            } else if(opt.type==Publisher.TIFF) {
                details.setText("16 位显影底片会保存到「下载 / 星辰」。只应用 RAW 面板参数，保留完整画幅。要带上智能出片、滤镜、专业调色、局部调整、裁切和水印，请选 JPEG 或 PNG。");
            } else {
                details.setText("保存至「相册 / 星辰」，包含调色、裁切与已选水印。原片保留。");
                fill(options,label("照片长边",14,FG,true),31);
                int[] sizes={0,4096,2048,1080};
                int active=0;
                for(int j=0;j<sizes.length;j++) if(sizes[j]==opt.edge) active=j;
                a.hub.choose(options,new String[]{"原尺寸","4096","2048","1080"},active,v->opt.edge=sizes[v]);
                if(opt.type==Publisher.JPEG) {
                    slider(options,"画质",60,100,opt.quality,95,new SliderAction(){
                        public void start() {}
                        public void update(int v) { opt.quality=v; }
                        public void finish() {}
                        public String format(int v) { return v+"%"; }
                    });
                    CheckBox exif=fill(options,new CheckBox(a),39);
                    exif.setText(" 写入拍摄参数，不复制定位"); exif.setTextColor(FG);
                    exif.setChecked(opt.exif);
                    exif.setOnCheckedChangeListener((v,b)->opt.exif=b);
                }
            }
            s.scroll.requestLayout();
        };
        if(!onlyOriginal) {
            String[] labels=allowTiff?new String[]{"JPEG","PNG","原件","TIFF 16 位"}:new String[]{"JPEG","PNG","原件"};
            a.hub.choose(s.body,labels,0,v->{opt.type=v;describe.run();});
        }
        fill(s.body,options,W);gap(s.body,6);fill(s.body,details,W);gap(s.body,14);
        describe.run();
        s.main(shots.size()==1?"保存到手机":"保存 "+shots.size()+" 张到手机",()->begin(shots,opt,false));
        gap(s.body,13);
        s.option("upload","保存并分享","保存后打开系统分享菜单",()->begin(shots,opt,true));
        s.option("folder","上传到 WebDAV","仅发送到你确认的 HTTPS 文件夹",()->webdav(shots,opt));
        s.option("photos","复制选片清单","仅复制文件名，可在「搜索和排序 → 好友选片」中匹配",()->FriendPicks.copy(a,shots));
        s.show();
    }

    private void webdav(List<Shot> shots,Publisher.Options opt) {
        Sheet q=new Sheet("WebDAV 上传");
        q.info("填写已存在的 HTTPS 文件夹地址。账号和密码只用于本次上传。目标已有同名文件时请求服务器拒绝覆盖。");
        EditText path=q.input("https://example.com/照片/","");
        EditText username=q.input("用户名，可留空","");
        EditText password=q.input("应用专用密码，可留空","");
        password.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_PASSWORD);
        TextView go=fill(q.body,button("核对上传目标",true,()->{}),49);
        go.setOnClickListener(v->{
            try {
                opt.directory=Publisher.directory(path.getText().toString());
                opt.user=username.getText().toString(); opt.password=password.getText().toString();
                q.close();
                confirm("确认上传 "+shots.size()+" 张？","目标文件夹\n"+opt.directory+
                    (opt.type==Publisher.ORIGINAL?"\n\n原文件可能包含 GPS 定位。":""),"上传到 "+opt.directory.getHost(),
                    ()->begin(shots,opt,false));
            } catch(IOException err) { path.setError(err.getMessage()); }
        });q.show();
    }

    void begin(List<Shot> shots,Publisher.Options opt,boolean share) {
        List<Edit> recipes=new ArrayList<>();
        for(Shot p:shots) recipes.add(p.edit.copy());
        ArrayList<Uri> outputs=new ArrayList<>();
        List<String> errors=new ArrayList<>();
        boolean upload=opt.directory!=null;
        String verb=upload?"上传":"保存";
        a.task("准备"+verb,()->{
            int successful=0;
            for(int i=0;i<shots.size() && !a.cancel;i++) {
                Shot shot=shots.get(i);
                a.progress("正在"+verb+"  "+(i+1)+" / "+shots.size()+"\n"+shot.name);
                try {
                    Uri uri=a.publisher.publish(shot,recipes.get(i),opt);
                    if(uri!=null) outputs.add(uri);
                    successful++;
                } catch(Exception|OutOfMemoryError error) {
                    errors.add(shot.name+"\n"+MainActivity.explain(error));
                }
            }
            opt.password="";
            return successful;
        },count->{
            String report=(a.cancel?"已停止，":"")+"已"+verb+" "+count+" 张"+(upload?"":opt.type>=2?"至下载 / 星辰":"至相册 / 星辰");
            if(!errors.isEmpty()) {
                Sheet q=new Sheet(report);
                q.info(errors.size()+" 张失败\n"+String.join("\n",errors.subList(0,Math.min(errors.size(),4))));
                if(share && !outputs.isEmpty()) q.main("分享已保存的照片",()->share(outputs,opt.type));
                else q.main("完成",()->{});
                q.show();
            } else {
                a.toast(report);
                if(share && !a.cancel && !outputs.isEmpty()) share(outputs,opt.type);
            }
        });
    }
    private void share(ArrayList<Uri> uris,int type) {
        Intent i=new Intent(uris.size()>1?Intent.ACTION_SEND_MULTIPLE:Intent.ACTION_SEND);
        if(uris.size()>1) i.putParcelableArrayListExtra(Intent.EXTRA_STREAM,uris);
        else i.putExtra(Intent.EXTRA_STREAM,uris.get(0));
        ClipData clip=ClipData.newUri(a.getContentResolver(),"星辰",uris.get(0));
        for(int j=1;j<uris.size();j++) clip.addItem(new ClipData.Item(uris.get(j)));
        i.setClipData(clip);
        i.setType(type==Publisher.ORIGINAL?"*/*":"image/*");
        i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        try { a.startActivity(Intent.createChooser(i,"分享照片")); }
        catch(ActivityNotFoundException e) { a.toast("已保存，未找到分享应用"); }
    }
}

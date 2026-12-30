package com.wxc.xingchen;

import android.app.Dialog;
import android.content.Intent;
import android.graphics.Color;

import android.net.Uri;
import android.view.*;
import android.widget.*;
import java.util.List;

final class MovieScreen extends Ui {
    MovieScreen(MainActivity activity) { super(activity); }



    void show() {
        List<MovieStore.Clip> clips=a.library.movies.all();
        LinearLayout body=col();
        Dialog dialog=fullPage("视频 · "+clips.size(),body);
        if (clips.isEmpty()) {
            stretch(body);
            fill(body,centered("视频原件",20,FG,true),48);
            fill(body,hint("支持 MOV、MP4 和 M4V，可播放或另存原件"),44);
            fill(body,link("导入视频",()->{dialog.dismiss();a.hub.importMenu();}),46);
            stretch(body);
            return;
        }
        ListView list=put(body,new ListView(a),M,0,1);
        list.setAdapter(new BaseAdapter() {
            public int getCount(){return clips.size();}
            public MovieStore.Clip getItem(int i){return clips.get(i);}
            public long getItemId(int i){return i;}
            public View getView(int index,View recycled,ViewGroup parent) {
                MovieStore.Clip clip=clips.get(index);
                LinearLayout line=row();
                pad(line,14,10);
                ImageView thumb=put(line,new ImageView(a),100,80);
                thumb.setScaleType(ImageView.ScaleType.FIT_CENTER);
                a.art(thumb,"video-"+clip.id,clip::poster);
                gap(line,12);
                LinearLayout data=flex(line,col(),W);
                fill(data,label(clip.name,14,FG,true),27);
                fill(data,label(clip.label(),12,MUTED,false),24);
                put(line,glyph("play",GOLD,21),34,44);
                touch(line,()->{ dialog.dismiss();play(clip); });
                return line;
            }
        });
    }

    private void play(MovieStore.Clip clip) {
        LinearLayout body=col();
        Dialog dialog=fullPage(clip.name,body);
        FrameLayout frame=put(body,new FrameLayout(a),M,0,1);
        frame.setBackgroundColor(Color.BLACK);
        VideoView player=layer(frame,new VideoView(a),M,M,Gravity.CENTER);
        MediaController controls=new MediaController(a);
        controls.setAnchorView(player);
        player.setMediaController(controls);
        TextView status=fill(body,hint(clip.label()),45);
        player.setOnPreparedListener(mp->{
            player.seekTo(1);
            controls.show(3000);
        });
        player.setOnErrorListener((mp,what,extra)->{
            status.setText("本机不支持该编码，仍可另存原件。");
            return true;
        });
        player.setVideoPath(clip.file.getAbsolutePath());
        LinearLayout actions=fill(body,row(),68);
        pad(actions,14,0);
        flex(actions,button("存入系统相册",true,()->{
            dialog.setOnDismissListener(null);
            player.stopPlayback();
            dialog.dismiss();
            a.task("正在保存视频",()->MovieStore.save(a,clip,()->a.cancel),uri->saved(clip,uri));
        }),46);
        gap(actions,10);
        put(actions,icon("trash","移除视频",RED,true,()->confirm("移除视频","只移除星辰内的这份原件，相机与系统视频不受影响。","移除",()->{
            try {
                player.stopPlayback();
                a.library.movies.remove(clip);
                a.hub.redrawGallery();
                dialog.dismiss();
            } catch(Exception e) {a.toast(MainActivity.explain(e));}
        })),46,46);
        dialog.setOnDismissListener(d->{
            player.stopPlayback();
            if(!a.isDestroyed() && !a.isFinishing()) show();
        });
    }

    private void saved(MovieStore.Clip clip,Uri uri) {
        Sheet sheet=new Sheet("视频已存入系统相册");
        sheet.info("Movies / 星辰 · "+clip.name);
        sheet.main("分享原件",()->{
            Intent share=new Intent(Intent.ACTION_SEND).setType(clip.mime()).putExtra(Intent.EXTRA_STREAM,uri)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            a.startActivity(Intent.createChooser(share,"分享视频"));
        });
        fill(sheet.body,link("完成",sheet::close),46);
        sheet.show();
    }
}

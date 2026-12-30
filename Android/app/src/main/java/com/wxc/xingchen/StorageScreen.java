package com.wxc.xingchen;

import android.app.*;
import android.content.*;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.util.*;

final class StorageScreen extends Ui {
    static final int EXPORT=61, RESTORE=62;
    private static final int[] COLORS={GOLD,0xff59ccbe,0xff9695ff,0xff85bdf8,MUTED};
    private Dialog dialog;
    private LinearLayout body;

    StorageScreen(MainActivity activity) {super(activity);}

    private static final class Entry {
        final Shot photo;
        final MovieStore.Clip movie;
        final String name;
        final long size;
        Entry(Shot photo,MovieStore.Clip movie) {
            this.photo=photo;
            this.movie=movie;
            name=photo!=null?photo.name:movie.name;
            size=photo!=null?photo.file.length():movie.file.length();
        }
    }

    private static final class Usage {
        final long[] bytes=new long[5];
        final List<Entry> largest=new ArrayList<>();
        long total,available;
        int photos,videos;
        void count(File dir,String suffix,int index) {
            File[] files=dir.listFiles((parent,name)->name.endsWith(suffix));
            if(files!=null) for(File f:files) bytes[index]+=f.length();
        }
        Usage(MainActivity a) {
            Library library=a.library;
            for(Shot photo:library.all()) {
                Entry e=new Entry(photo,null);
                photos++;bytes[0]+=e.size;
                bytes[3]+=photo.thumb.length();
                largest.add(e);
            }
            for(MovieStore.Clip movie:library.movies.all()) {
                Entry e=new Entry(null,movie);
                videos++;bytes[1]+=e.size;
                largest.add(e);
            }
            count(library.root,".json",2);
            count(library.movies.root,".json",2);
            count(a.engine.films.folder,".cube",2);
            count(library.inbox,".part",4);
            count(library.inbox,".offset",4);
            for(long n:bytes) total+=n;
            available=library.root.getUsableSpace();
            largest.sort((x,y)->Long.compare(y.size,x.size));
            if(largest.size()>10) largest.subList(10,largest.size()).clear();
        }
    }

    void show() {
        LinearLayout page=col();
        dialog=fullPage("空间与备份",page);
        body=col();
        pad(body,18,10,18,18);
        put(page,scroll(body),M,0,1);
        fill(body,hint("统计图库用量…"),70);
        dialog.setOnDismissListener(d->a.hub.redrawGallery());
        refresh(null);
    }
    private void refresh(String notice) {
        a.files.execute(()->{
            Usage stats=new Usage(a);
            a.main.post(()->{
                if(dialog.isShowing() && !a.isDestroyed()) display(stats,notice);
            });
        });
    }

    private void display(Usage stats,String notice) {
        body.removeAllViews();
        fill(body,label("本机图库占用",14,MUTED,true),36);
        LinearLayout usage=fill(body,card(),W);
        LinearLayout header=fill(usage,row(),36);
        flex(header,label(MovieStore.sizeLabel(stats.total),21,FG,true),M);
        put(header,label("本机可用 "+MovieStore.sizeLabel(stats.available),12,MUTED,false),W,M);
        gap(usage,8);
        LinearLayout bar=fill(usage,row(),9);
        clip(bar,5);bar.setBackground(round(RAISED,5));
        gap(usage,8);
        String[] titles={"照片原件 · "+stats.photos,"视频原件 · "+stats.videos,"图库索引与 LUT","缩略图","未完成传输"};
        for(int i=0;i<titles.length;i++) {
            if(stats.bytes[i]>0) put(bar,new View(a),0,M,(float)stats.bytes[i]/Math.max(1,stats.total)).setBackgroundColor(COLORS[i]);
            LinearLayout entry=fill(usage,row(),30);
            put(entry,new View(a),9,9).setBackground(round(COLORS[i],9));
            gap(entry,8);
            flex(entry,label(titles[i],14,FG,false),M);
            put(entry,label(MovieStore.sizeLabel(stats.bytes[i]),13,MUTED,false),W,M);
        }
        gap(usage,8);
        line(usage);
        if(notice!=null) fill(usage,hint(notice),46);
        fill(usage,link("释放预览缓存",()->{
            a.thumbs.evictAll();
            a.engine.clearProofs();
            a.files.execute(()->{
                long n=a.library.clearThumbnails();
                a.main.post(()->{
                    if(!dialog.isShowing() || a.isDestroyed()) return;
                    refresh("已清理 "+MovieStore.sizeLabel(n)+" 缩略图，原件和续传文件保留");
                });
            });
        }),41);
        gap(body,12);
        fill(body,label("图库备份",14,MUTED,true),38);
        LinearLayout backup=fill(body,card(),W);
        fill(backup,action("upload","创建图库备份",true,()->choose(EXPORT)),46);
        gap(backup,10);
        fill(backup,action("download","从备份恢复",false,()->confirm("合并备份",
            "将校验整份备份。重复的原件和同名滤镜会跳过，现有编辑保留。","选择备份文件",()->choose(RESTORE))),46);
        gap(backup,13);
        fill(backup,text("含照片和视频原件、评级、编辑记录、预设、个人滤镜及自定义 LUT。备份未加密，请保存在可信位置。仅限星辰 Android 版恢复。",12,MUTED,false),W);
        if(stats.largest.isEmpty()) return;
        gap(body,12);
        fill(body,label("较大文件 · 前 "+stats.largest.size()+" 项",14,MUTED,true),38);
        LinearLayout large=fill(body,card(),W);
        for(Entry item:stats.largest) {
            LinearLayout row=fill(large,row(),58);
            put(row,glyph(item.movie!=null?"play":"image",GOLD,20),26,M);
            gap(row,10);
            LinearLayout title=flex(row,col(),W);
            fill(title,label(item.name,14,FG,true),24);
            fill(title,label(MovieStore.sizeLabel(item.size),12,MUTED,false),22);
            TextView remove=put(row,link("移除",()->remove(item)),55,44);
            remove.setTextColor(RED);
        }
    }

    private void remove(Entry item) {
        confirm("从星辰移除？","将移除「"+item.name+"」及其编辑记录，请先确认已另存原件。相机存储卡和系统相册不受影响。","从图库移除",()->{
            a.files.execute(()->{
                try {
                    if(item.movie!=null) a.library.movies.remove(item.movie);
                    else a.library.remove(item.photo);
                    a.main.post(()->{
                        if(a.isDestroyed()) return;
                        a.hub.redrawGallery();
                        if(dialog.isShowing()) refresh("已移除 "+item.name);
                    });
                } catch(IOException error) {a.main.post(()->a.toast(MainActivity.explain(error)));}
            });
        });
    }

    private void choose(int operation) {
        Intent intent=new Intent(operation==EXPORT?Intent.ACTION_CREATE_DOCUMENT:Intent.ACTION_OPEN_DOCUMENT);
        intent.setType(operation==EXPORT?"application/octet-stream":"*/*");
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        if(operation==EXPORT) intent.putExtra(Intent.EXTRA_TITLE,"星辰-Android-"+System.currentTimeMillis()/1000+".starbackup");
        try {a.startActivityForResult(intent,operation);dialog.dismiss();}
        catch(ActivityNotFoundException e) {a.toast("系统文件选择器不可用");}
    }

    private boolean emptyDocument(Uri uri) {
        if(!DocumentsContract.isDocumentUri(a,uri)) return false;
        try(Cursor c=a.getContentResolver().query(uri,new String[]{OpenableColumns.SIZE},null,null,null)) {
            return c!=null && c.moveToFirst() && !c.isNull(0) && c.getLong(0)==0;
        } catch(RuntimeException unavailable) {return false;}
    }

    void result(int operation,int result,Intent data) {
        if(result!=Activity.RESULT_OK || data==null || data.getData()==null) {show();return;}
        Uri uri=data.getData();
        if(!"content".equals(uri.getScheme())) {a.toast("请选择系统文件");return;}
        boolean restore=operation==RESTORE;
        a.task(restore?"正在检查备份…":"正在创建备份…",()->{
            LibraryArchive archive=new LibraryArchive(a.library,a.engine.films,a.preferences,()->a.cancel,a::progress);
            ContentResolver provider=a.getContentResolver();
            if(restore) {
                try(InputStream in=provider.openInputStream(uri)) {
                    if(in==null) throw new IOException("无法读取备份");
                    return archive.restore(in);
                }
            }
            boolean created=emptyDocument(uri);
            try(OutputStream out=provider.openOutputStream(uri,"wt")) {
                if(out==null) throw new IOException("无法写入备份");
                archive.write(out);
            } catch(Exception|OutOfMemoryError error) {
                // 仅清理由本次 CREATE_DOCUMENT 新建且写入前确认为空的目标。
                if(created) try {DocumentsContract.deleteDocument(provider,uri);} catch(Exception ignored) {}
                throw error;
            }
            return "图库备份已导出。请妥善保管备份文件。";
        },message->{
            if(restore) {a.hub.resetGallery();a.show(3);}
            a.hub.info(restore?"恢复完成":"备份完成",message);
        });
    }
}

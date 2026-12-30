package com.wxc.xingchen;

import android.hardware.usb.*;
import android.mtp.*;
import android.os.ParcelFileDescriptor;
import java.io.*;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.*;
import java.util.function.BiFunction;
import java.util.function.BooleanSupplier;
import java.util.function.IntFunction;
import java.util.function.IntConsumer;

// 只读 MTP/PTP 会话。目录、缩略图、文件读取及关闭都由同一工作队列执行。
final class CableImport implements AutoCloseable {
    static final class Entry {
        final int handle, storage;
        final String name;
        final long size, time;
        final boolean movie;
        Entry(int id,int storage,String name,long bytes,long time) {
            this.handle=id;
            this.storage=storage;
            this.name=MovieStore.clean(name);
            this.time=time;
            this.size=bytes;
            movie=MovieStore.accepts(name);
        }
        Entry(MtpObjectInfo info) {
            this(info.getObjectHandle(),info.getStorageId(),info.getName(),info.getCompressedSizeLong(),info.getDateCreated());
        }
        boolean matches(MtpObjectInfo info) {
            return info!=null && info.getStorageId()==storage && info.getObjectHandle()==handle
                && name.equals(MovieStore.clean(info.getName())) && size==info.getCompressedSizeLong()
                && time==info.getDateCreated();
        }
    }

    static boolean supported(String name) {
        return name!=null && (MovieStore.accepts(name)
            || name.matches("(?i).+\\.(jpg|jpeg|png|webp|heic|heif|hif|nef|nrw|dng|arw|cr2|cr3|raf|rw2|orf|pef|srw|tiff?)"));
    }
    static boolean camera(UsbDevice device) {
        if(device.getDeviceClass()==UsbConstants.USB_CLASS_STILL_IMAGE) return true;
        for(int i=0;i<device.getInterfaceCount();i++) {
            UsbInterface part=device.getInterface(i);
            if(part.getInterfaceClass()==UsbConstants.USB_CLASS_STILL_IMAGE ||
                (part.getInterfaceClass()==UsbConstants.USB_CLASS_VENDOR_SPEC &&
                    "MTP".equalsIgnoreCase(part.getName()))) return true;
        }
        return false;
    }

    private final MtpDevice mtp;
    CableImport(UsbManager manager,UsbDevice device) throws IOException {
        if(!manager.hasPermission(device) || !camera(device)) throw new IOException("请授权访问所选 USB 相机");
        UsbDeviceConnection connection=manager.openDevice(device);
        if(connection==null) throw new IOException("无法连接，请检查相机是否被其他应用占用");
        mtp=new MtpDevice(device);
        try {
            if(!mtp.open(connection)) throw new IOException("请切换至 MTP/PTP 模式后重试");
        } catch(IOException|RuntimeException failed) {
            connection.close();
            throw failed;
        }
    }
    @Override public void close() {mtp.close();}

    static void check(BooleanSupplier canceled) throws InterruptedIOException {
        if(canceled.getAsBoolean()) throw new InterruptedIOException("已停止 USB 导入");
    }

    List<Entry> catalog(BooleanSupplier canceled,IntConsumer progress) throws IOException {
        return catalog(mtp.getStorageIds(),(storage,parent)->mtp.getObjectHandles(storage,0,parent),
            mtp::getObjectInfo,canceled,progress);
    }

    static List<Entry> catalog(int[] stores,BiFunction<Integer,Integer,int[]> list,
                               IntFunction<MtpObjectInfo> describe,BooleanSupplier canceled,
                               IntConsumer progress) throws IOException {
        if(stores==null || stores.length==0) throw new IOException("请检查存储卡和机身解锁状态");
        ArrayList<Entry> entries=new ArrayList<>();
        Set<Integer> seen=new HashSet<>();
        for(int storage:stores) {
            // 部分相机在 parent=0 时只返回根目录（可能同时有文件和文件夹）。
            // 只补查没在首轮看到子项的目录，避免对正常的平铺列表逐层重复请求。
            ArrayDeque<Integer> parents=new ArrayDeque<>();
            Set<Integer> expanded=new HashSet<>();
            parents.add(0);
            while(!parents.isEmpty()) {
                check(canceled);
                int parent=parents.removeFirst();
                if(!expanded.add(parent)) continue;
                int[] handles=list.apply(storage,parent);
                if(parent==0 && (handles==null || handles.length==0)) {
                    parents.add(-1);
                    continue;
                }
                if(handles==null) {
                    if(parent!=-1 && !entries.isEmpty()) continue;
                    throw new IOException("无法读取存储卡目录，请检查相机连接");
                }
                ArrayList<Integer> folders=new ArrayList<>();
                for(int handle:handles) {
                    check(canceled);
                    if(handle==0 || handle==-1 || seen.contains(handle)) continue;
                    MtpObjectInfo info=describe.apply(handle);
                    if(info==null || info.getObjectHandle()!=handle) continue;
                    seen.add(handle);
                    if(parent==0) expanded.add(info.getParent());
                    if(info.getFormat()==MtpConstants.FORMAT_ASSOCIATION) {
                        folders.add(handle);
                    } else if(supported(info.getName()) && info.getCompressedSizeLong()>0) {
                        entries.add(new Entry(info));
                    }
                    if(seen.size()%50==0) progress.accept(entries.size());
                }
                for(int folder:folders) if(!expanded.contains(folder)) parents.add(folder);
            }
        }
        entries.sort((x,y)->Long.compare(y.time,x.time));
        return entries;
    }

    byte[] thumbnail(Entry item) {
        MtpObjectInfo info=mtp.getObjectInfo(item.handle);
        if(!item.matches(info) || info.getThumbCompressedSizeLong()<=0 || info.getThumbCompressedSizeLong()>3*1024*1024)
            return null;
        return mtp.getThumbnail(item.handle);
    }

    boolean download(Entry item,Library library,BooleanSupplier canceled,IntConsumer percent) throws IOException {
        check(canceled);
        if(item.size>=0xffffffffL || (!item.movie && item.size>Library.MAX_BYTES))
            throw new IOException("超出机身传输或照片大小限制，请使用文件或读卡器");
        if(item.size>library.inbox.getUsableSpace()) throw new IOException("剩余空间不足");
        if(!item.matches(mtp.getObjectInfo(item.handle))) throw new IOException("相机文件已变化，请重新选择");
        File tmp=File.createTempFile("cable-",".tmp",library.inbox);
        try {
            byte[] block=new byte[1024*1024];
            long offset=0;
            try(OutputStream output=new FileOutputStream(tmp)) {
                while(offset<item.size) {
                    check(canceled);
                    long count=Math.min(block.length,item.size-offset);
                    long n;
                    try {n=mtp.getPartialObject(item.handle,offset,count,block);}
                    catch(IOException|UnsupportedOperationException ex) {
                        if(offset!=0) throw new IOException("传输中断，未保存残缺文件",ex);
                        break;
                    }
                    if(n<=0 && offset==0) break;
                    if(n<=0 || n>count) throw new IOException("相机返回的文件长度不符");
                    output.write(block,0,(int)n);
                    offset+=n;
                    percent.accept((int)(100*offset/item.size));
                }
            }
            // 部分机型不支持分段读取，改由系统流式写入同一份临时文件。
            if(offset==0) {
                check(canceled);
                try(ParcelFileDescriptor fd=ParcelFileDescriptor.open(tmp,
                        ParcelFileDescriptor.MODE_READ_WRITE|ParcelFileDescriptor.MODE_TRUNCATE)) {
                    if(!mtp.importFile(item.handle,fd)) throw new IOException("USB 读取失败");
                }
            }
            check(canceled);
            if(!item.matches(mtp.getObjectInfo(item.handle))) throw new IOException("传输期间相机文件已变化");
            return accept(tmp,item,library,canceled);
        } finally {tmp.delete();}
    }

    static boolean accept(File tmp,Entry item,Library library,BooleanSupplier canceled) throws IOException {
        check(canceled);
        if(!tmp.getParentFile().equals(library.inbox) || Files.isSymbolicLink(tmp.toPath()) || !tmp.isFile()
            || !supported(item.name) || item.size<=0 || item.size!=tmp.length()
            || (!item.movie && item.size>Library.MAX_BYTES)) throw new IOException("USB 文件不完整或格式不支持");
        if(item.movie) return library.movies.receiveDownload(tmp,item.name,"",canceled);
        MessageDigest hash=Library.digester();
        try(InputStream input=new FileInputStream(tmp)) {
            byte[] block=new byte[512*1024];
            int n;
            while((n=input.read(block))!=-1) {
                check(canceled);
                hash.update(block,0,n);
            }
        }
        return library.accept(tmp,Library.hex(hash.digest()),item.name,-1,"",item.time,canceled).saved;
    }
}

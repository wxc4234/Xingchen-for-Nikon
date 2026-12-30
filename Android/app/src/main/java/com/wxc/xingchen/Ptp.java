package com.wxc.xingchen;

import java.io.*;
import java.net.*;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.function.*;
import javax.net.SocketFactory;

/** Nikon PTP/IP. One command transaction at a time, with an independent event socket. */
final class Ptp implements Closeable {
    static final int PORT=15740;
    static final int MIB=1024*1024, MAX=160*MIB;
    private static final int[] DELAYS={120,300,700};
    private static final String INVALID="相机响应不完整，已中止传输";
    private static final String UNSUPPORTED="相机当前模式未开放这项操作";
    private static final String REJECTED="机身拒绝连接，请关闭其他相机应用并检查机身的配对提示";
    private final SocketFactory factory;
    private final InetSocketAddress endpoint;
    private final UUID guid;
    private volatile Socket command,events;
    private volatile boolean closed;
    private DataInputStream input;
    private OutputStream output;
    private int next;
    private boolean session;
    private final byte[] buffer=new byte[128*1024];
    Device device;

    static final class Reply extends IOException {
        final int code;
        Reply(int status) {
            super(status==0x2019?"相机正忙，请稍后再试":status==0x2009?"照片已变化，请刷新相册":
                status==0x200f?"机身拒绝操作，请检查拍摄模式":status==0x2005||status==0x200a?UNSUPPORTED:
                String.format(Locale.US,"相机返回 0x%04X，请检查机身屏幕",status));
            code=status;
        }
    }
    static final class Data {
        final ByteBuffer b;
        Data(byte[] data) { b=ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN); }
        int left() { return b.remaining(); }
        ByteBuffer take(int n) throws IOException {
            if(n<0||left()<n) throw new IOException(INVALID);
            return b;
        }
        int u8() throws IOException { return take(1).get()&255; }
        int u16() throws IOException { return take(2).getShort()&65535; }
        int i32() throws IOException { return take(4).getInt(); }
        void skip(int count) throws IOException { take(count).position(b.position()+count); }
        String str() throws IOException {
            int length=u8()*2; byte[] raw=new byte[length];
            take(length).get(raw);
            return new String(raw,StandardCharsets.UTF_16LE).replace("\0","").trim();
        }
        Set<Integer> list(int size) throws IOException {
            int n=i32();
            if(n<0||n>500000||n>left()/size) throw new IOException(INVALID);
            Set<Integer> values=new LinkedHashSet<>();
            for(int i=0;i<n;i++) values.add(size==2?u16():i32());
            return values;
        }
        long scalar(int type) throws IOException {
            switch(type) {
                case 1:return take(1).get();
                case 2:return u8();
                case 3:return take(2).getShort();
                case 4:return u16();
                case 5:return i32();
                case 6:return Integer.toUnsignedLong(i32());
                default:throw new IOException(UNSUPPORTED);
            }
        }
    }
    static final class Device {
        final String model,version,serial;
        String peer="";
        final Set<Integer> ops,props;
        Device(byte[] bytes) throws IOException {
            Data d=new Data(bytes);d.skip(8);d.str();d.skip(2);
            ops=d.list(2);d.list(2);props=d.list(2);d.list(2);d.list(2);
            String manufacturer=d.str();
            model=d.str();version=d.str();serial=d.str();
            if(model.isEmpty()||!(manufacturer+" "+model).toUpperCase(Locale.ROOT).contains("NIKON"))
                throw new IOException("没有识别到尼康相机，请核对 Wi-Fi");
        }
        boolean has(int op) {return ops.contains(op);}
        String identity() {
            return serial.isEmpty()||serial.matches("(?i)0+|unknown|n/a")?peer:serial;
        }
        boolean live() {return has(0x9201)&&has(0x9202)&&has(0x9203);}
    }
    static final class Photo {
        final int id;
        final String name,date,key,ext,cameraKey;
        final long length;
        final boolean raw,movie;
        int sample=-1;
        byte[] thumb;
        Photo(int id,String name,String date,long length,String cameraKey) {
            this.id=id;this.name=name;this.date=date;this.length=length;this.cameraKey=cameraKey;
            ext=name.substring(name.lastIndexOf('.')+1).toUpperCase(Locale.ROOT);
            raw=Arrays.asList("NEF","NRW","DNG").contains(ext);
            movie=Arrays.asList("MOV","MP4","M4V").contains(ext);
            key=cameraKey+"|"+id+"|"+date+"|"+length+"|"+name;
        }
        boolean matches(int format) {
            if (format==2) return Arrays.asList("JPG","JPEG","HIF","HEIC","HEIF").contains(ext);
            return format==0 || format==1 && raw || format==3 && movie;
        }
        boolean receives(int format) {
            // 「全部」浏览包含视频，既有的「全部照片」自动传输仍只接收照片。
            return movie ? format==3 : matches(format);
        }
        boolean waitingForSize() {return length==0 || length==0xffffffffL;}
        static Photo parse(byte[] bytes,int id,String camera,boolean includePending) throws IOException {
            Data d=new Data(bytes);
            int store=d.i32(),format=d.u16();d.skip(2);
            long length=Integer.toUnsignedLong(d.i32());d.skip(40);
            String name=new File(d.str().replace('\\','/')).getName();
            String date=d.left()>0?d.str():"";
            if(format==0x3001||(!includePending && length==0)||!name.matches("(?i).+\\.(jpg|jpeg|hif|heic|heif|nef|nrw|dng|tif|tiff|png|mov|mp4|m4v)")) return null;
            return new Photo(id,name,date,length,camera+"|"+store);
        }
    }
    static final class Property {
        static final int[] ORDER={0x5007,0xd100,0x500d,0x500f,0x5010,0x5005,0x500e,0x500a,0x500b,0x5001};
        static final String[] NAMES={"光圈","快门","快门","ISO","曝光补偿","白平衡","拍摄模式","对焦模式","测光","电量"};
        final int id,type;
        final long current;
        final boolean writable;
        final List<Long> values;
        Property(int id,int type,long value,boolean writable,List<Long> list) {
            this.id=id;this.type=type;this.current=value;
            this.values=Collections.unmodifiableList(new ArrayList<>(list));
            this.writable=writable&&id!=0x5001&&!list.isEmpty()&&!name().isEmpty();
        }
        String name() {
            for(int i=0;i<ORDER.length;i++) if(ORDER[i]==id) return NAMES[i];
            return "";
        }
        static Property parse(int id,byte[] data) throws IOException {
            Data d=new Data(data);
            if(d.u16()!=id) throw new IOException(INVALID);
            int type=d.u16();boolean writable=d.u8()==1;
            d.scalar(type);long current=d.scalar(type);
            int form=d.u8();
            Set<Long> allowed=new LinkedHashSet<>();
            if(form==2) {
                int count=d.u16();
                if(count>4096) throw new IOException(INVALID);
                for(int i=0;i<count;i++) allowed.add(d.scalar(type));
            } else if(form==1) {
                long begin=d.scalar(type),end=d.scalar(type),step=d.scalar(type);
                if(step>0&&end>=begin&&(end-begin)/step<4096)
                    for(long v=begin;v<=end;v+=step) allowed.add(v);
            }
            return new Property(id,type,current,writable,new ArrayList<>(allowed));
        }
        byte[] encode(long value) throws IOException {
            if(!writable||!values.contains(value)||type<1||type>6) throw new IOException(UNSUPPORTED);
            return Arrays.copyOf(le(8).putLong(value).array(),1<<((type-1)/2));
        }
        String format(long v) {
            switch(id) {
                case 0x5001:return v+"%";
                case 0x5007:return v<=0?"自动":"f/"+num(v/100.0);
                case 0x500f:return v==0||v==65535?"自动":Long.toString(v);
                case 0x5010:return String.format(Locale.US,"%+.1f EV",v/1000.0);
                case 0x500d:
                    if(v==0xffffffffL) return "Bulb";
                    if(v==0) return "自动";
                    return v<10000?"1/"+Math.round(10000.0/v):num(v/10000.0)+" s";
                case 0xd100:
                    if(v==0xffffffffL) return "Bulb";
                    long a=v>>>16,b=v&65535;
                    if(b!=0) return b==1?a+" s":a+"/"+b;
                    break;
                case 0x5005:
                    if(v==0x8010) return "阴天";
                    if(v==0x8011) return "背阴";
                    if(v>=2&&v<=7) return new String[]{"自动","一键","日光","荧光灯","白炽灯","闪光灯"}[(int)v-2];
                    break;
                case 0x500e:if(v>=1&&v<=4) return new String[]{"M 手动","P 程序","A 光圈优先","S 快门优先"}[(int)v-1];break;
                case 0x500a:
                    if(v==0x8010) return "AF-S";
                    if(v==0x8011) return "AF-C";
                    if(v>=1&&v<=3)return new String[]{"手动","自动","微距"}[(int)v-1];break;
                case 0x500b:if(v>=1&&v<=4)return new String[]{"平均","中央重点","多区","点测光"}[(int)v-1];break;
            }
            return Long.toString(v);
        }
        private static String num(double d) {return String.format(Locale.US,"%.2f",d).replaceFirst("\\.?0+$","");}
    }

    Ptp(SocketFactory factory,InetSocketAddress endpoint,UUID guid) {
        this.factory=factory;this.endpoint=endpoint;this.guid=guid;
    }
    static ByteBuffer le(int n) {return ByteBuffer.allocate(n).order(ByteOrder.LITTLE_ENDIAN);}
    private static void send(OutputStream out,int kind,byte[] data) throws IOException {
        out.write(le(8).putInt(data.length+8).putInt(kind).array());out.write(data);out.flush();
    }
    private static int integer(DataInputStream in) throws IOException { return Integer.reverseBytes(in.readInt()); }
    private static int word(DataInputStream in) throws IOException { return Short.reverseBytes(in.readShort())&0xffff; }
    private static byte[] initial(DataInputStream in,int expected) throws IOException {
        int length=integer(in),kind=integer(in);
        if(length<8||length>65536||kind!=expected) throw new IOException(REJECTED);
        byte[] data=new byte[length-8];in.readFully(data);return data;
    }
    private Socket socket(boolean event) throws IOException {
        Socket s=factory.createSocket();
        if(event) events=s;else command=s;
        if(closed){s.close();throw new EOFException();}
        s.setTcpNoDelay(true);s.setKeepAlive(true);s.setSoTimeout(10000);s.connect(endpoint,5500);
        return s;
    }
    Device open(Runnable lost,IntConsumer activity) throws IOException {
        try {
            Socket cmd=socket(false);
            input=new DataInputStream(new BufferedInputStream(cmd.getInputStream(),65536));
            output=new BufferedOutputStream(cmd.getOutputStream());
            byte[] name="星辰\0".getBytes(StandardCharsets.UTF_16LE);
            ByteBuffer init=ByteBuffer.allocate(20+name.length);
            init.putLong(guid.getMostSignificantBits()).putLong(guid.getLeastSignificantBits());
            init.put(name).order(ByteOrder.LITTLE_ENDIAN).putInt(0x10000);
            send(output,1,init.array());
            byte[] ack=initial(input,2);
            int number=new Data(ack).i32();
            Socket ev=socket(true);
            DataInputStream ein=new DataInputStream(new BufferedInputStream(ev.getInputStream()));
            OutputStream eout=ev.getOutputStream();
            send(eout,3,le(4).putInt(number).array());initial(ein,4);
            ev.setSoTimeout(0);
            Thread monitor=new Thread(()->{
                try {
                    while(!closed) {
                        int len=integer(ein),type=integer(ein);
                        if(len<8||len>65536) throw new IOException(INVALID);
                        byte[] payload=new byte[len-8];ein.readFully(payload);
                        if(type==13) send(eout,14,new byte[0]);
                        else if(type==8 && payload.length>=6) {
                            Data event=new Data(payload);
                            int code=event.u16();event.skip(4);
                            if(code==0x4002&&event.left()>=4) activity.accept(event.i32());
                        } else if(type!=14) throw new IOException(INVALID);
                    }
                } catch(IOException ex) { if(!closed){close();lost.run();} }
            },"Nikon-events");
            monitor.setDaemon(true);monitor.start();
            Device info=new Device(call(0x1001));
            if(ack.length>=20) {
                for(int j=5;j<20;j++) if(ack[j]!=ack[4]) {
                    info.peer=Base64.getEncoder().encodeToString(Arrays.copyOfRange(ack,4,20));break;
                }
            }
            call(0x1002,1);
            session=true; device=info;
            if(info.has(0x90ca)) {
                try { info.props.addAll(new Data(call(0x90ca)).list(2)); }
                catch(Reply optional) { /* Some firmware restricts vendor descriptors by mode. */ }
            }
            cmd.setSoTimeout(20000);
            return info;
        } catch(IOException e) { close(); throw e; }
    }
    boolean alive() {return !closed;}
    @Override public void close() {
        closed=true;
        for(Socket s:new Socket[]{command,events}) if(s!=null) try{s.close();}catch(IOException ignored){}
    }
    void end() {
        if(!closed&&session) try {call(0x1003);}catch(IOException ignored){}
        close();
    }
    byte[] call(int op,int... params) throws IOException { return request(op,8*1024*1024,null,params); }
    private void retry(Reply e,int tries) throws IOException {
        if(e.code!=0x2019||tries>=DELAYS.length||closed) throw e;
        try {Thread.sleep(DELAYS[tries]);}
        catch(InterruptedException interrupted) {Thread.currentThread().interrupt();throw new InterruptedIOException();}
    }
    private byte[] request(int op,int limit,byte[] data,int... params) throws IOException {
        for(int attempt=0;;attempt++) {
            ByteArrayOutputStream collected=new ByteArrayOutputStream();
            try {
                transact(op,params,data,limit,collected);
                return collected.toByteArray();
            } catch(Reply busy) {
                // 只读且明确回复设备忙才退避，快门、对焦、参数写入绝不重放。
                if(data!=null||!(op==0x1004||op==0x1007||op==0x1008||op==0x100a||op==0x90c4||op==0x1014||op==0x101b)) throw busy;
                retry(busy,attempt);
            }
        }
    }

    // 所有事务串行执行。边接收边写磁盘，即使机身只支持整张下载，也不在内存中保留整份 NEF。
    private synchronized int transact(int op,int[] params,byte[] data,int limit,OutputStream sink) throws IOException {
        if(closed) throw new IOException("相机已断开");
        if(device!=null && !device.has(op) && op!=0x1003) throw new Reply(0x2005);
        try {
            int id=session?++next:0;
            ByteBuffer body=le(10+params.length*4);
            body.putInt(data==null?1:2).putShort((short)op).putInt(id);
            for(int value:params) body.putInt(value);
            send(output,6,body.array());
            if(data!=null) {
                send(output,9,le(12).putInt(id).putLong(data.length).array());
                send(output,12,le(4+data.length).putInt(id).put(data).array());
            }
            boolean started=false,done=false;
            long size=-1;
            int count=0;
            byte[] bytes=buffer;
            while(true) {
                int length=integer(input),type=integer(input);
                if(length<8||length>Math.max(128,limit+12)) throw new IOException(INVALID);
                if(type==13&&length==8) { send(output,14,new byte[0]);continue; }
                if(type==14&&length==8) continue;
                if(type==7) {
                    if(length<14 || length>34 || (length-14)%4!=0) throw new IOException(INVALID);
                    int status=word(input);
                    if(integer(input)!=id) throw new IOException(INVALID);
                    input.readFully(bytes,0,length-14);
                    if(status!=0x2001) throw new Reply(status);
                    if(started && (!done||size!=-1 && size!=count)) throw new IOException(INVALID);
                    return count;
                }
                if(length<12||integer(input)!=id||done) throw new IOException(INVALID);
                if(type==9) {
                    if(started||length!=20) throw new IOException(INVALID);
                    size=Long.reverseBytes(input.readLong());started=true;
                    if(size< -1 || size>limit) throw new IOException(INVALID);
                } else if(type==10||type==12) {
                    int left=length-12;
                    if(!started||left>limit-count||size!=-1 && count+left>size) throw new IOException(INVALID);
                    while(left>0) {
                        int n=Math.min(bytes.length,left);
                        input.readFully(bytes,0,n);sink.write(bytes,0,n);count+=n;left-=n;
                    }
                    done=type==12;
                } else throw new IOException(INVALID);
            }
        } catch(Reply e) { throw e; }
        catch(IOException ex) { close();throw ex; }
    }

    List<Integer> handles() throws IOException {
        Set<Integer> stores=new Data(call(0x1004)).list(4);
        if(stores.size()>64) throw new IOException(INVALID);
        Set<Integer> keys=new LinkedHashSet<>();
        for(int store:stores) if(store!=0&&store!=-1) {
            keys.addAll(new Data(call(0x1007,store,0,0)).list(4));
            if(keys.size()>500000) throw new IOException(INVALID);
        }
        List<Integer> out=new ArrayList<>(keys);
        out.sort((a,b)->Integer.compareUnsigned(b,a));
        return out;
    }

    Photo photo(int id) throws IOException {return photo(id,false);}
    Photo photo(int id,boolean includePending) throws IOException {
        return Photo.parse(call(0x1008,id),id,device.model+"|"+device.identity(),includePending);
    }
    byte[] thumbnail(int id) throws IOException {
        if(device.has(0x100a)) {
            try { return request(0x100a,4*1024*1024,null,id); } catch(Reply ignored) {}
        }
        return request(0x90c4,6*1024*1024,null,id);
    }
    byte[] largeThumbnail(int id) throws IOException {
        return request(0x90c4,12*MIB,null,id);
    }
    // 用实际字节数推进。快速换片时只等已发的这一段，不能中途放弃 PTP 响应。
    byte[] region(Photo photo,int offset,int size,BooleanSupplier canceled) throws IOException {
        if(offset<0 || size<=0 || size>24*MIB || size>photo.length-offset) throw new IOException(INVALID);
        byte[] result=new byte[size];
        for(int n=0;n<size;) {
            if(canceled.getAsBoolean()) throw new InterruptedIOException();
            int count=Math.min(MIB,size-n);
            byte[] part=request(0x101b,count,null,photo.id,offset+n,count);
            if(part.length==0 || part.length>count) throw new IOException(INVALID);
            System.arraycopy(part,0,result,n,part.length);
            n+=part.length;
        }
        return result;
    }
    Property read(int property) throws IOException {
        if(!device.props.contains(property)) throw new Reply(0x200a);
        return Property.parse(property,call(0x1014,property));
    }
    Property set(int property,long value) throws IOException {
        Property before=read(property);
        request(0x1016,4096,before.encode(value),property);
        Property after=read(property);
        if(after.current!=value) throw new IOException("相机未采用该数值，请检查拍摄模式");
        return after;
    }
    void shoot() throws IOException {
        // 快门命令只发送一次，无法确认时不自动重发。
        if(device.has(0x9207)) call(0x9207,-2,0);else call(0x100e,0,0);
    }
    static final class LiveArea {
        final int x,y,width,height;
        LiveArea(int x,int y,int width,int height) {
            this.x=x; this.y=y; this.width=width; this.height=height;
        }
        static LiveArea read(byte[] data,int header,int jpegWidth,int jpegHeight) {
            if (jpegWidth<80 || jpegHeight<80) return null;
            // Nikon 坐标按大端读取，只有取景 JPEG 与窗口范围同时有效才能移动焦点。
            ByteBuffer input = ByteBuffer.wrap(data).order(ByteOrder.BIG_ENDIAN);
            for (int base:new int[]{0,12}) {
                if (Math.min(data.length,header)<base+16) continue;
                input.position(base);
                if (input.getChar()!=jpegWidth || input.getChar()!=jpegHeight) continue;
                int wholeW=input.getChar(),wholeH=input.getChar(),w=input.getChar(),h=input.getChar();
                int x=input.getChar()-w/2,y=input.getChar()-h/2;
                if (x<0 || y<0 || w<32 || h<32 || wholeW>32768 || wholeH>32768 ||
                    x+w>wholeW || y+h>wholeH || Math.abs((double)w/h*jpegHeight/jpegWidth-1)>=.15) continue;
                return new LiveArea(x,y,w,h);
            }
            return null;
        }
        int[] point(float u,float v) {
            if (!(u>=0 && u<=1 && v>=0 && v<=1)) return null;
            return new int[]{x+Math.min(width-1,(int)(u*width)),y+Math.min(height-1,(int)(v*height))};
        }
    }

    static final class LiveFrame {
        final byte[] header, jpeg;
        LiveFrame(byte[] data,int start,int end) {
            header=Arrays.copyOf(data,Math.min(start,32));
            jpeg=Arrays.copyOfRange(data,start,end);
        }
    }

    LiveFrame liveFrame() throws IOException {
        byte[] data=call(0x9203);
        int start=-1,end=-1;
        for(int i=0;i+2<data.length;i++) if(data[i]==-1&&data[i+1]==-40&&data[i+2]==-1) {start=i;break;}
        for(int i=data.length-1;i>0;i--) if(data[i-1]==-1&&data[i]==-39) {end=i+1;break;}
        if(start<0||end<start+6) throw new IOException("机身没有返回有效的取景画面");
        return new LiveFrame(data,start,end);
    }

    // 只在最新一张的 RAW + JPEG 配对内回退。写卡未完成时保留重试机会。
    static List<Photo> reviewCandidates(List<Photo> files) {
        Photo latest=null;
        for(Photo item:files) {
            if(item.movie) continue;
            if(latest==null || item.date.compareTo(latest.date)>0 ||
                (item.date.equals(latest.date) && Integer.compareUnsigned(item.id,latest.id)>0)) latest=item;
        }
        List<Photo> candidates=new ArrayList<>();
        if(latest==null) return candidates;
        String name=latest.name.substring(0,latest.name.lastIndexOf('.')+1);
        for(Photo item:files) {
            if(!item.movie && !item.waitingForSize() && latest.date.equals(item.date)
                && name.equalsIgnoreCase(item.name.substring(0,item.name.lastIndexOf('.')+1))) candidates.add(item);
        }
        candidates.sort((a,b)->a.raw==b.raw ? Integer.compareUnsigned(b.id,a.id) : a.raw?1:-1);
        return candidates;
    }

    Photo latestPhoto(Set<Integer> before) throws IOException {
        List<Photo> added=new ArrayList<>();
        int inspected=0;
        for (int handle:handles()) {
            if (before.contains(handle)) continue;
            if (++inspected>8) break;
            Photo item=photo(handle,true);
            if (item!=null) added.add(item);
        }
        for (Photo item:reviewCandidates(added)) {
            try {
                item.thumb=thumbnail(item.id);
                if (item.thumb!=null && item.thumb.length>0) return item;
            } catch (Reply unavailable) { }
        }
        return null;
    }

    // 只记录机身回复成功的偏移量。强退后丢弃未确认的末段，再向机身核对尾部。
    static File checkpoint(File file) {return new File(file.getPath()+".offset");}
    static long verified(File file) {
        File marker=checkpoint(file);
        if(!marker.exists()) return file.length();
        try(DataInputStream in=new DataInputStream(new FileInputStream(marker))) {
            long n=in.readLong();
            return n>=0 && n<=file.length()?n:0;
        } catch(IOException ex) {return 0;}
    }
    private int receive(int op,int[] args,File file,RandomAccessFile dst,long position,int length,
                        LongConsumer progress,BooleanSupplier pause) throws IOException {
        File marker=checkpoint(file);
        try(DataOutputStream output=new DataOutputStream(new FileOutputStream(marker))) {output.writeLong(position);}
        OutputStream sink=chunkSink(dst,position,progress);
        for(int attempt=0;;attempt++) {
            if(pause.getAsBoolean()) return -1;
            try {
                int n=transact(op,args,null,length,sink);
                if(op==0x1009&&n!=length) throw new IOException(INVALID);
                marker.delete();
                return n;
            } catch(IOException ex) {
                dst.setLength(position);dst.seek(position);
                progress.accept(position);
                if(!(ex instanceof Reply)) throw ex;
                retry((Reply)ex,attempt);
                // 忙碌响应通常无数据，也必须把重新读的计数从当前段首开始。
                sink=chunkSink(dst,position,progress);
            }
        }
    }
    private OutputStream chunkSink(RandomAccessFile dst,long position,LongConsumer progress) {
        return new OutputStream() {
            int count;
            @Override public void write(int value) throws IOException {dst.write(value);count++;}
            @Override public void write(byte[] bytes,int offset,int len) throws IOException {
                dst.write(bytes,offset,len);count+=len;
                if(count/262144!=(count-len)/262144) progress.accept(position+count);
            }
        };
    }
    boolean download(Photo p,File file,LongConsumer progress,BooleanSupplier pause) throws IOException {
        if(p.movie) {
            if(p.length<=0 || p.length>=0xffffffffL) throw new IOException("相机未提供准确的视频长度，请使用 USB 或读卡器");
        } else if(p.length<=0||p.length>MAX) throw new IOException("超过 160 MiB，请使用读卡器导入");
        Photo check=photo(p.id);
        if(check==null||!check.key.equals(p.key)) throw new IOException("相机文件已变更，请重新选片");
        if(pause.getAsBoolean()) return false;
        try(RandomAccessFile dst=new RandomAccessFile(file,"rw")) {
            if(device.has(0x101b)) {
                try {
                    long done=verified(file);
                    if(done>p.length||p.date.isEmpty()) done=0;
                    if(done>0) {
                        int verify=(int)Math.min(16384,done);
                        dst.seek(done-verify);
                        byte[] tail=new byte[verify];
                        dst.readFully(tail);
                        byte[] real=request(0x101b,verify,null,p.id,(int)(done-verify),verify);
                        if(!Arrays.equals(tail,real)) done=0;
                    }
                    dst.setLength(done);dst.seek(done);progress.accept(done);
                    int window=2*MIB,cap=8*MIB;
                    while(done<p.length) {
                        if(pause.getAsBoolean()) return false;
                        int wanted=(int)Math.min(window,p.length-done),count;
                        long start=System.nanoTime();
                        try {
                            count=receive(0x101b,new int[]{p.id,(int)done,wanted},file,dst,done,wanted,progress,pause);
                        } catch(Reply e) {
                            if(e.code!=0x201d) throw e;
                            count=0;
                        }
                        if(count<0) return false;
                        if(count==0) {
                            if(window<=MIB) throw new Reply(0x201d);
                            window=cap=Math.min(2*MIB,window/2);
                            continue;
                        }
                        long elapsed=(System.nanoTime()-start)/1_000_000;
                        if(elapsed>1400) window=Math.max(MIB,window/2);
                        else if(count==window&&elapsed<480) window=Math.min(cap,window*2);
                        done+=count;progress.accept(done);
                    }
                    checkpoint(file).delete();
                    return true;
                } catch(Reply e) {
                    if(e.code!=0x2005&&e.code!=0x201d) throw e;
                }
            }
            if(pause.getAsBoolean()) return false;
            if(p.length>MAX) throw new IOException("机身不支持大文件分段，请使用 USB 或读卡器");
            dst.setLength(0);dst.seek(0);progress.accept(0);
            int n=receive(0x1009,new int[]{p.id},file,dst,0,(int)p.length,progress,pause);
            if(n<0) return false;
            progress.accept(n);
            return true;
        }
    }
}

package com.wxc.xingchen;

import java.nio.*;
import java.util.*;

/** 从有界的 TIFF 目录提取 JPEG 区间。不把机身返回的长度直接交给内存分配。 */
final class NefIndex {
    static final int HEADER=256*1024;
    int orientation=1;
    final List<int[]> previews=new ArrayList<>();
    private static int word(ByteBuffer b,int n) { return b.getShort(n)&0xffff; }

    static NefIndex read(byte[] data,long fileSize) {
        if(data.length<8||data.length>HEADER||data.length>fileSize) return null;
        boolean little=data[0]=='I'&&data[1]=='I';
        if(!little && (data[0]!='M'||data[1]!='M')) return null;
        ByteBuffer b=ByteBuffer.wrap(data).order(little?ByteOrder.LITTLE_ENDIAN:ByteOrder.BIG_ENDIAN);
        if(word(b,2)!=42) return null;
        NefIndex index=new NefIndex();
        boolean oriented=false;
        Set<Integer> seen=new HashSet<>();
        ArrayDeque<Integer> list=new ArrayDeque<>();
        list.add(b.getInt(4));
        while(!list.isEmpty()&&seen.size()<24) {
            int base=list.removeFirst();
            if(base<8||base>data.length-2||!seen.add(base)) continue;
            int count=word(b,base);
            if(count>512||base+2+12*count>data.length) continue;
            int start=0,size=0;
            boolean jpeg=true;
            for(int j=0;j<count;j++) {
                int pos=base+2+12*j,tag=word(b,pos),kind=word(b,pos+2),n=b.getInt(pos+4);
                if(kind!=3&&kind!=4&&kind!=13) continue;
                int value=kind==3?word(b,pos+8):b.getInt(pos+8);
                if(tag==0x14a&&kind!=3&&n>0&&n<=24&&list.size()+n<=48) {
                    if(n==1) list.add(value);
                    else if(value>=8&&value<=data.length-4*n) {
                        for(int k=0;k<n;k++) list.add(b.getInt(value+k*4));
                    }
                }
                if(n!=1) continue;
                if(tag==0x112&&!oriented&&value>=1&&value<=8) {index.orientation=value;oriented=true;}
                if(tag==0x103) jpeg=value==6||value==7;
                if(tag==0x201) start=value;
                if(tag==0x202) size=value;
            }
            if(jpeg&&start>=8&&size>=32768&&size<=24*1024*1024&&start<=fileSize-size&&start<=Integer.MAX_VALUE-size) {
                index.previews.add(new int[]{start,size});
            }
        }
        index.previews.sort(Comparator.comparingInt(p->p[1]));
        return index;
    }

    // MakerNote 中的额外 JPEG 只在已读头部查找，不在传感器数据里扫描。
    static byte[] gridJpeg(byte[] data) {
        int limit=Math.min(HEADER,data.length),tries=0;
        for(int i=0;i+2<limit&&tries<12;i++) {
            if(data[i]!=-1||data[i+1]!=-40||data[i+2]!=-1) continue;
            tries++;
            for(int j=i+3;j+1<limit;j++) {
                if(data[j]==-1&&data[j+1]==-39) {
                    if(j-i>16000) return Arrays.copyOfRange(data,i,j+2);
                    break;
                }
            }
        }
        return null;
    }
}

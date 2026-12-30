package com.wxc.xingchen;

import android.graphics.Color;
import android.graphics.Matrix;
import org.json.JSONArray;
import org.json.JSONException;
import java.util.Arrays;

final class ProColor {
    static final String[] NAMES = {"红","橙","黄","绿","青","蓝","紫","洋红"};
    static final String[] CHANNELS = {"总曲线","红","绿","蓝"};
    static final String[] GRADES = {"阴影","中间调","高光"};
    static final int[] ANCHORS = {0,30,60,120,180,225,275,320,360};
    static final int SIDE = 17;
    // 8 组 HSL、4 组曲线、3 组分级、平衡、去朦胧和纹理。黑白场索引 44、45 对应原调节的黑点和白点。
    final int[] values = new int[48];

    ProColor copy() {
        ProColor copy = new ProColor();
        System.arraycopy(values, 0, copy.values, 0, values.length);
        return copy;
    }
    boolean empty() {
        for (int i=0; i<47; i++) {
            if ((i==36 || i==38 || i==40 || i==42 || i==44 || i==45)) continue;
            if (values[i] != 0) return false;
        }
        return true;
    }
    boolean same(ProColor other) { return other != null && Arrays.equals(values, other.values); }

    static ProColor read(JSONArray source) {
        if (source == null || source.length() != 48) return null;
        ProColor result = new ProColor();
        for (int i=0;i<48;i++) {
            Object value = source.opt(i);
            if (!(value instanceof Number)) return null;
            double x = ((Number) value).doubleValue();
            if (x != (int) x || x < -100 || x > 359) return null;
            // Android 黑白场由基础滑杆存储，不允许将它们夹带进专业配方。
            if ((i==44 || i==45) && x!=0) return null;
            result.values[i]=(int) x;
        }
        for (int i=0;i<48;i++) {
            if (result.values[i]<result.min(i) || result.values[i]>result.max(i)) return null;
        }
        return result;
    }

    int min(int i) {
        if (i>=24 && i<36) return i%3==0 ? -24 : values[i-1]-24;
        return (i>=36 && i<42) || i==47 ? 0 : -100;
    }
    int max(int i) {
        if (i>=24 && i<36) return i%3==2 ? 24 : values[i+1]+24;
        return i==47 ? 1 : (i>=36 && i<42 && i%2==0 ? 359 : 100);
    }
    private static double unit(double x) { return Math.max(0, Math.min(1,x)); }
    private static int band(double hue) {
        for (int i=0;i<8;i++) if (hue < ANCHORS[i+1]) return i;
        return 7;
    }
    static int nearest(int pixel) {
        float[] hsv = new float[3];
        Color.colorToHSV(pixel,hsv);
        int i=band(hsv[0]);
        return hsv[0]-ANCHORS[i] < ANCHORS[i+1]-hsv[0] ? i : (i+1)%8;
    }
    private double curve(double x, int start) {
        double p=unit(x)*4;
        int i=Math.min(3,(int)p);
        double f=p-i, a=i==0?0:values[start+i-1]*.01, b=i==3?0:values[start+i]*.01;
        return p*.25 + a*(1-f) + b*f;
    }
    private static double wave(double hue,int k) {
        int offset=k==0 ? 0 : k==1 ? 4 : 2;
        return unit(Math.abs((hue/60+offset+6)%6-3)-1);
    }
    private double amount(int index, int component, double f) {
        return (values[index*3+component]*(1-f)+values[((index+1)%8)*3+component]*f)*.01;
    }
    // 和 iOS 使用相同的 sRGB 采样顺序。遮罩、纹理、裁切都不合并进三维查找表。
    float[] table() {return table(null,1,true);}
    float[] table(float[] input,double mix,boolean protect) {
        float[] output = new float[SIDE*SIDE*SIDE*3];
        double[][] wheel = new double[3][3];
        for (int i=0;i<3;i++) {
            int h=values[36+i*2];
            double lum=wave(h,0)*.2126+wave(h,1)*.7152+wave(h,2)*.0722;
            for (int k=0;k<3;k++) wheel[i][k]=(wave(h,k)-lum)*values[37+2*i]*.003;
        }
        double[] v=new double[3];
        double haze=values[43]*.003;
        int pos=0;
        for (int b=0;b<SIDE;b++) for (int g=0;g<SIDE;g++) for (int r=0;r<SIDE;r++) {
            double d=SIDE-1;
            if(input==null) {v[0]=r/d; v[1]=g/d; v[2]=b/d;}
            else {v[0]=input[pos];v[1]=input[pos+1];v[2]=input[pos+2];}
            double mx=Math.max(v[0],Math.max(v[1],v[2])),mn=Math.min(v[0],Math.min(v[1],v[2])),diff=mx-mn;
            double hue=0;
            if (diff>.00001) {
                double section=mx==v[0]?(v[1]-v[2])/diff:mx==v[1]?(v[2]-v[0])/diff+2:(v[0]-v[1])/diff+4;
                hue=(section<0?section+6:section)*60;
                int i=band(hue);
                double t=(hue-ANCHORS[i])/(ANCHORS[i+1]-ANCHORS[i]),f=t*t*(3-2*t);
                double l=(mx+mn)/2,s=diff/Math.max(.00001,1-Math.abs(2*l-1));
                double light=unit(l+amount(i,2,f)*Math.min(.28,diff*.7));
                double chroma=unit(s*(1+amount(i,1,f)))*(1-Math.abs(2*light-1));
                for (int k=0;k<3;k++) v[k]=wave(hue+amount(i,0,f)*40,k)*chroma+light-chroma/2;
            }
            for (int k=0;k<3;k++) {
                double c=curve(curve(v[k],24),27+3*k);
                v[k]=c+haze*(c-.52);
            }
            double y=unit(v[0]*.2126+v[1]*.7152+v[2]*.0722);
            double p=y-values[42]*.0025, low=unit((.5-p)*2.4), high=unit((p-.5)*2.4);
            double skin=protect && values[47]==0?unit((39-Math.abs(hue-26))/22)*unit(diff*8):0;
            for (int k=0;k<3;k++) {
                double tint=wheel[0][k]*low+wheel[1][k]*(1-low-high)+wheel[2][k]*high;
                double styled=unit(v[k]+(v[k]-y)*haze*.35+tint*(1-.7*skin)*Math.min(1,7*Math.min(y,1-y)));
                double identity=(k==0?r:k==1?g:b)/d;
                output[pos++]=(float)(identity*(1-mix)+styled*mix);
            }
        }
        return output;
    }

    static Matrix perspective(int w,int h,int vertical,int horizontal) {
        float x=vertical*.0025f,y=horizontal*.0025f;
        float a=Math.max(0,x)*w,b=Math.max(0,-x)*w,l=Math.max(0,y)*h,r=Math.max(0,-y)*h;
        float[] from={a,l, w-a,r, w-b,h-r, b,h-l}, to={0,0, w,0, w,h, 0,h};
        Matrix m=new Matrix();
        m.setPolyToPoly(from,0,to,0,4);
        return m;
    }
}

package com.wxc.xingchen;

import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.RectF;
import java.io.IOException;
import java.util.*;

// 与 iOS 使用相同的归一化统计。只在相似连拍内比较，无法取样的原件不参与推荐。
final class FrameReview {
    final Shot shot;
    int detail,clipped,people,checked,closed;
    int[] signature;
    FrameReview(Shot shot) { this.shot = shot; }
    int score() { return detail-Math.min(45,clipped*2)-35*closed+Math.min(9,3*(checked-closed)); }
    String summary() { return signature==null ? "" : "清晰度 "+detail+" · 明暗溢出 "+clipped+"%"; }
    String eyes() {
        if (signature==null) return "无法读取，请单独检查";
        if (people==0) return "未检出清晰人脸";
        if (closed>0) return closed+" 人疑似闭眼";
        return checked==people ? people+" 人未见明显闭眼" : "部分眼睛无法判断";
    }

    static FrameReview measure(Shot shot,Bitmap image,SceneVision vision) throws IOException {
        FrameReview result = new FrameReview(shot);
        Bitmap sample = Engine.fit(image,448);
        int w=sample.getWidth(),h=sample.getHeight(),n=w*h;
        if (w<6 || h<6) throw new IOException("照片太小");
        int[] y = new int[n], areas = new int[64], signature = new int[66];
        sample.getPixels(y,0,w,0,0,w,h);
        if (sample!=image) sample.recycle();
        int sum=0,red=0,blue=0,blown=0;
        for (int i=0;i<n;i++) {
            int r = Color.red(y[i]),g = Color.green(y[i]),b = Color.blue(y[i]);
            y[i] = (r*54+g*183+b*19)>>8;
            int block = (i%w)*8/w + (i/w)*8/h*8;
            areas[block]++;
            signature[block]+=y[i];
            sum+=y[i];
            red+=r-g;
            blue+=b-g;
            if (y[i]<5 || y[i]>250) blown++;
        }
        for (int i=0;i<64;i++) signature[i] = signature[i]/Math.max(1,areas[i])-sum/n;
        signature[64]=red/n;
        signature[65]=blue/n;
        result.signature=signature;
        result.clipped=100*blown/n;
        List<RectF> boxes = new ArrayList<>();
        try {
            for (SceneVision.Face face : vision.faces(image)) {
                result.people++;
                Boolean closed = face.closed();
                if (closed!=null) result.checked++;
                if (Boolean.TRUE.equals(closed)) result.closed++;
                RectF box = face.box;
                float sx = w/(float)image.getWidth(),sy = h/(float)image.getHeight();
                boxes.add(new RectF(box.left*sx,box.top*sy,box.right*sx,box.bottom*sy));
            }
        } catch (IOException | RuntimeException | LinkageError unavailable) {
            // 检测器不可用时仍可比较清晰度。未知眼部状态不作为闭眼处理。
        }
        int near=0,far=0,faceNear=0,faceFar=0;
        for (int row=2;row<h-2;row+=2) for (int col=2;col<w-2;col+=2) {
            int i = row*w+col;
            int a = Math.abs(y[i+1]-y[i-1])+Math.abs(y[i+w]-y[i-w]);
            int b = Math.abs(y[i+2]-y[i-2])+Math.abs(y[i+2*w]-y[i-2*w]);
            if (a+b<32) continue;
            a=Math.min(a,200);
            b=Math.min(b,200);
            near+=a;
            far+=b;
            for (RectF box : boxes) if (box.contains(col,row)) {
                faceNear+=a;
                faceFar+=b;
                break;
            }
        }
        result.detail = focus(near,far);
        if (faceFar>1400) result.detail = (result.detail+2*focus(faceNear,faceFar))/3;
        return result;
    }
    private static int focus(int a,int b) {
        return Math.min(100,Math.max(0,(int)((a/(double)Math.max(200,b)-.44)*186)));
    }
    private static double aspect(Shot p) {
        return p.rotated() ? p.height / (double) Math.max(1, p.width) : p.width / (double) Math.max(1, p.height);
    }
    private boolean matches(FrameReview previous) {
        String model = shot.model.trim();
        if (shot.taken<=0 || previous.shot.taken<=0 || shot.taken-previous.shot.taken>2000 ||
            model.isEmpty() || !model.equals(previous.shot.model.trim()) || signature==null || previous.signature==null) return false;
        if (Math.abs(aspect(shot) - aspect(previous.shot))>.08) return false;
        int diff=0;
        for(int i=0;i<64;i++) diff+=Math.abs(signature[i]-previous.signature[i]);
        int cast=Math.abs(signature[64]-previous.signature[64])+Math.abs(signature[65]-previous.signature[65]);
        return diff<=64*27 && cast<=46;
    }

    static List<List<FrameReview>> groups(List<FrameReview> input,boolean together) {
        List<List<FrameReview>> groups = new ArrayList<>();
        List<FrameReview> sorted = new ArrayList<>(input);
        sorted.sort(Comparator.comparingLong(v->v.shot.taken>0?v.shot.taken:Long.MAX_VALUE));
        List<FrameReview> group = null;
        for (FrameReview v : sorted) {
            if (group==null || (!together && (!v.matches(group.get(group.size()-1)) || v.shot.taken-group.get(0).shot.taken>20000))) {
                group = new ArrayList<>();
                groups.add(group);
            }
            group.add(v);
        }
        for (List<FrameReview> cluster:groups) cluster.sort((x,y) -> {
            if (x.signature==null || y.signature==null) return Boolean.compare(x.signature==null,y.signature==null);
            return Integer.compare(y.score(),x.score());
        });
        groups.sort(Comparator.comparing(v->v.size()==1));
        return groups;
    }

    static Set<String> suggestions(List<List<FrameReview>> groups) {
        Set<String> result = new LinkedHashSet<>();
        for (List<FrameReview> group:groups) if (group.size()>1 && group.get(1).signature!=null)
            result.add(group.get(0).shot.id);
        return result;
    }
}

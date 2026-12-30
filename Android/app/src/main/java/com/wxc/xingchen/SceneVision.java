package com.wxc.xingchen;

import android.content.Context;
import android.graphics.*;
import org.tensorflow.lite.Interpreter;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.*;

// 所有模型按需从 APK 读取。一次连拍分析复用检测器，离开后释放，无网络请求或人脸特征库。
final class SceneVision implements AutoCloseable {
    private final Context context;
    private Interpreter detector,mesh,segmenter;
    SceneVision(Context context) { this.context=context.getApplicationContext(); }

    private Interpreter model(String name) throws IOException {
        ByteBuffer data;
        try (InputStream in=context.getAssets().open("vision/"+name+".tflite")) {
            data=ByteBuffer.allocateDirect(in.available()).order(ByteOrder.nativeOrder());
            byte[] block=new byte[64*1024];
            for (int n;(n=in.read(block))>=0;) data.put(block,0,n);
            data.rewind();
        }
        return new Interpreter(data,new Interpreter.Options().setNumThreads(2));
    }

    @Override public void close() {
        if (detector!=null) detector.close();
        if (mesh!=null) mesh.close();
        if (segmenter!=null) segmenter.close();
    }

    private static ByteBuffer input(Bitmap image,int edge,Matrix transform,boolean signed) {
        Bitmap square=Engine.blank(edge,edge);
        Canvas canvas=new Canvas(square);
        canvas.drawBitmap(image,transform,new Paint(Paint.FILTER_BITMAP_FLAG));
        int[] pixels=new int[edge*edge];
        square.getPixels(pixels,0,edge,0,0,edge,edge);
        square.recycle();
        ByteBuffer buffer=ByteBuffer.allocateDirect(pixels.length*12).order(ByteOrder.nativeOrder());
        float center=signed?127.5f:0,scale=signed?127.5f:255;
        for (int c:pixels) {
            buffer.putFloat((Color.red(c)-center)/scale);
            buffer.putFloat((Color.green(c)-center)/scale);
            buffer.putFloat((Color.blue(c)-center)/scale);
        }
        buffer.rewind();
        return buffer;
    }

    static final class Face {
        final RectF box;
        final float confidence, angle;
        float[] points;
        Face(RectF box,float score,float angle) { this.box=box;this.confidence=score;this.angle=angle; }
        private float distance(int a,int b) {
            return (float)Math.hypot(points[2*a]-points[2*b],points[2*a+1]-points[2*b+1]);
        }
        // 双眼都可见时才估计闭眼。过小、侧面或关键点不可用时返回未知。
        Boolean closed() {
            if (points==null) return null;
            float left=distance(33,133),right=distance(362,263);
            if (Math.min(left,right)<7 || Math.min(left,right)<Math.max(left,right)*.55f) return null;
            float l=(distance(160,144)+distance(158,153))/(2*left);
            float r=(distance(385,380)+distance(387,373))/(2*right);
            return l<.175f && r<.175f;
        }
    }

    List<Face> faces(Bitmap image) throws IOException {
        if (detector==null) detector=model("face_detector");
        float w=image.getWidth(),h=image.getHeight(),scale=128/Math.max(w,h);
        float dx=(128-w*scale)*.5f,dy=(128-h*scale)*.5f;
        Matrix fit=new Matrix();
        fit.setScale(scale,scale);
        fit.postTranslate(dx,dy);
        float[][][] boxes=new float[1][896][16],scores=new float[1][896][1];
        Map<Integer,Object> outputs=new HashMap<>();
        outputs.put(0,boxes);
        outputs.put(1,scores);
        detector.runForMultipleInputsOutputs(new Object[]{input(image,128,fit,true)},outputs);
        List<Face> found=new ArrayList<>(),visible=new ArrayList<>();
        // BlazeFace 短距模型的两个特征层分别使用两个和六个固定尺寸锚框。
        for (int i=0;i<896;i++) {
            float logit=scores[0][i][0];
            if (!(logit>.75f)) continue;
            int stride=i<512?8:16,cell=i<512?i/2:(i-512)/6;
            float[] d=boxes[0][i];
            float x=((cell%(128/stride)+.5f)*stride+d[0]-dx)/scale;
            float y=((cell/(128/stride)+.5f)*stride+d[1]-dy)/scale;
            float rx=d[2]/(2*scale),ry=d[3]/(2*scale);
            if (rx<.02f*w || ry<=0 || x<0 || y<0 || x>=w || y>=h) continue;
            float angle=(float)Math.toDegrees(Math.atan2(d[7]-d[5],d[6]-d[4]));
            found.add(new Face(new RectF(x-rx,y-ry,x+rx,y+ry),logit,angle));
        }
        found.sort((a,b)->Float.compare(b.confidence,a.confidence));
        for (Face candidate:found) {
            boolean duplicate=false;
            for (Face other:visible) {
                RectF intersection=new RectF(candidate.box);
                if (!intersection.intersect(other.box)) continue;
                float common=intersection.width()*intersection.height();
                float area=candidate.box.width()*candidate.box.height()+other.box.width()*other.box.height()-common;
                if (common>area*.28f) {duplicate=true;break;}
            }
            if (!duplicate && landmarks(image,candidate)) visible.add(candidate);
            if (visible.size()>=12) break;
        }
        visible.sort(Comparator.comparingDouble(face->face.box.centerX()));
        return visible;
    }

    private boolean landmarks(Bitmap bitmap, Face face) throws IOException {
        if (mesh==null) mesh=model("face_landmarks_detector");
        float size=Math.max(face.box.width(),face.box.height())*1.55f;
        Matrix crop=new Matrix();
        crop.setTranslate(-face.box.centerX(),-face.box.centerY()+.035f*size);
        crop.postRotate(-face.angle);
        crop.postScale(256/size,256/size);
        crop.postTranslate(128,128);
        float[][][][] xyz=new float[1][1][1][1434],score=new float[1][1][1][1];
        Map<Integer,Object> outputs=new HashMap<>();
        outputs.put(0,xyz);
        outputs.put(1,score);
        mesh.runForMultipleInputsOutputs(new Object[]{input(bitmap,256,crop,false)},outputs);
        if (!(score[0][0][0][0]>0)) return false;
        float[] values=xyz[0][0][0];
        float[] points=new float[478*2];
        for (int i=0;i<478;i++) {
            points[2*i]=values[3*i];points[2*i+1]=values[3*i+1];
        }
        Matrix reverse=new Matrix();
        if (!crop.invert(reverse)) return false;
        reverse.mapPoints(points);
        face.points=points;
        return true;
    }

    // 返回原图比例的多分类掩码。皮肤和衣物在网络输出中是不同的类别。
    private int[] segment(Bitmap image,boolean skin,List<Face> faces) throws IOException {
        if (segmenter==null) segmenter=model("selfie");
        Matrix transform=new Matrix();
        transform.setScale(256f/image.getWidth(),256f/image.getHeight());
        ByteBuffer output=ByteBuffer.allocateDirect(256*256*6*4).order(ByteOrder.nativeOrder());
        segmenter.run(input(image,256,transform,true),output);
        output.rewind();
        int[] pixels=new int[256*256];
        for (int i=0;i<pixels.length;i++) {
            int best=0;
            float top=output.getFloat();
            for (int k=1;k<6;k++) {
                float score=output.getFloat();
                if (score>top) { top=score;best=k; }
            }
            pixels[i]=best;
        }
        if (!skin) retainPeople(pixels,image,faces);
        for (int i=0;i<pixels.length;i++) {
            pixels[i]=(skin?pixels[i]==3:pixels[i]>0)?Color.WHITE:Color.BLACK;
        }
        return pixels;
    }

    // 仅“衣物”类别容易覆盖山体、灯牌。逐个连通区域核对人脸中心或头发、皮肤证据，
    // 让没有可见正脸的背影也能被选择。背景和人物共用这个判断，轮廓保持互补。
    private static void retainPeople(int[] labels,Bitmap image,List<Face> faces) {
        boolean[] seen=new boolean[labels.length];
        int[] queue=new int[labels.length];
        for (int start=0;start<labels.length;start++) {
            if (seen[start] || labels[start]==0) continue;
            int count=1,hairAndSkin=0,facial=0;
            queue[0]=start;
            seen[start]=true;
            for (int k=0;k<count;k++) {
                int point=queue[k],x=point%256,y=point/256;
                if (labels[point]==1 || labels[point]==2) hairAndSkin++;
                if (labels[point]==3) facial++;
                for (int row=Math.max(0,y-1);row<=Math.min(255,y+1);row++) {
                    for (int col=Math.max(0,x-1);col<=Math.min(255,x+1);col++) {
                        int next=row*256+col;
                        if (seen[next] || labels[next]==0) continue;
                        seen[next]=true;
                        queue[count++]=next;
                    }
                }
            }
            if (count>=48 && (hairAndSkin>=Math.max(8,count/100) || facial>=Math.max(60,count/12))) continue;
            boolean detected=false;
            for (Face face:faces) {
                int x=Math.round(face.box.centerX()*256/image.getWidth());
                int y=Math.round(face.box.centerY()*256/image.getHeight());
                if (x<0 || y<0 || x>255 || y>255) continue;
                for (int k=0;k<count;k++) if (queue[k]==y*256+x) { detected=true;break; }
                if (detected) break;
            }
            if (!detected) for (int k=0;k<count;k++) labels[queue[k]]=0;
        }
    }

    private static void region(Canvas canvas,Face face,float scaleX,float scaleY,int color,int... indices) {
        Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setColor(color);
        Path path=new Path();
        for (int i=0;i<indices.length;i++) {
            int k=indices[i]*2;
            float x=face.points[k]*scaleX,y=face.points[k+1]*scaleY;
            if (i==0) path.moveTo(x,y); else path.lineTo(x,y);
        }
        path.close();
        canvas.drawPath(path,paint);
        if (color==Color.BLACK) {
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(Math.max(1.5f,face.box.width()*scaleX*.04f));
            canvas.drawPath(path,paint);
        }
    }

    private static void append(List<LocalEdits.Layer> output,int kind,Bitmap bitmap) throws IOException {
        int w=bitmap.getWidth(),h=bitmap.getHeight(),count=0;
        int[] row=new int[w];
        for (int y=0;y<h;y++) {
            bitmap.getPixels(row,0,w,0,y,w,1);
            for (int p:row) if (Color.red(p)>90) count++;
        }
        if (count>=Math.max(5,w*h/5000) && count<w*h) {
            LocalEdits.Layer layer=new LocalEdits.Layer(kind);
            layer.ev=kind==LocalEdits.FACE?40:kind==LocalEdits.SKIN?0:15;
            layer.texture=kind==LocalEdits.SKIN?-15:0;
            layer.selection(bitmap);
            output.add(layer);
        }
        bitmap.recycle();
    }

    List<LocalEdits.Layer> select(Bitmap image,int kind) throws IOException {
        List<LocalEdits.Layer> output=new ArrayList<>();
        if (kind==LocalEdits.SKY) {
            append(output,kind,sky(image));
        } else if (kind==LocalEdits.FACE || kind==LocalEdits.SKIN) {
            List<Face> faces=faces(image);
            if (faces.isEmpty()) throw new IOException("未检测到清晰人脸，可改用圆形或画笔");
            boolean skin=kind==LocalEdits.SKIN;
            int[] classes=skin?segment(image,true,faces):null;
            int w=640,h=640;
            for (Face face:faces) {
                Bitmap mask=Engine.blank(w,h);
                Canvas c=new Canvas(mask);
                float sx=w/(float)image.getWidth(),sy=h/(float)image.getHeight();
                region(c,face,sx,sy,Color.WHITE,10,338,297,332,284,251,389,356,454,323,361,288,397,365,379,
                    378,400,377,152,148,176,149,150,136,172,58,132,93,234,127,162,21,54,103,67,109);
                if (skin) {
                    region(c,face,sx,sy,Color.BLACK,33,160,158,133,153,144);
                    region(c,face,sx,sy,Color.BLACK,362,385,387,263,373,380);
                    region(c,face,sx,sy,Color.BLACK,61,185,40,37,0,267,270,409,291,375,321,314,17,84,91,146);
                    int[] row=new int[w];
                    for (int y=0;y<h;y++) {
                        mask.getPixels(row,0,w,0,y,w,1);
                        for (int x=0;x<w;x++) if (classes[(y*256/h)*256+x*256/w]==Color.BLACK) row[x]=Color.BLACK;
                        mask.setPixels(row,0,w,0,y,w,1);
                    }
                }
                append(output,kind,mask);
            }
        } else {
            List<Face> detected=faces(image);
            int[] classes=segment(image,false,detected);
            List<Face> faces=kind==LocalEdits.PERSON?detected:Collections.emptyList();
            int[] owners=new int[classes.length];
            // 多人同框时按最近人脸分配已分割出的前景。重叠边界可用画笔修正。
            if (faces.size()>1) {
                for (int i=0;i<owners.length;i++) if (classes[i]==Color.WHITE) {
                    double best=Double.MAX_VALUE;
                    for (int j=0;j<faces.size();j++) {
                        RectF b=faces.get(j).box;
                        double dx=((i%256+.5)*image.getWidth()/256-b.centerX())/b.width();
                        double dy=((i/256+.5)*image.getHeight()/256-b.centerY())/b.height();
                        double distance=dx*dx+dy*dy*.07;
                        if (distance<best) {best=distance;owners[i]=j;}
                    }
                }
            }
            for (int j=0;j<Math.max(1,faces.size());j++) {
                int[] rgb=new int[classes.length];
                for (int i=0;i<rgb.length;i++) {
                    boolean foreground=classes[i]==Color.WHITE && owners[i]==j;
                    rgb[i]=(foreground!=(kind==LocalEdits.BACKGROUND))?Color.WHITE:Color.BLACK;
                }
                append(output,kind,Bitmap.createBitmap(rgb,256,256,Bitmap.Config.ARGB_8888));
            }
        }
        if (output.isEmpty()) throw new IOException("未找到可区分的"+LocalEdits.NAMES[kind]+"区域，请用画笔选择");
        return output;
    }

    private static boolean cloud(int color) {
        int r=Color.red(color),g=Color.green(color),b=Color.blue(color);
        return (b>95 && b-r>12 && b+8>=g && g>r-8) ||
            (Math.min(r,Math.min(g,b))>146 && Math.max(r,Math.max(g,b))-Math.min(r,Math.min(g,b))<50) ||
            (r>145 && r>=g && g>100 && g>=b && r-b<151);
    }
    private static int distance(int a,int b) {
        return Math.abs(Color.red(a)-Color.red(b))+Math.abs(Color.green(a)-Color.green(b))+
            Math.abs(Color.blue(a)-Color.blue(b));
    }

    static Bitmap sky(Bitmap image) {
        Bitmap sample=Engine.fit(image,600);
        int w=sample.getWidth(),h=sample.getHeight();
        int[] pixels=new int[w*h],mask=new int[w*h];
        sample.getPixels(pixels,0,w,0,0,w,h);
        if(sample!=image) sample.recycle();
        Arrays.fill(mask,Color.BLACK);
        // 先寻找平滑色块。海水与天空颜色相似，水纹和地平线的亮度方差更大。
        int side=Math.max(2,Math.max(w,h)/120);
        int cols=(w+side-1)/side,rows=(h+side-1)/side,count=cols*rows;
        int[] colors=new int[count],queue=new int[count];
        boolean[] smooth=new boolean[count],visible=new boolean[count];
        int end=0;
        for(int cell=0;cell<count;cell++) {
            int x=cell%cols*side,y=cell/cols*side;
            int r=0,g=0,b=0,n=0,sum=0,squares=0;
            for(int v=y;v<Math.min(h,y+side);v++) for(int u=x;u<Math.min(w,x+side);u++) {
                int c=pixels[v*w+u];
                int light=(Color.red(c)+2*Color.green(c)+Color.blue(c))/4;
                r+=Color.red(c); g+=Color.green(c); b+=Color.blue(c); n++;
                sum+=light; squares+=light*light;
            }
            colors[cell]=Color.rgb(r/n,g/n,b/n);
            if(!cloud(colors[cell]) || n*squares-sum*sum>=49*n*n) continue;
            smooth[cell]=true;
            if(y<Math.max(1,h/25)) {
                visible[cell]=true;
                queue[end++]=cell;
            }
        }
        // 允许细电线两侧颜色相近的天空连通，保留线缆、屋檐等高反差边缘。
        int[] steps={-cols,cols,-1,1};
        for(int head=0;head<end;head++) {
            int i=queue[head];
            for(int step:steps) for(int jump=1;jump<=3;jump++) {
                int j=i+step*jump;
                if(j<0 || j>=count || Math.abs(i%cols-j%cols)>jump || visible[j]) break;
                if(!smooth[j]) continue;
                if(distance(colors[i],colors[j])<=(jump==1?56:20)) {
                    visible[j]=true;
                    queue[end++]=j;
                }
                break;
            }
        }
        if(end*100>count && end*100<count*98) {
            // 逐像素贴边，避免直接放大色块产生方格。
            for(int y=0;y<h;y++) for(int x=0;x<w;x++) {
                int i=y*w+x,cell=y/side*cols+x/side,c=pixels[i];
                if(!cloud(c)) continue;
                if(visible[cell] && distance(c,colors[cell])<68) {mask[i]=Color.WHITE;continue;}
                for(int step:steps) {
                    int j=cell+step;
                    if(j<0 || j>=count || Math.abs(j%cols-cell%cols)>1 || !visible[j]) continue;
                    if(distance(c,colors[j])<55) {mask[i]=Color.WHITE;break;}
                }
            }
        }
        return Bitmap.createBitmap(mask,w,h,Bitmap.Config.ARGB_8888);
    }
}

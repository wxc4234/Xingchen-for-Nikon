package com.wxc.xingchen;

import android.graphics.BitmapFactory;
import org.json.*;
import java.io.*;
import java.util.Set;

// 导入自外部的清单不可信。名称只供显示，存储标识、编辑器下标和选区都需独立检查。
final class ArchiveValidation {
    static void require(boolean ok) throws IOException {
        if(!ok) throw new IOException("备份清单或编辑参数无效");
    }
    static String id(String value) throws IOException {
        require(value.matches("[a-f0-9]{64}"));
        return value;
    }
    static String name(String value) throws IOException {
        require(value.length()<=256 && !value.trim().isEmpty() && !value.equals(".") && !value.equals("..")
            && !value.matches("(?s).*[\\p{Cntrl}/\\\\].*"));
        return value;
    }
    static String cube(String value) throws IOException {
        require(value.matches("[\\p{L}\\p{N}_ -]{1,80}") && !value.trim().isEmpty());
        return value;
    }
    static void photo(Shot p) throws IOException {
        require(p.stars>=0 && p.stars<=5 && p.direction>=0 && p.direction<=8
            && p.width>=0 && p.height>=0 && p.width<=65536 && p.height<=65536 && (long)p.width*p.height<=250_000_000
            && p.previewW>=0 && p.previewH>=0 && p.previewW<=65536 && p.previewH<=65536
            && p.mime.length()<=140 && (p.mime.startsWith("image/") || p.mime.equals("application/octet-stream"))
            && p.group.length()<=4096 && p.remote.length()<=4096 && p.model.length()<=4096 && p.lens.length()<=4096
            && Double.isFinite(p.aperture) && Double.isFinite(p.shutter) && Double.isFinite(p.focal));
    }

    static void edit(Edit e,JSONObject original,Films films,Set<String> cubes) throws IOException {
        require(original!=null && e.turns>=0 && e.turns<4 && Math.abs((long)e.straight)<=450
            && e.ratio>=0 && e.ratio<Edit.RATIOS.length && e.border>=0 && e.border<Edit.BORDERS.length
            && e.mark>=0 && e.mark<Edit.MARKS.length && e.format>=0 && e.format<Edit.FORMATS.length
            && e.position>=0 && e.position<=2 && e.ink>=0 && e.ink<Frames.INKS.length
            && e.font>=0 && e.font<Frames.FONTS.length && e.mix>=0 && e.mix<=100 && e.autoMix>=0 && e.autoMix<=100
            && e.size>=1 && e.size<=200 && e.opacity>=0 && e.opacity<=100 && e.borderWidth>=0 && e.borderWidth<=30
            && e.matte>=0 && e.matte<=200 && e.blur>=0 && e.blur<=100
            && e.text.length()<=8192 && e.specs.length()<=8192 && e.body.length()<=8192
            && e.crop.left>=-.001 && e.crop.top>=-.001 && e.crop.right<=1.001 && e.crop.bottom<=1.001
            && e.crop.width()>0 && e.crop.height()>0 && (films.builtIn(e.film) || cubes.contains(e.film))
            && (!original.has("smart") || e.smart!=null)
            && (!original.has("pro") || e.pro!=null) && (!original.has("local") || e.local!=null));
        for(int x:e.knobs) require(x>=-300 && x<=300);
        for(int x:e.raw) require(x>=-300 && x<=300);
        if(e.local!=null) for(LocalEdits.Layer layer:e.local.layers) {
            if(layer.kind<LocalEdits.LINEAR) {
                BitmapFactory.Options opts=new BitmapFactory.Options();
                opts.inJustDecodeBounds=true;
                BitmapFactory.decodeByteArray(layer.map,0,layer.map.length,opts);
                require("image/png".equals(opts.outMimeType) && opts.outWidth>0 && opts.outHeight>0 &&
                    opts.outWidth<=2048 && opts.outHeight<=2048);
            }
            for(LocalEdits.Stroke stroke:layer.strokes) require(!stroke.points.isEmpty() && stroke.points.size()<=4096);
        }
    }

    // Android 内置 JSON 解析器会递归读取数组，先限制嵌套深度以免异常文件耗尽栈。
    static JSONObject parse(String text) throws IOException,JSONException {
        int depth=0;
        boolean quoted=false,escaped=false;
        for(int i=0;i<text.length();i++) {
            char ch=text.charAt(i);
            if(escaped) {escaped=false;continue;}
            if(quoted && ch=='\\') {escaped=true;continue;}
            if(ch=='"') {quoted=!quoted;continue;}
            if(quoted) continue;
            if(ch=='{' || ch=='[') require(++depth<=32);
            else if(ch=='}' || ch==']') require(--depth>=0);
            else if(ch=='\'' || ch=='/' || ch=='#') throw new IOException("备份清单语法无效");
        }
        require(!quoted && depth==0);
        JSONTokener parser=new JSONTokener(text);
        JSONObject data=new JSONObject(parser);
        require(parser.nextClean()==0);
        return data;
    }
}

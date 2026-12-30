package com.wxc.xingchen;

import android.content.Context;
import android.util.LruCache;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

final class Films {
    static final String[] GROUPS = {"常用","人像","日常","风景","夜景","胶片","我的"};
    static final String[][] SETS = {
        {"通透","奶油","海盐","暖胶片","霓虹"},
        {"奶油","蜜桃","暖阳","柔光","玫瑰棕"},
        {"通透","拿铁","街拍","晴空","暖阳"},
        {"海盐","森绿","琥珀","蓝灰","晴空"},
        {"霓虹","灯火","青橙","银幕","蓝灰"},
        {"暖胶片","青负片","玫瑰棕","街拍","银幕"}, {}
    };
    static final class Lut {
        final int size;
        final float[] rgb;
        Lut(int n, float[] values) { size=n; rgb=values; }
    }
    final File folder;
    private final Map<String,float[]> specs = new LinkedHashMap<>();
    private final Map<String,Integer> amounts = new HashMap<>();
    private final LruCache<String,Lut> cache = new LruCache<String,Lut>(12*1024*1024) {
        @Override protected int sizeOf(String k, Lut v) { return v.rgb.length * 4; }
    };

    Films(Context c) {
        Frames.install(c);
        folder = new File(c.getFilesDir(),"cubes");
        folder.mkdirs();
        try (BufferedReader in = new BufferedReader(new InputStreamReader(c.getAssets().open("films.csv"),StandardCharsets.UTF_8))) {
            String s;
            while ((s=in.readLine())!=null) {
                String[] cols=s.split(",");
                float[] values=new float[39];
                for(int i=0;i<values.length;i++) values[i]=Float.parseFloat(cols[i+2]);
                specs.put(cols[0],values);
                amounts.put(cols[0],Integer.parseInt(cols[1]));
            }
        } catch (IOException e) { throw new IllegalStateException(e); }
    }

    boolean builtIn(String key) {return key.isEmpty() || specs.containsKey(key);}
    List<String> custom() {
        List<String> values=new ArrayList<>();
        String[] files=folder.list();
        if(files!=null) for (String name:files) if(name.endsWith(".cube")) values.add(name.substring(0,name.length()-5));
        Collections.sort(values);
        return values;
    }
    int amount(String key) { return amounts.getOrDefault(key,key.isEmpty()?100:75); }
    synchronized Lut lut(String key) throws IOException {
        if(key.isEmpty()) return null;
        Lut result=cache.get(key);
        if(result!=null) return result;
        float[] spec=specs.get(key);
        if(spec!=null) result=new Lut(33,Engine.makeLut(spec));
        else {
            if (!custom().contains(key)) throw new IOException("找不到自定义滤镜，请重新导入");
            try (InputStream input = new FileInputStream(new File(folder,key+".cube"))) { result=read(input); }
        }
        cache.put(key,result);
        return result;
    }

    synchronized String install(String name, InputStream input) throws IOException {
        String base=name.replaceAll("(?i)\\.cube$","").replaceAll("[^\\p{L}\\p{N}_ -]","").trim();
        if(base.length()>24) base=base.substring(0,24);
        if (base.isEmpty()) base="自定义";
        String key=base;
        for(int i=2; specs.containsKey(key) || new File(folder,key+".cube").exists(); i++) key=base+" "+i;
        File tmp = File.createTempFile("lut",".tmp",folder);
        try {
            try(FileOutputStream output=new FileOutputStream(tmp)) {
                Library.copy(input,output,25*1024*1024);
            }
            Lut table;
            try(InputStream f=new FileInputStream(tmp)) { table=read(f); }
            if (!tmp.renameTo(new File(folder,key+".cube"))) throw new IOException("无法保存滤镜");
            cache.put(key,table);
            return key;
        } finally { if(tmp.exists()) tmp.delete(); }
    }

    static Lut read(InputStream input) throws IOException {
        BufferedReader reader=new BufferedReader(new InputStreamReader(input,StandardCharsets.UTF_8));
        float[] values=null;
        int n=0,offset=0;
        String line;
        try {
            while((line=reader.readLine())!=null) {
                int hash=line.indexOf('#');
                line=(hash<0?line:line.substring(0,hash)).replace("\uFEFF","").trim();
                if (line.isEmpty()||line.startsWith("TITLE")) continue;
                String[] v=line.split("\\s+");
                if(v[0].equals("LUT_3D_SIZE") && values==null && v.length==2) {
                    n=Integer.parseInt(v[1]);
                    if(n<2||n>65) throw new IOException("支持 2 到 65 阶的 3D LUT");
                    values=new float[n*n*n*3];
                } else if(v[0].equals("DOMAIN_MIN")||v[0].equals("DOMAIN_MAX")) {
                    int expected=v[0].endsWith("MAX")?1:0;
                    if(v.length!=4) throw new NumberFormatException();
                    for(int i=1;i<4;i++) if(Float.parseFloat(v[i])!=expected) throw new IOException("仅支持输入范围为 0 到 1 的 LUT");
                } else if(values!=null && v.length==3 && offset+3<=values.length) {
                    for(String s:v) {
                        float f=Float.parseFloat(s);
                        if(!Float.isFinite(f) || Math.abs(f)>64) throw new NumberFormatException();
                        values[offset++]=f;
                    }
                } else throw new NumberFormatException();
            }
        } catch(NumberFormatException e) { throw new IOException("请选择有效的 .cube 三维滤镜"); }
        if(values==null||offset!=values.length) throw new IOException("滤镜数据不完整");
        return new Lut(n,values);
    }
}

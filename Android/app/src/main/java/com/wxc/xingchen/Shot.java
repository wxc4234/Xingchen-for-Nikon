package com.wxc.xingchen;

import java.io.File;
import java.text.SimpleDateFormat;
import java.util.*;
import org.json.*;

final class Shot {
    static final String[] SAMPLES = {"Summit.jpg","Portrait.jpg","Coast.jpg","Night.jpg"};
    static final String[] LABELS = {"金山","逆光","海风","夜行"};
    final String id;
    final File file, thumb;
    String name, make="", model="", lens="", mime="", decoder="", remote="";
    String group="";
    long taken, added;
    int width, height, direction=1, iso, stars, previewW, previewH;
    double focal, aperture, shutter;
    boolean sample, raw, liked, archived;
    volatile Edit edit = new Edit();

    Shot(File folder, String key, String title) {
        id = key;
        name = title;
        file = new File(folder, key+".photo");
        thumb = new File(folder,key+".jpg");
    }

    void asSample(int index) {
        sample = true;
        if(name.startsWith("演示_") && iso>0 && aperture>0 && shutter>0) return;
        make = "Nikon"; model = "Z50_2";
        focal = new double[]{135,50,24,35}[index];
        aperture = new double[]{8,1.8,5.6,1.8}[index];
        shutter = 1.0 / new int[]{500,1250,640,125}[index];
        iso = new int[]{100,100,200,1600}[index];
    }

    static String number(double d) {
        return String.format(Locale.US,"%.1f",d).replaceFirst("\\.0$","");
    }
    static String speed(double seconds) {
        if (!(seconds > 0)) return "";
        return (seconds < .5 ? "1/"+Math.round(1/seconds) : seconds < 1 && Math.abs(seconds-.5)<.0001 ?
            "1/2" : number(seconds))+"s";
    }
    String spec() {
        List<String> values = new ArrayList<>();
        if (focal>0) values.add(number(focal)+"mm");
        if (aperture>0) values.add("f/"+number(aperture));
        if (shutter>0) values.add(speed(shutter));
        if (iso>0) values.add("ISO"+iso);
        return String.join("  ",values);
    }
    String camera() {
        String m = model.trim();
        String maker = make.trim();
        if (maker.equalsIgnoreCase("Nikon") || m.toUpperCase(Locale.ROOT).startsWith("NIKON ")) {
            m = m.replaceFirst("(?i)^nikon\\s*","").replaceFirst("(?i)^Z\\s*(\\d+)(?:_2|II)$","Z $1II")
                .replaceFirst("(?i)^Z\\s*(\\d+)_3$","Z $1III").replaceFirst("^Z(?=\\d)","Z ");
            return ("Nikon "+m).trim();
        }
        return m.toLowerCase(Locale.ROOT).startsWith(maker.toLowerCase(Locale.ROOT)) ? m : (maker+" "+m).trim();
    }
    String date(String pattern) {
        return taken<=0 ? "" : new SimpleDateFormat(pattern,Locale.CHINA).format(new Date(taken));
    }
    String ext() {
        int split = name.lastIndexOf('.');
        return split<0 ? (raw ? "RAW":"图片") : name.substring(split+1).toUpperCase(Locale.ROOT);
    }
    boolean rotated() { return direction>=5 && direction<=8; }
    String dimensions() {
        return width>0 && height>0 ? (rotated()?height:width)+" × "+(rotated()?width:height) : "未知尺寸";
    }
    JSONObject json() throws JSONException {
        return new JSONObject().put("id",id).put("name",name).put("make",make).put("model",model).put("lens",lens)
            .put("mime",mime).put("decoder",decoder).put("remote",remote).put("group",group).put("taken",taken)
            .put("added",added).put("width",width).put("height",height).put("direction",direction)
            .put("iso",iso).put("stars",stars).put("previewW",previewW).put("previewH",previewH)
            .put("focal",focal).put("aperture",aperture).put("shutter",shutter).put("sample",sample)
            .put("raw",raw).put("liked",liked).put("archived",archived).put("edit",edit.json());
    }
    static Shot read(File dir, JSONObject j) throws JSONException {
        Shot p = new Shot(dir,j.getString("id"),j.getString("name"));
        p.make = j.optString("make"); p.model = j.optString("model"); p.lens = j.optString("lens");
        p.mime = j.optString("mime"); p.decoder = j.optString("decoder"); p.remote = j.optString("remote");
        p.group = j.optString("group"); p.taken = j.optLong("taken"); p.added = j.optLong("added");
        p.width = j.optInt("width"); p.height = j.optInt("height"); p.direction = j.optInt("direction",1);
        p.iso = j.optInt("iso"); p.stars = j.optInt("stars"); p.previewW = j.optInt("previewW"); p.previewH = j.optInt("previewH");
        p.focal = j.optDouble("focal",0); p.aperture = j.optDouble("aperture",0); p.shutter = j.optDouble("shutter",0);
        p.sample = j.optBoolean("sample"); p.raw = j.optBoolean("raw"); p.liked = j.optBoolean("liked");
        p.archived = j.optBoolean("archived"); p.edit = Edit.read(j.optJSONObject("edit"));
        return p;
    }
}

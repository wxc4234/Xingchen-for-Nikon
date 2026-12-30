package com.wxc.xingchen;

import android.graphics.RectF;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.util.Arrays;

final class Edit implements Cloneable {
    static final String[] KNOBS = {"曝光","亮度","对比度","高光","阴影","黑点","白点","饱和度","自然饱和","色温","色调","锐化","暗角","褪色","颗粒","降噪","清晰度"};
    static final String[] RAW = {"曝光补偿","色温","色调","降噪"};
    static final String[] BORDERS = {"无边框","白边","黑边","参数卡","明信片","宽银幕"};
    static final String[] MARKS = {"无水印","尼康光影","尼康白底","尼康黑底","简洁参数","文字签名"};
    static final String[] FORMATS = {"4:3","原比例","1:1","3:4","9:16","16:9","2:3","3:2"};
    static final float[] ASPECT = {4f/3,0,1,.75f,9f/16,16f/9,2f/3,1.5f};
    static final String[] RATIOS = {"自由","原比例","1:1","4:5","3:4","3:2","2:3","16:9","9:16","2.39:1"};
    static final float[] RATIO = {0,0,1,.8f,.75f,1.5f,2f/3,16f/9,9f/16,2.39f};
    int[] knobs = new int[KNOBS.length], raw = new int[RAW.length];
    boolean auto, camera, sourceChosen, recover = true, mirror, showDate, showLens, showSpecs = true, showBody = true;
    int mix = 100, autoMix = 85, turns, straight, ratio, border, borderWidth = 6;
    int mark, format, position = 1, size = 100, opacity = 100, blur = 65, matte = 100;
    int font, ink;
    String film = "", text = "", body = "", specs = "";
    RectF crop = new RectF(0,0,1,1);
    // SmartLook 不可变，可安全地在撤销快照之间共享。
    SmartLook smart;
    ProColor pro;
    LocalEdits local;
    int vertical, horizontal;

    Edit copy() {
        try {
            Edit v = (Edit) super.clone();
            v.knobs = knobs.clone();
            v.raw = raw.clone();
            v.crop = new RectF(crop);
            v.pro = pro == null ? null : pro.copy();
            v.local = local == null ? null : local.copy();
            return v;
        } catch (CloneNotSupportedException impossible) { throw new AssertionError(impossible); }
    }

    // 配方粘贴只替换色彩和样式，不套用另一张照片的构图、RAW 设置或手填拍摄数据。
    void paste(Edit v, boolean color, boolean frame) {
        if (color) {
            knobs = v.knobs.clone();
            smart = v.smart;
            pro = v.pro == null ? null : v.pro.copy();
            auto = v.auto; autoMix = v.autoMix; film = v.film; mix = v.mix;
        }
        if (frame) {
            border = v.border; borderWidth = v.borderWidth;
            mark = v.mark; format = v.format; position = v.position; size = v.size;
            font = v.font; ink = v.ink;
            opacity = v.opacity; blur = v.blur; matte = v.matte; text = v.text;
            showDate = v.showDate; showLens = v.showLens; showSpecs = v.showSpecs; showBody = v.showBody;
        }
    }

    void resetCrop() {
        turns = straight = ratio = vertical = horizontal = 0;
        mirror = false;
        crop.set(0,0,1,1);
    }

    boolean sameSource(Edit v) {
        return v != null && camera == v.camera && (camera || (recover == v.recover && Arrays.equals(raw,v.raw)));
    }

    boolean styled() {
        return pro != null || local != null || vertical != 0 || horizontal != 0 ||
            smart != null || auto || !film.isEmpty() || !Arrays.equals(knobs,new int[KNOBS.length]) ||
            !Arrays.equals(raw,new int[RAW.length]) || camera || !recover || mark > 0 || border > 0 || turns != 0 ||
            mirror || straight != 0 || !crop.equals(new RectF(0,0,1,1));
    }

    // 缩略图和撤销比较仅使用内容摘要，完整的像素选区、笔触只在写入照片时序列化。
    String previewKey() { return Library.key(json(true).toString()); }

    JSONObject json() { return json(false); }

    private JSONObject json(boolean preview) {
        try {
            return new JSONObject().put("knobs",new JSONArray(knobs)).put("raw",new JSONArray(raw))
                .put("auto",auto).put("camera",camera).put("recover",recover).put("mirror",mirror)
                .put("sourceChosen",sourceChosen)
                .put("showDate",showDate).put("showLens",showLens).put("showBody",showBody).put("showSpecs",showSpecs)
                .put("mix",mix).put("autoMix",autoMix).put("turns",turns).put("straight",straight)
                .put("ratio",ratio).put("border",border).put("borderWidth",borderWidth).put("mark",mark)
                .put("format",format).put("position",position).put("size",size).put("opacity",opacity)
                .put("font",font).put("ink",ink)
                .put("blur",blur).put("matte",matte).put("film",film).put("text",text)
                .put("body",body).put("specs",specs)
                .put("smart", smart == null ? null : smart.json())
                .put("pro", pro == null ? null : new JSONArray(pro.values))
                .put("local", local == null ? null : local.json(preview))
                .put("vertical", vertical == 0 ? null : Integer.valueOf(vertical))
                .put("horizontal", horizontal == 0 ? null : Integer.valueOf(horizontal))
                .put("crop",new JSONArray(new float[]{crop.left,crop.top,crop.right,crop.bottom}));
        } catch (JSONException impossible) { throw new IllegalStateException(impossible); }
    }

    static Edit read(JSONObject j) {
        Edit e = new Edit();
        if (j == null) return e;
        e.smart = SmartLook.read(j.optJSONObject("smart"));
        e.pro = ProColor.read(j.optJSONArray("pro"));
        e.local = LocalEdits.read(j.optJSONObject("local"));
        e.vertical = Math.max(-100, Math.min(100,j.optInt("vertical")));
        e.horizontal = Math.max(-100, Math.min(100,j.optInt("horizontal")));
        JSONArray a = j.optJSONArray("knobs"), b = j.optJSONArray("raw"), c = j.optJSONArray("crop");
        if (a != null) for (int i=0;i<e.knobs.length;i++) e.knobs[i] = a.optInt(i);
        if (b != null) for (int i=0;i<e.raw.length;i++) e.raw[i] = b.optInt(i);
        if (c != null && c.length()==4) e.crop.set((float)c.optDouble(0),(float)c.optDouble(1),(float)c.optDouble(2),(float)c.optDouble(3));
        e.auto = j.optBoolean("auto"); e.camera = j.optBoolean("camera"); e.recover = j.optBoolean("recover",true);
        e.sourceChosen = j.optBoolean("sourceChosen");
        e.mirror = j.optBoolean("mirror"); e.showDate = j.optBoolean("showDate"); e.showLens = j.optBoolean("showLens");
        e.showBody = j.optBoolean("showBody",true); e.showSpecs = j.optBoolean("showSpecs",true);
        e.mix = j.optInt("mix",100); e.autoMix = j.optInt("autoMix",85); e.turns = j.optInt("turns");
        e.straight = j.optInt("straight"); e.ratio = j.optInt("ratio"); e.border = j.optInt("border");
        e.borderWidth = j.optInt("borderWidth",6); e.mark = j.optInt("mark"); e.format = j.optInt("format");
        e.position = j.optInt("position",1); e.size = j.optInt("size",100); e.opacity = j.optInt("opacity",100);
        e.font = j.optInt("font"); e.ink = j.optInt("ink");
        e.blur = j.optInt("blur",65); e.matte = j.optInt("matte",100); e.film = j.optString("film");
        e.text = j.optString("text"); e.body = j.optString("body"); e.specs = j.optString("specs");
        return e;
    }
}

package com.wxc.xingchen;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

// 编辑历史和照片保存参数值，不依赖滤镜库、相册 URI 或参考图文件的生命周期。
final class SmartLook {
    static final int SIZE = 17;
    static final int MAX_BYTES = 16384;
    final String name;
    final boolean reference, protectSkin, syncLight;
    final int strength;
    private final double[] warmth, tint, light;
    private final double saturation;
    private final int[] professional;
    private final int sourceStrength;

    SmartLook(String name, boolean reference, int strength, boolean protectSkin, boolean syncLight,
              double[] warmth, double[] tint, double[] light, double saturation) {
        this(name,reference,strength,protectSkin,syncLight,warmth,tint,light,saturation,null,0);
    }

    private SmartLook(String name,boolean reference,int strength,boolean protectSkin,boolean syncLight,
                      double[] warmth,double[] tint,double[] light,double saturation,int[] pro,int sourceStrength) {
        this.professional = pro==null?null:pro.clone();
        this.sourceStrength = sourceStrength;
        this.name = name;
        this.reference = reference;
        this.strength = strength;
        this.protectSkin = protectSkin;
        this.syncLight = syncLight;
        this.warmth = warmth.clone();
        this.tint = tint.clone();
        this.light = light.clone();
        this.saturation = saturation;
    }

    boolean hasPro() {return professional!=null;}

    static SmartLook combining(SmartLook source,ProColor pro) {
        if(pro==null || (source!=null && source.hasPro())) return null;
        ProColor color=pro.copy();
        // 仅携带可移植的颜色参数。黑白场复用本机基础滑杆，纹理需要空间采样。
        color.values[44]=color.values[45]=color.values[46]=0;
        if(color.empty()) return null;
        SmartLook base=source!=null?source:new SmartLook("专业调色",false,0,color.values[47]==0,false,
            new double[3],new double[3],new double[3],1);
        return new SmartLook(base.name,base.reference,100,base.protectSkin,base.syncLight,
            base.warmth,base.tint,base.light,base.saturation,color.values,base.strength);
    }

    SmartLook with(int amount, boolean skin, boolean tone) {
        return new SmartLook(name, reference, amount, skin, tone, warmth, tint, light, saturation,professional,sourceStrength);
    }

    // 同名推荐会随照片而变化。允许调整强度和两个开关，避免仅靠名称误判当前方案。
    boolean samePalette(SmartLook other) {
        return other != null && reference == other.reference && saturation == other.saturation
            && sourceStrength==other.sourceStrength && Arrays.equals(professional,other.professional)
            && Arrays.equals(warmth, other.warmth) && Arrays.equals(tint, other.tint) && Arrays.equals(light, other.light);
    }

    SmartLook named(String title) throws IOException {
        String value = title.trim();
        if (value.isEmpty() || value.codePointCount(0, value.length()) > 24 || value.matches("(?s).*[\\x00-\\x1F\\x7F].*")) {
            throw new IOException("请填写 1–24 个字符的滤镜名称");
        }
        return new SmartLook(value, reference, strength, protectSkin, syncLight, warmth, tint, light, saturation,professional,sourceStrength);
    }

    JSONObject json() {
        try {
            JSONObject object=new JSONObject().put("version",hasPro()?2:1).put("colorSpace", "sRGB").put("name", name)
                .put("kind", reference ? "reference" : "recommendation").put("strength", strength)
                .put("protectSkin", protectSkin).put("syncLight", syncLight)
                .put("warmth", new JSONArray(warmth)).put("tint", new JSONArray(tint))
                .put("light", new JSONArray(light)).put("saturation", saturation);
            if(hasPro()) object.put("professional",new JSONArray(professional)).put("sourceStrength",sourceStrength);
            return object;
        } catch (JSONException impossible) { throw new IllegalStateException(impossible); }
    }

    private static double number(Object value, double min, double max) throws JSONException {
        if (!(value instanceof Number)) throw new JSONException("参数类型不正确");
        double n = ((Number) value).doubleValue();
        if (!Double.isFinite(n) || n < min || n > max) throw new JSONException("参数超出范围");
        return n;
    }

    private static double[] band(JSONArray a) throws JSONException {
        if (a.length() != 3) throw new JSONException("缺少影调参数");
        return new double[]{number(a.get(0), -64, 64), number(a.get(1), -64, 64), number(a.get(2), -64, 64)};
    }

    static SmartLook read(JSONObject obj) {
        if (obj == null) return null;
        try {
            String kind = obj.getString("kind");
            double amount = number(obj.get("strength"), 0, 100);
            double version=number(obj.get("version"),1,2);
            int[] pro=null;
            int source=0;
            if(version==2) {
                double initial=number(obj.get("sourceStrength"),0,100);
                if(initial!=(int)initial) return null;
                source=(int)initial;
                JSONArray values=obj.getJSONArray("professional");
                ProColor color=ProColor.read(values);
                if(color==null || color.empty()) return null;
                for(int i=0;i<48;i++) {
                    if(number(values.get(i),color.min(i),color.max(i))!=color.values[i]) return null;
                }
                if(color.values[46]!=0) return null;
                pro=color.values;
            } else if(version!=1 || obj.has("professional") || obj.has("sourceStrength")) return null;
            if (!"sRGB".equals(obj.get("colorSpace")) ||
                !(obj.get("name") instanceof String) || amount != (int) amount ||
                !(obj.get("protectSkin") instanceof Boolean) || !(obj.get("syncLight") instanceof Boolean) ||
                !("reference".equals(kind) || "recommendation".equals(kind))) return null;
            String title = obj.getString("name");
            SmartLook look = new SmartLook(title, kind.equals("reference"), (int) amount,
                obj.getBoolean("protectSkin"), obj.getBoolean("syncLight"), band(obj.getJSONArray("warmth")),
                band(obj.getJSONArray("tint")), band(obj.getJSONArray("light")), number(obj.get("saturation"), .25, 1.75),pro,source);
            return look.named(title).name.equals(title) ? look : null;
        } catch (JSONException | IOException bad) { return null; }
    }

    static SmartLook importFile(InputStream in) throws IOException {
        if (in == null) throw new IOException("无法打开配方");
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        byte[] block = new byte[4096];
        for (int n; (n = in.read(block)) >= 0;) {
            if (bytes.size() + n > MAX_BYTES) throw new IOException("配方文件太大，请选择 16 KB 以内的星辰配方");
            bytes.write(block, 0, n);
        }
        try {
            SmartLook look = read(ArchiveValidation.parse(bytes.toString("UTF-8")));
            if (look != null) return look;
        } catch (JSONException | IOException invalid) {
            // 同备份清单，在递归解析前拦截超深嵌套。失败不写入用户的滤镜库。
        }
        throw new IOException("无法识别此配方，请选择星辰导出的 v1 或 v2 JSON 文件");
    }

    static double bound(double x, double lo, double hi) {
        return Math.max(lo, Math.min(hi, x));
    }
    private static double unit(double x) { return bound(x, 0, 1); }
    private static double blend(double[] samples, double dark, double bright) {
        return (dark * samples[0] + (1 - dark - bright) * samples[1] + bright * samples[2]) / 255;
    }

    // 在 sRGB 中分别插值明暗与色度，去掉冷暖/绿品偏移中的亮度分量。
    // 肤色权重使用连续色相和色度范围，适用于每张新照片，不保存人脸位置。
    private void transform(float[] data, int index, double r, double g, double b, boolean protect) {
        double y = .2126 * r + .7152 * g + .0722 * b;
        double dark = unit((.5 - y) / .32), bright = unit((y - .5) / .32);
        double w = blend(warmth, dark, bright) * .5, t = blend(tint, dark, bright);
        double offset = .1404 * w - .7152 * t;
        double shield = 0;
        if (protect) {
            double span = r - b, hue = (g - b) / Math.max(.001, span);
            shield = unit((span - .025) / .10) * unit((.72 - span) / .22)
                * unit((hue + .12) / .30) * unit((.86 - hue) / .24) * unit((y - .06) / .14);
        }
        double exposure = syncLight ? blend(light, dark, bright) * (1 - .28 * shield) : 0;
        double amount = (hasPro()?sourceStrength:strength) / 100.0 * unit(Math.min(y, 1 - y) * 8);
        double chroma = 1 - .85 * shield;
        data[index] = (float) unit(r + ((w - offset + (r - y) * (saturation - 1)) * chroma + exposure) * amount);
        data[index + 1] = (float) unit(g + ((-t - offset + (g - y) * (saturation - 1)) * chroma + exposure) * amount);
        data[index + 2] = (float) unit(b + ((-w - offset + (b - y) * (saturation - 1)) * chroma + exposure) * amount);
    }

    // 智能基础色和专业分级分别遵循保存时的肤色开关，只有导出 cube 时才统一关闭。
    float[] table() { return table(protectSkin, true); }

    float[] table(boolean protect) { return table(protect, protect); }

    private float[] table(boolean protect, boolean gradingProtection) {
        float[] data = new float[SIZE * SIZE * SIZE * 3];
        int index = 0;
        double scale = SIZE - 1;
        for (int b = 0; b < SIZE; b++) {
            for (int g = 0; g < SIZE; g++) {
                for (int r = 0; r < SIZE; r++) {
                    transform(data, index, r / scale, g / scale, b / scale, protect);
                    index += 3;
                }
            }
        }
        if(hasPro()) {
            ProColor color=new ProColor();
            System.arraycopy(professional,0,color.values,0,48);
            return color.table(data,strength/100.0,gradingProtection);
        }
        return data;
    }

    byte[] fileData(boolean cube) {
        if (!cube) return json().toString().getBytes(StandardCharsets.UTF_8);
        float[] rgb = table(false);
        StringBuilder text = new StringBuilder("# Xingchen sRGB\nLUT_3D_SIZE " + SIZE + "\n");
        for (int i = 0; i < rgb.length; i += 3) {
            text.append(rgb[i]).append(' ').append(rgb[i + 1]).append(' ').append(rgb[i + 2]).append('\n');
        }
        return text.toString().getBytes(StandardCharsets.UTF_8);
    }
}

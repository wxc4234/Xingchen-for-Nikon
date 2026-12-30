package com.wxc.xingchen;

import android.graphics.Bitmap;
import android.graphics.Color;
import static com.wxc.xingchen.SmartLook.bound;

final class SmartAnalysis {
    enum Scene {
        PORTRAIT("人像", "自然肤色", "奶油", "日系"),
        SUNSET("日落", "暖金", "电影感", "柔光"),
        SNOW("雪景", "清透", "冷白", "蓝调"),
        NIGHT("夜景", "黑金", "霓虹", "低饱和"),
        DAYLIGHT("自然光", "自然", "通透", "氛围");

        final String title;
        final String[] choices;
        Scene(String title, String... names) { this.title = title; choices = names; }

        String reason() {
            switch (this) {
                case PORTRAIT: return "保留肤色层次";
                case SUNSET: return "保留橙金高光";
                case SNOW: return "提亮雪地细节";
                case NIGHT: return "保留夜色与灯光";
                default: return "平衡画面明暗";
            }
        }
    }
    static final String[] MORE = {"自然", "通透", "氛围", "胶片", "暖调", "冷调"};
    final Scene scene;
    private final double[] levels, warmth = new double[3], tint = new double[3];
    private final double color, face;

    static SmartAnalysis measure(Bitmap photo, boolean detectFaces) {
        // 场景推荐要求人脸占画面一定比例，避免远处路人或路灯干扰。原有自动优化仍按原阈值处理。
        Tone tone = detectFaces ? Tone.measure(photo) : null;
        double face = tone != null && tone.eyeFraction >= .075f ? tone.face : -1;
        Bitmap small = Engine.fit(photo, 256);
        int width = small.getWidth(), height = small.getHeight();
        int[] pixels = new int[width * height];
        small.getPixels(pixels, 0, width, 0, 0, width, height);
        if (small != photo) small.recycle();
        if (face <= 0) return new SmartAnalysis(pixels, -1);
        // 低照度下，旧版 FaceDetector 容易把灯牌当作面部。只有明确的近景主体
        // 或有足够肤色支持的明亮面部，才优先于夜景。检测信息不会写入配方。
        SmartAnalysis background = new SmartAnalysis(pixels, -1);
        if (background.scene == Scene.NIGHT && tone.eyeFraction < .12f &&
                (face < .30 || !hasSkinSupport(pixels, width, height, tone))) return background;
        return new SmartAnalysis(pixels, face);
    }

    private static boolean hasSkinSupport(int[] pixels, int width, int height, Tone face) {
        int x = Math.round(face.faceX * width), y = Math.round(face.faceY * height);
        int d = Math.max(1, Math.round(face.eyeFraction * width));
        int count = 0, skin = 0;
        for (int row = Math.max(0, y - d / 3); row < Math.min(height, y + d); row++) {
            for (int col = Math.max(0, x - d * 2 / 3); col < Math.min(width, x + d * 2 / 3); col++) {
                int rgb = pixels[row * width + col];
                int r = Color.red(rgb), g = Color.green(rgb), b = Color.blue(rgb);
                int span = r - b;
                if (span > 10 && span < 148 && g - b > -4 && g - b < span * .8 && g > 35) skin++;
                count++;
            }
        }
        return skin > count * .30;
    }

    // 只分析低分辨率图像。用全局色温为缺少样本的亮度段提供稳定的估计。
    SmartAnalysis(int[] pixels, double face) {
        this.face = face;
        double count = pixels.length, globalWarm = 0, globalTint = 0, spread = 0, snow = 0, gold = 0, dark = 0;
        int[] hist = new int[256];
        double[] weight = new double[3];
        for (int pixel : pixels) {
            double r = Color.red(pixel), g = Color.green(pixel), b = Color.blue(pixel);
            double y = (54 * r + 183 * g + 19 * b) / 256;
            double c = Math.max(r, Math.max(g, b)) - Math.min(r, Math.min(g, b));
            hist[(int) Math.round(y)]++;
            if (y < 42) dark++;
            if (y > 168 && c < 55 && b + 9 >= r) snow++;
            if (y > 82 && r - b > 50 && r - g > 12 && g > b) gold++;
            spread += c;
            globalWarm += r - b;
            globalTint += (r + b) / 2 - g;
            double low = bound((127.5 - y) / 81.6, 0, 1), high = bound((y - 127.5) / 81.6, 0, 1);
            for (int k = 0; k < 3; k++) {
                double fraction = k == 0 ? low : k == 2 ? high : 1 - low - high;
                warmth[k] += (r - b) * fraction;
                tint[k] += ((r + b) / 2 - g) * fraction;
                weight[k] += fraction;
            }
        }
        levels = new double[]{percentile(hist, count * .10), percentile(hist, count * .50), percentile(hist, count * .90)};
        color = spread / count;
        for (int k = 0; k < 3; k++) {
            warmth[k] = (warmth[k] + globalWarm * .10) / (weight[k] + count * .10);
            tint[k] = (tint[k] + globalTint * .10) / (weight[k] + count * .10);
        }
        if (face > 0) scene = Scene.PORTRAIT;
        else if (levels[1] < 47 || (levels[1] < 80 && dark > count * .34)) scene = Scene.NIGHT;
        else if (gold > count * .09 || (gold > count * .035 && levels[1] < 120)) scene = Scene.SUNSET;
        else if (snow > count * .30 && levels[1] > 135) scene = Scene.SNOW;
        else scene = Scene.DAYLIGHT;
    }

    double mid() { return levels[1]; }

    private static double percentile(int[] hist, double target) {
        int count = 0;
        for (int i = 0; i < hist.length; i++) if ((count += hist[i]) >= target) return i;
        return 255;
    }

    private static double[] difference(double[] target, double[] source, double gain, double limit) {
        double[] result = new double[3];
        for (int i = 0; i < 3; i++) result[i] = bound((target[i] - source[i]) * gain, -limit, limit);
        return result;
    }

    String advice(SmartAnalysis reference) {
        if (reference.levels[1] < 44) return "参考图偏暗，建议先仅匹配颜色";
        if (Math.abs(reference.levels[1] - levels[1]) > 80) return "明暗差异较大，可降低匹配强度";
        for (double warm : reference.warmth) {
            if (Math.abs(warm) > 70 || reference.color > 100) return "参考图色彩浓烈，建议降低匹配强度";
        }
        return null;
    }

    SmartLook matching(SmartAnalysis reference) {
        double[] light = difference(reference.levels, levels, .68, 40);
        for (int i : new int[]{0, 2}) light[i] = bound(light[i], light[1] - 32, light[1] + 32);
        return new SmartLook("参考图调色", true, 65, true, false,
            difference(reference.warmth, warmth, .82, 60), difference(reference.tint, tint, .72, 34),
            light, bound((reference.color + 18) / (color + 18), .45, 1.55));
    }

    private SmartLook style(String name, Scene chosen, double[] warm, double[] magenta, double[] base, double saturation) {
        double goal = chosen == Scene.NIGHT ? 54 : chosen == Scene.SNOW ? 188 : chosen == Scene.SUNSET ? 108 : 122;
        boolean portrait = chosen == Scene.PORTRAIT;
        double mid = portrait && face > 0 ? face * 255 : levels[1];
        double lift = bound(((portrait ? 150 : goal) - mid) * .27, -11, portrait ? 23 : 14);
        double contrast = bound((166 - levels[2] + levels[0]) * .08, -6, 8);
        double[] light = {base[0] + lift * .6 - contrast, base[1] + lift, base[2] + contrast};
        return new SmartLook(name, false, 85, portrait, true, warm, magenta, light, saturation);
    }

    SmartLook recommendation(String name, Scene chosen) {
        switch (name) {
            case "自然肤色": return style(name, chosen, new double[]{1,5,3}, new double[]{0,2,0}, new double[]{5,7,-3}, 1.01);
            case "奶油": return style(name, chosen, new double[]{9,16,12}, new double[]{2,4,1}, new double[]{16,14,-4}, 0.78);
            case "日系": return style(name, chosen, new double[]{-19,-10,-4}, new double[]{-5,-4,-2}, new double[]{17,14,5}, 0.84);
            case "暖金": return style(name, chosen, new double[]{4,24,37}, new double[]{-1,-4,-7}, new double[]{-5,4,6}, 1.12);
            case "电影感": return style(name, chosen, new double[]{-28,-5,26}, new double[]{-7,1,-4}, new double[]{-10,-5,4}, 0.83);
            case "柔光": return style(name, chosen, new double[]{7,11,6}, new double[]{4,6,2}, new double[]{20,10,-10}, 0.86);
            case "清透": return style(name, chosen, new double[]{-12,-4,-2}, new double[]{-4,-1,0}, new double[]{-9,4,10}, 1.08);
            case "冷白": return style(name, chosen, new double[]{-10,-17,-8}, new double[]{0,-2,-1}, new double[]{0,10,6}, 0.68);
            case "蓝调": return style(name, chosen, new double[]{-32,-23,-11}, new double[]{4,2,-1}, new double[]{-6,-4,3}, 1.01);
            case "黑金": return style(name, chosen, new double[]{0,20,40}, new double[]{0,-4,-8}, new double[]{-9,-1,8}, 0.63);
            case "霓虹": return style(name, chosen, new double[]{-24,-10,5}, new double[]{9,14,8}, new double[]{3,10,4}, 1.27);
            case "低饱和": return style(name, chosen, new double[]{-4,1,5}, new double[]{1,1,0}, new double[]{9,5,0}, 0.42);
            case "自然": return style(name, chosen, new double[]{0,2,1}, new double[]{0,0,0}, new double[]{1,4,1}, 1.02);
            case "通透": return style(name, chosen, new double[]{-6,-3,0}, new double[]{-3,0,0}, new double[]{-10,4,10}, 1.14);
            case "氛围": return style(name, chosen, new double[]{-18,3,16}, new double[]{8,9,4}, new double[]{-3,-7,3}, 0.91);
            case "胶片": return style(name, chosen, new double[]{0,14,21}, new double[]{5,0,-4}, new double[]{13,-2,-5}, 0.81);
            case "暖调": return style(name, chosen, new double[]{14,28,26}, new double[]{-2,-2,0}, new double[]{1,4,1}, 1.05);
            case "冷调": return style(name, chosen, new double[]{-25,-24,-12}, new double[]{0,0,-2}, new double[]{0,2,2}, 0.96);
            default: throw new IllegalArgumentException("未知风格");
        }
    }
}

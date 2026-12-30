#include <jni.h>
#include <android/bitmap.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace {
using V = float __attribute__((ext_vector_type(3)));
inline float unit(float v) { return std::clamp(v, 0.f, 1.f); }
inline V clipped(V v) { return {unit(v.x), unit(v.y), unit(v.z)}; }
inline V gray(float v) { return {v, v, v}; }
inline float lum(V v) { return .2126f * v.x + .7152f * v.y + .0722f * v.z; }
inline V read(const float *p) { return {p[0], p[1], p[2]}; }
inline V rgb(const uint8_t *p) { return V{float(p[0]), float(p[1]), float(p[2])} * (1.f / 255); }
inline V lerp(V a, V b, float t) { return a + (b - a) * t; }

// 五个亮度节点之间做三次插值，斜率连续，天空不会出现折线。
float curve(float y, const float *f) {
    float u = 4 * y;
    int i = std::clamp(int(u), 0, 3);
    float t = u - i, a = f[i], b = f[i + 1];
    float m = i == 0 ? b - a : .5f * (b - f[i - 1]);
    float n = i == 3 ? b - a : .5f * (f[i + 2] - a);
    return (a + t * (m + t * (3 * (b - a) - 2 * m - n + t * (m + n - 2 * (b - a))))) / 255.f;
}

V palette(V p, const float *f) {
    float y = lum(p), q = 1 - y;
    float hi = std::max({p.x, p.y, p.z}), lo = std::min({p.x, p.y, p.z});
    float delta = hi - lo;
    V tint = (read(f + 6) * (q * q) + read(f + 9) * (2 * q * y) + read(f + 12) * (y * y)) / 255.f;
    float light = curve(y, f);
    V chroma = {};
    if (delta > .0001f) {
        float hue = hi == p.x ? (p.y - p.z) / delta :
                    hi == p.y ? 2 + (p.z - p.x) / delta : 4 + (p.x - p.y) / delta;
        if (hue < 0) hue += 6;
        float lane = hue < 1 ? hue * 2 : hue < 4 ? hue + 1 : 5 + (hue - 4) * 1.5f;
        int i = std::min(7, int(lane));
        V band = lerp(read(f + 15 + i * 3), read(f + 15 + (i + 1) % 8 * 3), lane - i);
        light += band.z * std::min(1.f, delta * 5.5f) / 255.f;
        float h = hue + band.x / 60;
        if (h < 0) h += 6;
        if (h >= 6) h -= 6;
        float x = 1 - std::abs(std::fmod(h, 2.f) - 1);
        const V wheel[] = {{1,x,0}, {x,1,0}, {0,1,x}, {0,x,1}, {x,0,1}, {1,0,x}};
        V color = wheel[std::clamp(int(h), 0, 5)];
        chroma = (color - gray(lum(color))) * (std::max(0.f, 1 + (f[5] + band.y) / 100.f) * delta);
    }
    V base = clipped(tint + gray(light));
    float k = 1;
    for (int i = 0; i < 3; ++i) {
        if (chroma[i] > .0001f) k = std::min(k, (1 - base[i]) / chroma[i]);
        if (chroma[i] < -.0001f) k = std::min(k, -base[i] / chroma[i]);
    }
    return clipped(base + chroma * k);
}

inline V lookup(const float *table, int n, V rgb) {
    V p = clipped(rgb) * float(n - 1);
    int r = std::min(int(p.x), n - 2), g = std::min(int(p.y), n - 2), b = std::min(int(p.z), n - 2);
    auto *t = table + ((b * n + g) * n + r) * 3;
    auto rg = [&](const float *v) {
        auto row = [&](const float *line) { return lerp(read(line), read(line + 3), p.x - r); };
        return lerp(row(v), row(v + n * 3), p.y - g);
    };
    return lerp(rg(t), rg(t + n * n * 3), p.z - b);
}

struct Pixels {
    JNIEnv *env;
    jobject bitmap;
    AndroidBitmapInfo meta{};
    void *data = nullptr;
    Pixels(JNIEnv *e, jobject b) : env(e), bitmap(b) {
        if (!AndroidBitmap_getInfo(e, b, &meta) && meta.format == ANDROID_BITMAP_FORMAT_RGBA_8888)
            AndroidBitmap_lockPixels(e, b, &data);
    }
    uint8_t *at(int x, int y) const {
        return static_cast<uint8_t *>(data) + size_t(y) * meta.stride + 4 * x;
    }
    ~Pixels() { if (data) AndroidBitmap_unlockPixels(env, bitmap); }
};

inline float hash(int x, int y) {
    uint32_t h = x * 0x9e3779b9u + y * 0x85ebca6bu;
    h ^= h >> 15;
    h *= 0xc2b2ae35u;
    h ^= h >> 16;
    return float(h & 65535) / 65535.f - .5f;
}

constexpr int smartSize = 17;
V microDetail(const Pixels &src, V pixel, int x, int y, float amount) {
    const int w = src.meta.width, h = src.meta.height;
    const int r = std::max(1, std::max(w, h) / 650);
    V avg = (rgb(src.at(std::max(0,x-r),y)) + rgb(src.at(std::min(w-1,x+r),y)) +
             rgb(src.at(x,std::max(0,y-r))) + rgb(src.at(x,std::min(h-1,y+r)))) * .25f;
    V d = pixel - avg;
    return pixel + d * (amount * (amount > 0 ? 1.25f : .8f) * unit(1 - std::abs(lum(d)) * 3));
}

void render(const Pixels &src, Pixels &dest, float *k, const float *table, int n, const float *smart,
            const float *pro, float texture) {
    const int w = src.meta.width, h = src.meta.height;
    const float gain = std::exp2(k[0] * .48f);
    const float contrast = std::exp2(k[2] * .85f);
    const V balance = {k[9] * .15f + k[10] * .045f, -k[10] * .09f, -k[9] * .15f + k[10] * .055f};
    const float sx = 2.f / w, sy = 2.f / h;
    const int radius = std::max(2, std::max(w,h) / 128);
    // 同一组参数先合并为亮度表。逐像素只插值，不在滑动过程中反复计算幂函数。
    float scale[4097], shift[4097];
    for (int i = 0; i <= 4096; ++i) {
        float base = float(i) / 4096;
        float y = base * gain;
        if (gain > 1 && y > .78f) y = .78f + .22f * (y - .78f) / (y - .56f);
        y += k[1] * .22f * (.25f + 3 * y * (1 - y));
        y = (y - .45f) * contrast + .45f;
        float q = unit(y), o = 1 - q;
        y += k[3] * (.13f * q * q + .76f * q * q * o) + k[4] * (.055f * o * o + .87f * o * o * q);
        y += .22f * (k[5] * o * o * o + k[6] * q * q * q);
        y = y * (1 - k[13] * .21f) + k[13] * .16f;
        scale[i] = std::clamp((y + .06f) / (base + .06f), .32f, 2.3f);
        shift[i] = y - scale[i] * base;
    }
    for (int y = 0; y < h; ++y) {
        auto *in = src.at(0,y);
        auto *out = dest.at(0,y);
        for (int x = 0; x < w; ++x, in += 4, out += 4) {
            V p = rgb(in);
            if (texture) p = microDetail(src, p, x, y, texture);
            if (k[11] || k[15] || k[16]) {
                auto blur = [&](int r) {
                    return (rgb(src.at(std::max(0,x-r),y)) + rgb(src.at(std::min(w-1,x+r),y)) +
                            rgb(src.at(x,std::max(0,y-r))) + rgb(src.at(x,std::min(h-1,y+r)))) * .25f;
                };
                V d = p - blur(1);
                float detail = lum(d);
                p += gray(k[11] * detail * 1.55f);
                p -= d * (k[15] * unit(1 - std::abs(detail) * 9));
                if (k[16]) p += gray(std::clamp(lum(p - blur(radius)), -.16f, .16f) * k[16] * .82f);
            }
            float y0 = unit(lum(p));
            int i = std::min(4096, int(y0 * 4096 + .5f));
            p = p * scale[i] + gray(shift[i]) + balance * (4 * y0 * (1 - y0) + .08f);
            float chroma = std::max({p.x,p.y,p.z}) - std::min({p.x,p.y,p.z});
            float strength = std::max(0.f, (1 + k[7]) * (1 + k[8] * unit(1 - chroma * 1.45f)));
            p = lerp(gray(lum(p)), p, strength);
            if (table && k[17] > 0) p = lerp(p, lookup(table,n,p), k[17]);
            if (k[12]) {
                float u = (x + .5f) * sx - 1, v = (y + .5f) * sy - 1;
                float r = unit((u*u + v*v - .16f) * .64f);
                p *= 1 - k[12] * r * r * (3 - 2 * r) * .72f;
            }
            if (k[14]) p += gray((hash(x,y) + hash(y, x+1)) * k[14] * .145f);
            if (smart) p = lookup(smart, smartSize, p);
            if (pro) p = lookup(pro, smartSize, p);
            p = clipped(p) * 255.f + gray(.5f);
            out[0] = uint8_t(p.x); out[1] = uint8_t(p.y); out[2] = uint8_t(p.z); out[3] = 255;
        }
    }
}
}

extern "C" JNIEXPORT jfloatArray JNICALL Java_com_wxc_xingchen_Engine_makeLut(
        JNIEnv *env, jclass, jfloatArray spec) {
    constexpr int n = 33, count = 3 * n * n * n;
    if (env->GetArrayLength(spec) != 39) return nullptr;
    float f[39];
    env->GetFloatArrayRegion(spec, 0, 39, f);
    auto result = env->NewFloatArray(count);
    if (!result) return nullptr;
    float *data = env->GetFloatArrayElements(result, nullptr);
    if (!data) return nullptr;
    int i = 0;
    for (int b = 0; b < n; ++b) for (int g = 0; g < n; ++g) for (int r = 0; r < n; ++r) {
        V v = palette(V{float(r),float(g),float(b)} / float(n - 1), f);
        data[i++] = v.x; data[i++] = v.y; data[i++] = v.z;
    }
    env->ReleaseFloatArrayElements(result, data, 0);
    return result;
}

extern "C" JNIEXPORT jboolean JNICALL Java_com_wxc_xingchen_Engine_adjust(
        JNIEnv *env, jclass, jobject input, jobject output, jfloatArray params, jfloatArray lut, jint n,
        jfloatArray smart, jfloatArray pro, jfloat texture) {
    if (pro && env->GetArrayLength(pro) != smartSize * smartSize * smartSize * 3) return false;
    if (smart && env->GetArrayLength(smart) != smartSize * smartSize * smartSize * 3) return false;
    if (env->GetArrayLength(params) != 18 || (lut && (n < 2 || n > 65 ||
        env->GetArrayLength(lut) != n*n*n*3))) return false;
    float k[18];
    env->GetFloatArrayRegion(params, 0, 18, k);
    Pixels source(env, input), dest(env, output);
    if (!source.data || !dest.data || source.meta.width != dest.meta.width ||
        source.meta.height != dest.meta.height) return false;
    float *table = lut ? env->GetFloatArrayElements(lut, nullptr) : nullptr;
    if (lut && !table) return false;
    float *extra = smart ? env->GetFloatArrayElements(smart, nullptr) : nullptr;
    if (smart && !extra) {
        if (table) env->ReleaseFloatArrayElements(lut, table, JNI_ABORT);
        return false;
    }
    float *professional = pro ? env->GetFloatArrayElements(pro, nullptr) : nullptr;
    bool success = !pro || professional != nullptr;
    if (success) render(source, dest, k, table, n, extra, professional, texture);
    if (professional) env->ReleaseFloatArrayElements(pro, professional, JNI_ABORT);
    if (extra) env->ReleaseFloatArrayElements(smart, extra, JNI_ABORT);
    if (table) env->ReleaseFloatArrayElements(lut, table, JNI_ABORT);
    return success;
}

// 两次滑动窗口只需要一条扫描线，长边 4096 时也不分配第二张全尺寸位图。
extern "C" JNIEXPORT jboolean JNICALL Java_com_wxc_xingchen_Engine_soften(
        JNIEnv *env, jclass, jobject alpha, jint radius) {
    Pixels p(env,alpha);
    if (!p.data || radius < 1 || radius > 128) return false;
    int w=p.meta.width, h=p.meta.height;
    std::vector<int> row(std::max(w,h));
    for (int pass=0; pass<4; pass++) {
        bool column=pass%2;
        int count=column?w:h, side=column?h:w;
        for (int i=0;i<count;i++) {
            auto pixel=[&](int k) { return column?p.at(i,k):p.at(k,i); };
            for (int k=0;k<side;k++) row[k]=pixel(k)[0];
            auto value=[&](int k) { return row[std::clamp(k,0,side-1)]; };
            int sum=0;
            for (int j=-radius;j<=radius;j++) sum+=value(j);
            for (int k=0;k<side;k++) {
                auto *q=pixel(k);
                q[0]=q[1]=q[2]=uint8_t((sum+radius)/(2*radius+1));
                sum+=value(k+radius+1)-value(k-radius);
            }
        }
    }
    return true;
}

// 灰度蒙版可以比原图小。逐像素双线性采样，无选区的像素直接复制，避免色差。
extern "C" JNIEXPORT jboolean JNICALL Java_com_wxc_xingchen_Engine_localize(
        JNIEnv *env, jclass, jobject input, jobject output, jobject alpha, jfloat ev,
        jfloat warmth, jfloat saturation, jfloat texture, jboolean faceLight) {
    Pixels src(env,input), dst(env,output), mask(env,alpha);
    if (!src.data || !dst.data || !mask.data || src.meta.width != dst.meta.width ||
        src.meta.height != dst.meta.height || !mask.meta.width || !mask.meta.height) return false;
    const int w = src.meta.width, h = src.meta.height, mw = mask.meta.width, mh = mask.meta.height;
    const float gain = std::exp2(ev * .5f);
    const bool protect = faceLight && ev > 0;
    const V balance = {.14f * warmth, -.012f * warmth, -.14f * warmth};
    for (int y = 0; y < h; y++) {
        const float v = std::max(0.f, (y+.5f) * mh/h - .5f);
        const int t = std::min(int(v),mh-1), b = std::min(t+1,mh-1);
        for (int x = 0; x < w; x++) {
            auto *in=src.at(x,y), *out=dst.at(x,y);
            const float u=std::max(0.f, (x+.5f)*mw/w - .5f);
            const int l=std::min(int(u),mw-1), r=std::min(l+1,mw-1);
            auto line = [&](int iy) { return (1-(u-l))*mask.at(l,iy)[0]+(u-l)*mask.at(r,iy)[0]; };
            const float mix = ((1-(v-t))*line(t)+(v-t)*line(b))/255.f;
            if (mix <= 0) { __builtin_memcpy(out,in,4); continue; }
            V base=rgb(in), p=texture ? microDetail(src,base,x,y,texture) : base;
            float lift = gain;
            if (protect) {
                // 与 iOS 的线性补光曲线一致。这里的像素是显示值，用平方近似还原线性亮度。
                const float peak = unit(std::max({p.x,p.y,p.z}));
                lift = gain / std::sqrt(1 + (gain*gain - 1) * peak*peak);
            }
            p=lerp(gray(lum(p)),p,1+saturation)*lift+balance;
            p=clipped(lerp(base,clipped(p),mix))*255.f+gray(.5f);
            out[0]=uint8_t(p.x); out[1]=uint8_t(p.y); out[2]=uint8_t(p.z); out[3]=255;
        }
    }
    return true;
}

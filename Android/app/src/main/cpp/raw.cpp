#include <jni.h>
#include <android/bitmap.h>
#include "libraw/libraw.h"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <array>
#include <memory>
#include <string>

namespace {
struct Utf {
    JNIEnv *env;
    jstring string;
    const char *path;
    Utf(JNIEnv *e, jstring s) : env(e), string(s), path(e->GetStringUTFChars(s, nullptr)) {}
    ~Utf() { if (path) env->ReleaseStringUTFChars(string, path); }
};

struct Bounds {
    int x, y, w, h;
};

// Nikon 的传感器外圈可能有校准像素。使用机身记录的有效画框，与内嵌 JPEG 对齐。
Bounds bounds(const libraw_image_sizes_t &s) {
    auto c = s.raw_inset_crops[0];
    if (c.cwidth > 0 && c.cheight > 0 && c.cleft + c.cwidth <= s.width &&
        c.ctop + c.cheight <= s.height) return {c.cleft, c.ctop, c.cwidth, c.cheight};
    return {0, 0, s.width, s.height};
}

template<size_t N>
std::string clean(const char (&field)[N]) {
    std::string s;
    for (size_t i = 0; i < N && field[i]; ++i) {
        unsigned char v = field[i];
        if (v >= 32 && v < 127) s.push_back(char(v));
    }
    return s;
}

bool openRaw(LibRaw &decoder, Utf &file) {
    if (!file.path) return false;
    decoder.imgdata.rawparams.max_raw_memory_mb = 512;
    return decoder.open_file(file.path) == LIBRAW_SUCCESS;
}

// 输出未压缩 RGB16。直接写入显影后的 16 位通道，不经过 Android 的 8 位显示位图。
bool writeTiff(const char *path, const libraw_processed_image_t &image, Bounds box, int orientation) {
    if (!path || image.bits != 16 || image.colors != 3 || box.x + box.w > image.width ||
        box.y + box.h > image.height || int64_t(image.width) * image.height * 6 > image.data_size) return false;
    // Android 支持的目标架构均为小端序。
    std::unique_ptr<FILE,decltype(&fclose)> file(fopen(path, "wb"), &fclose);
    if (!file) return false;
    FILE *out = file.get();
    auto word = [out](uint16_t v) { fwrite(&v, 2, 1, out); };
    auto dword = [out](uint32_t v) { fwrite(&v, 4, 1, out); };
    auto tag = [&](int id, int type, int count, int value) {
        word(id); word(type); dword(count); dword(value);
    };
    constexpr int fields = 11, depths = 8 + 2 + fields * 12 + 4, offset = depths + 6;
    word(0x4949); word(42); dword(8); word(fields);
    tag(256,4,1,box.w); tag(257,4,1,box.h); tag(258,3,3,depths);
    tag(259,3,1,1); tag(262,3,1,2); tag(273,4,1,offset);
    tag(274,3,1,orientation); tag(277,3,1,3); tag(278,4,1,box.h);
    tag(279,4,1,box.w*box.h*6); tag(284,3,1,1);
    dword(0); word(16); word(16); word(16);
    for (int i = 0; i < box.h; i++) {
        auto *data = image.data + (size_t(i + box.y) * image.width + box.x) * 6;
        if (fwrite(data, 6, box.w, out) != size_t(box.w)) return false;
    }
    return fflush(out)==0 && ferror(out)==0;
}
}

#define ENTRY(name) extern "C" JNIEXPORT name JNICALL
ENTRY(jobjectArray) Java_com_wxc_xingchen_Engine_rawInfo(JNIEnv *env, jclass, jstring file) {
    try {
        Utf path(env, file);
        LibRaw decoder;
        if (!openRaw(decoder, path)) return nullptr;
        auto &d = decoder.imgdata;
        auto crop = bounds(d.sizes);
        auto &t = d.other;
        auto fn = decoder.unpack_function_name();
        std::string fields[] = {clean(d.idata.make), clean(d.idata.model),
            clean(d.lens.Lens), std::to_string(t.focal_len), std::to_string(t.aperture),
            std::to_string(t.shutter), std::to_string(t.iso_speed), std::to_string(t.timestamp),
            std::to_string(crop.w), std::to_string(crop.h), std::to_string(d.sizes.flip),
            fn ? fn : "", std::to_string(d.thumbnail.twidth), std::to_string(d.thumbnail.theight)};
        int n = int(sizeof(fields) / sizeof(*fields));
        auto out = env->NewObjectArray(n, env->FindClass("java/lang/String"), nullptr);
        if (!out) return nullptr;
        for (int i = 0; i < n; i++) {
            auto value = env->NewStringUTF(fields[i].c_str());
            if (!value) return nullptr;
            env->SetObjectArrayElement(out, i, value);
            env->DeleteLocalRef(value);
        }
        return out;
    } catch (...) { return nullptr; }
}

ENTRY(jbyteArray) Java_com_wxc_xingchen_Engine_embedded(JNIEnv *env, jclass, jstring file, jint edge) {
    try {
        Utf path(env, file);
        LibRaw decoder;
        if (!openRaw(decoder, path)) return nullptr;
        auto &d = decoder.imgdata;
        // 缩略图优先找足够清晰且体积最小的预览，导出使用最大预览。
        int chosen = -1, best = 0;
        for (int i = 0; i < d.thumbs_list.thumbcount && i < LIBRAW_THUMBNAIL_MAXCOUNT; ++i) {
            auto &t = d.thumbs_list.thumblist[i];
            if (t.tformat != LIBRAW_INTERNAL_THUMBNAIL_JPEG || t.tlength > 48u * 1024 * 1024) continue;
            int side = std::max(int(t.twidth), int(t.theight));
            int score = (edge > 0 && side >= edge) ? 200000 - side : side;
            if (score > best) { chosen = i; best = score; }
        }
        if (chosen < 0 || decoder.unpack_thumb_ex(chosen) != LIBRAW_SUCCESS) return nullptr;
        auto &t = d.thumbnail;
        if (!t.thumb || t.tformat != LIBRAW_THUMBNAIL_JPEG || t.tlength < 32 || t.tlength > 48u * 1024 * 1024)
            return nullptr;
        auto out = env->NewByteArray(int(t.tlength));
        if (out) env->SetByteArrayRegion(out, 0, int(t.tlength), reinterpret_cast<jbyte *>(t.thumb));
        return out;
    } catch (...) { return nullptr; }
}

ENTRY(jobject) Java_com_wxc_xingchen_Engine_develop(JNIEnv *env, jclass cls, jstring file, jint edge,
        jint ev, jint warmth, jint tint, jint noise, jboolean recover, jstring dest, jint orientation) {
    try {
        Utf path(env, file);
        auto decoder = std::make_unique<LibRaw>();
        if (!openRaw(*decoder, path)) return nullptr;
        auto &d = decoder->imgdata;
        auto &s = d.sizes;
        if (int64_t(s.raw_width) * s.raw_height > 65000000LL || !s.width || !s.height) return nullptr;
        auto box = bounds(s);
        auto &p = d.params;
        int step = edge > 0 && std::max(box.w, box.h) >= 2 * edge ? 2 : 1;
        p.half_size = step == 2;
        p.user_flip = 0; // Java 统一处理 RAW 与预览的方向，防止竖拍被旋转两次。
        p.use_camera_wb = 1;
        p.output_color = 1;
        p.output_bps = dest ? 16 : 8;
        p.user_qual = step == 2 ? 0 : 3;
        p.highlight = recover ? 2 : 0;
        p.auto_bright_thr = .005f;
        p.threshold = std::clamp(int(noise), 0, 100) * 3.f;
        const auto &wb = d.color.cam_mul;
        if ((warmth || tint) && wb[0] > 0 && wb[1] > 0 && wb[2] > 0) {
            float gain = std::exp2(warmth * .006f), green = std::exp2(tint * -.0035f);
            p.user_mul[0] = wb[0] * gain;
            p.user_mul[1] = wb[1] * green;
            p.user_mul[2] = wb[2] / gain;
            p.user_mul[3] = (wb[3] > 0 ? wb[3] : wb[1]) * green;
        }
        // 在解码器应用输出曲线前调节曝光，保留 RAW 阴影层次。
        p.bright = std::exp2(std::clamp(int(ev), -300, 300) / 100.f);
        if (decoder->unpack() || decoder->dcraw_process()) return nullptr;
        int error = 0;
        using Image = std::unique_ptr<libraw_processed_image_t, decltype(&LibRaw::dcraw_clear_mem)>;
        Image image(decoder->dcraw_make_mem_image(&error), &LibRaw::dcraw_clear_mem);
        decoder.reset();
        if (error || !image || image->type != LIBRAW_IMAGE_BITMAP) return nullptr;
        if (dest) {
            Utf output(env, dest);
            if (!writeTiff(output.path, *image, box, orientation) && !env->ExceptionCheck())
                env->ThrowNew(env->FindClass("java/io/IOException"), "TIFF write failed");
            return nullptr;
        }
        if (image->bits != 8 ||
            (image->colors != 3 && image->colors != 1)) return nullptr;
        int x0 = box.x / step, y0 = box.y / step;
        int w = std::min(box.w / step, image->width - x0), h = std::min(box.h / step, image->height - y0);
        if (w < 1 || h < 1 || int64_t(image->width) * image->height * image->colors > image->data_size) return nullptr;
        float scale = edge > 0 ? std::min(1.f, float(edge) / std::max(w, h)) : 1.f;
        int dw = std::max(1, int(std::round(w * scale))), dh = std::max(1, int(std::round(h * scale)));
        auto method = env->GetStaticMethodID(cls, "blank", "(II)Landroid/graphics/Bitmap;");
        if (!method) return nullptr;
        auto out = env->CallStaticObjectMethod(cls, method, dw, dh);
        if (env->ExceptionCheck() || !out) return nullptr;
        AndroidBitmapInfo info{};
        void *ptr;
        if (AndroidBitmap_getInfo(env, out, &info) || info.format != ANDROID_BITMAP_FORMAT_RGBA_8888 ||
            AndroidBitmap_lockPixels(env, out, &ptr)) return nullptr;
        for (int y = 0; y < dh; ++y) {
            int sy = y0 + (y * h + h / 2) / dh;
            const auto *in = image->data + size_t(sy) * image->width * image->colors;
            auto *dst = reinterpret_cast<uint8_t *>(ptr) + size_t(y) * info.stride;
            for (int x = 0; x < dw; ++x) {
                int sx = x0 + (x * w + w / 2) / dw;
                auto *v = in + sx * image->colors;
                *dst++ = v[0];
                *dst++ = image->colors == 1 ? v[0] : v[1];
                *dst++ = image->colors == 1 ? v[0] : v[2];
                *dst++ = 255;
            }
        }
        AndroidBitmap_unlockPixels(env, out);
        return out;
    } catch (...) { return nullptr; }
}

import Foundation
import ImageIO
import CoreImage
import CoreImage.CIFilterBuiltins

enum RAWMode: String, Codable {
    case native = "RAW 显影"
    case preview = "内嵌预览"
    case archive = "仅保存原片"
}

struct RAWOptions: Codable, Equatable {
    var ev = 0.0
    var temperature = 0.0
    var boost = 0.0
    var noise = 0.0
    var optics = true
    var recover = true
    // 默认为传感器数据显影。只有用户明确切换后才使用机内已经处理过的预览。
    var cameraPreview: Bool?
}

struct RAWProfile: Codable, Equatable {
    var mode: RAWMode
    var optics = false
    var recovery = false
    var noise = false

    // 可创建滤镜并不代表当前系统具备该种压缩的解码器，实际渲染一帧再启用显影。
    static func inspect(_ url: URL) -> RAWProfile {
        if let raw = CIRAWFilter(imageURL: url) {
            raw.scaleFactor = 0.125
            if let image = raw.outputImage, image.extent.width > 0, image.extent.height > 0,
               CIContext(options: [.cacheIntermediates: false]).createCGImage(image, from: image.extent) != nil {
                var profile = RAWProfile(mode: .native)
                profile.optics = raw.isLensCorrectionSupported
                profile.noise = raw.isLuminanceNoiseReductionSupported
                if #available(iOS 26, *) { profile.recovery = raw.isHighlightRecoverySupported }
                return profile
            }
        }
        return RAWProfile(mode: preview(url, maxSide: 480) == nil ? .archive : .preview)
    }

    static func preview(_ url: URL, maxSide: Int) -> CIImage? {
        embedded(url, maxSide: maxSide) ?? CIRAWFilter(imageURL: url)?.previewImage
    }

    static func embedded(_ url: URL, maxSide: Int) -> CIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: false,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let embedded = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) {
            return CIImage(cgImage: embedded)
        }
        return nil
    }

    static func develop(_ shot: Shot, options: RAWOptions, maxSide: Int, live: Bool = false) throws -> CIImage {
        guard let raw = CIRAWFilter(imageURL: shot.original) else { throw Note("无法读取 RAW 数据，请分享原文件。") }
        if live { raw.isDraftModeEnabled = true }
        if maxSide > 0 {
            raw.scaleFactor = min(1, Float(maxSide) / max(1, Float(max(raw.nativeSize.width, raw.nativeSize.height))))
        }
        raw.exposure += Float(options.ev)
        if options.temperature != 0 { raw.neutralTemperature = Float(options.temperature) }
        if options.boost != 0 { raw.boostAmount = max(0, min(1, raw.boostAmount + Float(options.boost))) }
        if options.noise > 0 && raw.isLuminanceNoiseReductionSupported { raw.luminanceNoiseReductionAmount = Float(options.noise) }
        if raw.isLensCorrectionSupported { raw.isLensCorrectionEnabled = options.optics }
        if #available(iOS 26, *), raw.isHighlightRecoverySupported { raw.isHighlightRecoveryEnabled = options.recover }
        guard let image = raw.outputImage else { throw Note("RAW 显影失败，请导出原文件。") }
        return image
    }
}

import CoreML
import Vision
import CoreGraphics

// 人像模型只在本机按需加载。预览、导出与选片可以同时发起请求，复用同一模型时串行推理。
enum PortraitModels {
    private static let models = NSCache<NSString,MLModel>()
    private static let lock = NSLock()

    static func releasePreviews() { models.removeAllObjects() }

    static func prediction(_ name: String, _ image: CGImage) throws -> MLFeatureProvider {
        guard let url = Bundle.main.url(forResource:name,withExtension:"mlmodelc") else {
            throw Note("本机人像识别不可用")
        }
        let input = try MLFeatureValue(cgImage:image,pixelsWide:256,pixelsHigh:256,
            pixelFormatType:kCVPixelFormatType_32BGRA,
            options:[.cropAndScale:VNImageCropAndScaleOption.scaleFill.rawValue])
        let features = try MLDictionaryFeatureProvider(dictionary:["photo":input])
        lock.lock()
        defer { lock.unlock() }
        let model: MLModel
        if let cached = models.object(forKey:name as NSString) {
            model = cached
        } else {
            let config = MLModelConfiguration()
            config.computeUnits = .cpuOnly
            model = try MLModel(contentsOf:url,configuration:config)
            models.setObject(model,forKey:name as NSString)
        }
        return try model.prediction(from:features)
    }

    // 苹果人脸框来自左下角坐标系。模型在摆正的方形裁片中定位五官，再映射回原片。
    static func landmarks(_ image: CGImage, box: CGRect, roll: CGFloat) throws -> [CGPoint] {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let side = max(box.width*w,box.height*h)*1.55
        let cx = box.midX*w, cy = box.midY*h-0.035*side
        guard side>0, let space = CGColorSpace(name:CGColorSpace.sRGB),
              let context = CGContext(data:nil,width:256,height:256,bitsPerComponent:8,bytesPerRow:0,
                space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return [] }
        context.interpolationQuality = .high
        context.translateBy(x:128,y:128)
        context.scaleBy(x:256/side,y:256/side)
        context.rotate(by:-roll)
        context.translateBy(x:-cx,y:cy-h)
        context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        guard let crop = context.makeImage() else { return [] }
        let output = try prediction("PortraitPoints",crop)
        guard let score = output.featureValue(for:"presence")?.multiArrayValue, score[0].floatValue>0,
              let points = output.featureValue(for:"landmarks")?.multiArrayValue,
              points.count == 478*3 else { return [] }
        let c = cos(roll), s = sin(roll)
        var located = [CGPoint]()
        located.reserveCapacity(478)
        for i in 0..<478 {
            let u = (CGFloat(points[i*3].doubleValue)-128)*side/256
            let v = (CGFloat(points[i*3+1].doubleValue)-128)*side/256
            guard u.isFinite, v.isFinite else { return [] }
            located.append(CGPoint(x:(cx+u*c+v*s)/w,y:(cy+v*c-u*s)/h))
        }
        return located
    }
}

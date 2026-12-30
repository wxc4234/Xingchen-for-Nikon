import Vision
import CoreML
import UIKit
import ImageIO
import CryptoKit

struct DetectedFace: Sendable {
    var box: CGRect
    var eyes: [[CGPoint]]
    var lips: [CGPoint]
    var contour: [CGPoint] = []

    // 沿眼角连线旋正后估计眼睑开合。缺少关键点、小脸或侧脸不作闭眼判断。
    static func openness(_ contour: [CGPoint], in size: CGSize) -> Double? {
        let points = contour.map { CGPoint(x: $0.x*size.width, y: $0.y*size.height) }
        guard points.count >= 5, let a = points.min(by: { $0.x < $1.x }),
              let b = points.max(by: { $0.x < $1.x }) else { return nil }
        let w = hypot(b.x-a.x,b.y-a.y)
        guard w >= 7, abs(b.y-a.y) < w * 0.6 else { return nil }
        let values = points.map { (($0.y-a.y)*(b.x-a.x) - ($0.x-a.x)*(b.y-a.y)) / w }
        return Double(((values.max() ?? 0) - (values.min() ?? 0)) / w)
    }

    func possiblyClosed(in size: CGSize) -> Bool? {
        // 与 Android 使用相同的上下眼睑间距和眼角间距，过小的侧脸不作结论。
        if eyes.count == 2 && eyes.allSatisfy({ $0.count == 6 }) {
            func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
                hypot((a.x-b.x)*size.width,(a.y-b.y)*size.height)
            }
            let widths = eyes.map { distance($0[0],$0[3]) }
            let narrow = min(widths[0],widths[1])
            guard narrow>=7, narrow>=max(widths[0],widths[1])*0.55 else { return nil }
            return zip(eyes,widths).allSatisfy { points,width in
                (distance(points[1],points[5])+distance(points[2],points[4]))/(2*width)<0.175
            }
        }
        let scores = eyes.compactMap { Self.openness($0,in: size) }
        guard scores.count == 2 else { return nil }
        return scores[0] < 0.17 && scores[1] < 0.17
    }
}

struct SelectionOption: Identifiable, Sendable {
    var id = UUID()
    var name: String
    var layer: LocalMask
}

// 只在用户选中工具时运行 Vision。保存的蒙版不包含人脸描述符和原片像素。
enum SceneVision {
    static func perform(_ request: VNRequest, on image: CGImage) throws {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        do { try handler.perform([request]) }
        catch {
            for case .cpu(let cpu) in MLComputeDevice.allComputeDevices {
                request.setComputeDevice(.cpu(cpu),for: .main)
            }
            try handler.perform([request])
        }
    }

    static func faces(_ image: CGImage) -> [DetectedFace] {
        let request = VNDetectFaceRectanglesRequest()
        try? perform(request,on:image)
        let visible = (request.results ?? []).filter { $0.confidence >= 0.45 && $0.boundingBox.width > 0.04 }
        return visible.sorted { $0.boundingBox.midX < $1.boundingBox.midX }.prefix(12).map { face in
            let b = face.boundingBox
            let box = CGRect(x:b.minX,y:1-b.maxY,width:b.width,height:b.height)
            let angle = CGFloat(face.roll?.doubleValue ?? 0)
            guard let dots = try? PortraitModels.landmarks(image,box:box,roll:angle),dots.count == 478 else {
                return DetectedFace(box:box,eyes:[],lips:[])
            }
            func path(_ indices: [Int]) -> [CGPoint] { indices.map { dots[$0] } }
            return DetectedFace(box:box,eyes:[path([33,160,158,133,153,144]),path([362,385,387,263,373,380])],
                lips:path([61,185,40,37,0,267,270,409,291,375,321,314,17,84,91,146]),
                contour:path([10,338,297,332,284,251,389,356,454,323,361,288,397,365,379,378,400,
                              377,152,148,176,149,150,136,172,58,132,93,234,127,162,21,54,103,67,109]))
        }
    }

    private static func faceMask(_ face: DetectedFace, _ pixels: PixelSample, skin: Bool) -> [UInt8] {
        guard !face.contour.isEmpty else { return [] }
        let w = pixels.width, h = pixels.height
        var alpha = [UInt8](repeating:0,count:w*h)
        alpha.withUnsafeMutableBytes { memory in
            guard let ctx = CGContext(data:memory.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else { return }
            // 关键点以左上角为原点，绘制路径前将 Quartz 的左下角坐标转换一次。
            ctx.translateBy(x:0,y:CGFloat(h))
            ctx.scaleBy(x:1,y:-1)
            func region(_ points: [CGPoint],include: Bool) {
                ctx.beginPath()
                ctx.addLines(between:points.map { CGPoint(x:$0.x*CGFloat(w),y:$0.y*CGFloat(h)) })
                ctx.closePath()
                ctx.setFillColor(gray:include ? 1:0,alpha:1)
                ctx.drawPath(using:include ? .fill : .fillStroke)
            }
            region(face.contour,include:true)
            if skin {
                ctx.setLineWidth(max(1.5,face.box.width*CGFloat(w)*0.04))
                ctx.setStrokeColor(gray:0,alpha:1)
                for points in face.eyes + [face.lips] { region(points,include:false) }
            }
        }
        if skin {
            for i in alpha.indices where alpha[i] != 0 {
                let color = pixels.rgb(i)
                if color.x-color.z <= 3 || color.y < color.z-5 || color.y >= color.x+6 || color.x < 30 {
                    alpha[i] = 0
                }
            }
        }
        return alpha
    }

    static func option(_ kind: MaskKind, _ name: String, _ alpha: [UInt8], width w: Int, height h: Int) throws -> SelectionOption {
        guard alpha.count == w*h, alpha.contains(where: { $0>90 }),
              let provider = CGDataProvider(data: Data(alpha) as CFData),
              let mask = CGImage(width: w,height: h,bitsPerComponent: 8,bitsPerPixel: 8,bytesPerRow: w,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                    provider: provider,decode: nil,shouldInterpolate: true,intent: .defaultIntent),
              let bytes = UIImage(cgImage: mask).pngData() else {
            throw Note("没有识别到可用区域，可以改用画笔。")
        }
        var layer = LocalMask(kind: kind,map: bytes)
        layer.ev = kind == .face ? 40 : kind == .skin ? 0 : 15
        layer.texture = kind == .skin ? -15 : 0
        return SelectionOption(name: name,layer: layer)
    }

    static func selection(_ kind: MaskKind, image: CGImage) throws -> [SelectionOption] {
        if kind == .person || kind == .background { return try people(kind,image) }
        let pixels = try PixelSample(image,edge: 600)
        let w = pixels.width, h = pixels.height
        if kind == .sky {
            let mask = pixels.sky()
            guard mask.filter({ $0>0 }).count > w*h/100 else { throw Note("未识别到连续的天空，请用渐变或画笔。") }
            return [try option(kind, "天空",mask,width: w,height: h)]
        }
        let people = faces(image)
        guard !people.isEmpty else { throw Note("未检测到清晰人脸，未改变照片。可以使用圆形或画笔。") }
        var result = [SelectionOption]()
        for (id, face) in people.enumerated() {
            let alpha = faceMask(face,pixels,skin:kind == .skin)
            if let item = try? option(kind,"第 \(id+1) 位",alpha,width:w,height:h) { result.append(item) }
        }
        guard !result.isEmpty else { throw Note("没有找到可靠的面部轮廓，请用画笔选择。") }
        return result
    }

    // 人物与背景共用一次推断。只保留最后一张预览，缓存可随内存压力释放。
    private final class Separation {
        var subjects = [SelectionOption]()
        var background: SelectionOption?
    }
    private static let recent: NSCache<NSData,Separation> = {
        let cache = NSCache<NSData,Separation>()
        cache.countLimit = 1
        return cache
    }()

    static func releasePreviews() {
        recent.removeAllObjects()
        PortraitModels.releasePreviews()
    }

    private static func people(_ kind: MaskKind, _ image: CGImage) throws -> [SelectionOption] {
        // 仅缓存标准化输入的摘要。相同照片重新打开时可复用选区，无需保留预览原始像素。
        let sample = try PixelSample(image,edge:1024)
        let w = sample.width, h = sample.height
        var digest = SHA256()
        digest.update(data: [UInt8(w >> 8),UInt8(w & 255),UInt8(h >> 8),UInt8(h & 255)])
        digest.update(data: sample.data)
        let key = Data(digest.finalize()) as NSData
        let result = recent.object(forKey:key) ?? separate(image)
        guard let background = result.background, !result.subjects.isEmpty else {
            throw Note("未能分离人物和背景，未改变照片。可使用画笔或圆形。")
        }
        recent.setObject(result,forKey:key)
        return kind == .background ? [background] : result.subjects
    }

    private static func separate(_ image: CGImage) -> Separation {
        let result = Separation()
        let subjects = faces(image)
        let instances = VNGeneratePersonInstanceMaskRequest()
        try? perform(instances,on:image)
        var observation = instances.results?.first
        var ids = observation?.allInstances ?? IndexSet()
        if ids.isEmpty {
            // 部分系统的实例请求可能返回空结果。只接受包含人脸中心的前景，不把其他物体当作人。
            if !subjects.isEmpty {
                let foreground = VNGenerateForegroundInstanceMaskRequest()
                try? perform(foreground,on:image)
                observation = foreground.results?.first
                if let mask = observation?.instanceMask, CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 {
                    CVPixelBufferLockBaseAddress(mask,.readOnly)
                    defer { CVPixelBufferUnlockBaseAddress(mask,.readOnly) }
                    if let data = CVPixelBufferGetBaseAddress(mask) {
                        let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
                        for face in subjects {
                            let x = max(0,min(w-1,Int(CGFloat(w)*face.box.midX)))
                            let y = max(0,min(h-1,Int(CGFloat(h)*face.box.midY)))
                            let id = Int(data.load(fromByteOffset:y*CVPixelBufferGetBytesPerRow(mask)+x,as:UInt8.self))
                            if id > 0 { ids.insert(id) }
                        }
                    }
                }
            }
        }
        // 独立模型必须先通过脸部或人体位置核对，才可用于检验系统轮廓。
        let reference = try? PersonSelection.fallback(image,faces:subjects)
        func apply(_ all: PersonSelection, parts: [PersonSelection]) -> Bool {
            guard subjects.isEmpty || subjects.contains(where:{ all.contains($0.box) }),
                  let background = try? all.background() else { return false }
            let groups = parts.flatMap { (try? $0.individuals(subjects)) ?? [] }
            guard !groups.isEmpty else { return false }
            result.background = background
            result.subjects = groups.sorted { $0.0 < $1.0 }.prefix(12).enumerated().map { i, value in
                var item = value.1
                item.name = "第 \(i+1) 位"
                return item
            }
            return true
        }
        if let observation, !ids.isEmpty,
           let all = try? PersonSelection(observation.generateMask(forInstances:ids)),
           reference.map({ all.overlaps($0) }) ?? true {
            let parts = ids.prefix(12).compactMap { id in
                try? PersonSelection(observation.generateMask(forInstances:IndexSet(integer:id)))
            }
            if apply(all,parts:parts.isEmpty ? [all] : parts) { return result }
        }

        if let reference, apply(reference,parts:[reference]) { return result }

        // 无正脸、多人遮挡等情况可继续尝试系统的人物分割。
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? perform(request,on:image)
        if let mask = request.results?.first?.pixelBuffer,
           let plane = try? PersonSelection(mask), apply(plane,parts:[plane]) { return result }
        return result
    }
}

struct PixelSample: Sendable {
    let width: Int
    let height: Int
    var data: [UInt8]

    init(_ image: CGImage,edge: Int) throws {
        let ratio = min(1,Double(edge)/Double(max(image.width,image.height)))
        let w = max(1,Int(Double(image.width)*ratio)), h = max(1,Int(Double(image.height)*ratio))
        var pixels = [UInt8](repeating:0,count:w*h*4)
        try pixels.withUnsafeMutableBytes { buffer in
            guard let space = CGColorSpace(name:CGColorSpace.sRGB),
                  let context = CGContext(data:buffer.baseAddress,width:w,height:h,bitsPerComponent:8,bytesPerRow:4*w,
                      space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Note("无法读取取样颜色。") }
            context.interpolationQuality = .high
            context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        }
        width=w; height=h; data=pixels
    }
    func rgb(_ i: Int) -> SIMD3<Int> {
        SIMD3(Int(data[i*4]), Int(data[i*4+1]), Int(data[i*4+2]))
    }
    func sky() -> [UInt8] {
        // 先找从画面顶部连通的平滑色块。海水的颜色接近天空，但水纹与地平线通常有更大亮度变化。
        let w = width, h = height, side = max(2,max(width,height)/120)
        let cols = (w+side-1)/side
        let rows = (h+side-1)/side, count = cols*rows
        func candidate(_ c: SIMD3<Int>) -> Bool {
            let r=c.x, g=c.y, b=c.z
            return (b>95 && b-r>12 && b+8>=g && g>r-8) ||
                (min(r,g,b)>146 && max(r,g,b)-min(r,g,b)<50) ||
                (r>145 && r>=g && g>100 && g>=b && r-b<151)
        }
        func distance(_ a: SIMD3<Int>, _ b: SIMD3<Int>) -> Int {
            abs(a.x-b.x)+abs(a.y-b.y)+abs(a.z-b.z)
        }
        var colors = [SIMD3<Int>](repeating:.zero,count:count)
        var smooth = [Bool](repeating:false,count:count)
        var visible = smooth, queue = [Int]()
        for cell in 0..<count {
            let x = (cell%cols)*side, y = (cell/cols)*side
            var r=0, g=0, b=0, n=0, sum=0, squares=0
            for v in y..<min(y+side,h) {
                for u in x..<min(x+side,w) {
                    let c = rgb(v*w+u)
                    let l = (c.x+2*c.y+c.z)/4
                    r += c.x; g += c.y; b += c.z; n += 1
                    sum += l; squares += l*l
                }
            }
            let mean = SIMD3(r/n,g/n,b/n)
            colors[cell] = mean
            guard candidate(mean), n*squares-sum*sum < 49*n*n else { continue }
            smooth[cell] = true
            if y < max(1,h/25) {
                visible[cell] = true
                queue.append(cell)
            }
        }
        // 允许细电线两侧颜色接近的天空连通。高反差边缘本身不纳入选区。
        var head = 0
        let directions = [-cols,cols,-1,1]
        while head < queue.count {
            let i = queue[head]
            head += 1
            for step in directions {
                for jump in 1...3 {
                    let j = i+step*jump
                    guard j>=0, j<count, abs(i%cols-j%cols)<=jump else { break }
                    if visible[j] { break }
                    if smooth[j] {
                        if distance(colors[i],colors[j]) <= (jump==1 ? 56 : 20) {
                            visible[j] = true
                            queue.append(j)
                        }
                        break
                    }
                }
            }
        }
        var alpha = [UInt8](repeating:0,count:w*h)
        guard queue.count*100 > count, queue.count*100 < count*98 else { return alpha }
        // 回到像素级贴合边缘，避免色块边界在导出时形成方格。
        for y in 0..<h {
            for x in 0..<w {
                let i = y*w+x, cell = (y/side)*cols + x/side
                let c = rgb(i)
                if !candidate(c) { continue }
                if visible[cell] && distance(c,colors[cell]) < 68 { alpha[i]=255; continue }
                for step in directions {
                    let adjacent = cell+step
                    guard adjacent>=0, adjacent<count, abs(adjacent%cols-cell%cols)<=1, visible[adjacent] else { continue }
                    if distance(c,colors[adjacent]) < 55 { alpha[i]=255; break }
                }
            }
        }
        return alpha
    }
}

import CoreML
import Vision
import CoreGraphics

// 统一读取系统实例、前景以及离线模型的输出。坐标从原图左上角开始。
struct PersonSelection {
    let alpha: [UInt8]
    let width: Int
    let height: Int
    let center: CGFloat

    init(_ alpha: [UInt8],width: Int,height: Int) throws {
        var mass = 0, sum = 0
        for i in alpha.indices where alpha[i] > 127 {
            mass += 1
            sum += i % width
        }
        guard mass > max(8,alpha.count/2000), mass < alpha.count else {
            throw Note("未识别到可区分的主体。")
        }
        self.alpha = alpha
        self.width = width
        self.height = height
        self.center = CGFloat(sum)/CGFloat(mass*width)
    }

    init(_ mask: CVPixelBuffer) throws {
        CVPixelBufferLockBaseAddress(mask,.readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask,.readOnly) }
        guard let data = CVPixelBufferGetBaseAddress(mask) else { throw Note("人物选区不可用") }
        let w = CVPixelBufferGetWidth(mask),h = CVPixelBufferGetHeight(mask)
        let stride = CVPixelBufferGetBytesPerRow(mask),format = CVPixelBufferGetPixelFormatType(mask)
        guard format == kCVPixelFormatType_OneComponent8 || format == kCVPixelFormatType_OneComponent32Float else {
            throw Note("人物选区格式不可用")
        }
        var map = [UInt8](repeating:0,count:w*h)
        for y in 0..<h {
            let row = data.advanced(by:y*stride)
            for x in 0..<w {
                if format == kCVPixelFormatType_OneComponent8 {
                    map[y*w+x] = row.load(fromByteOffset:x,as:UInt8.self)
                } else {
                    let value = row.load(fromByteOffset:x*4,as:Float.self)
                    if value.isFinite { map[y*w+x] = UInt8(min(255,max(0,value*255))) }
                }
            }
        }
        try self.init(map,width:w,height:h)
    }

    func contains(_ box: CGRect) -> Bool {
        let x = min(width-1,max(0,Int(box.midX*CGFloat(width))))
        let y = min(height-1,max(0,Int(box.midY*CGFloat(height))))
        return alpha[y*width+x] > 127
    }

    // 有些运行环境返回的实例虽然覆盖脸部，但主体轮廓和原图的方向不一致。
    // 在归一化坐标比较前景交并比，允许发丝、衣物和遮挡产生的边缘差异。
    func overlaps(_ reference: PersonSelection) -> Bool {
        var intersection = 0, union = 0
        for y in 0..<64 {
            for x in 0..<64 {
                let px = (2*x+1)*width/128, py = (2*y+1)*height/128
                let qx = (2*x+1)*reference.width/128, qy = (2*y+1)*reference.height/128
                let a = alpha[py*width+px] > 127
                let b = reference.alpha[qy*reference.width+qx] > 127
                if a && b { intersection += 1 }
                if a || b { union += 1 }
            }
        }
        return union>0 && intersection*100 >= 55*union
    }

    func background() throws -> SelectionOption {
        try SceneVision.option(.background,"背景",alpha.map { 255-$0 },width:width,height:height)
    }

    func individuals(_ faces: [DetectedFace]) throws -> [(CGFloat,SelectionOption)] {
        let boxes = faces.map(\.box).filter { $0.width>0 && $0.height>0 && contains($0) }
        func person(_ map: [UInt8]) throws -> SelectionOption {
            try SceneVision.option(.person,"人物",map,width:width,height:height)
        }
        guard boxes.count>1 else { return [(boxes.first?.midX ?? center,try person(alpha))] }
        // 同一个实例包含多张脸时才再划分。按脸部大小归一化距离，降低衣服到头部的纵向权重。
        // 每个像素只属于一名人物，拆分前后保留完整的灰度边缘。
        var maps = Array(repeating:[UInt8](repeating:0,count:alpha.count),count:boxes.count)
        for i in alpha.indices where alpha[i] != 0 {
            let x = (CGFloat(i%width)+0.5)/CGFloat(width)
            let y = (CGFloat(i/width)+0.5)/CGFloat(height)
            var nearest = 0, best = CGFloat.infinity
            for (index,b) in boxes.enumerated() {
                let dx = (x-b.midX)/b.width, dy = (y-b.midY)/b.height
                let distance = dx*dx + dy*dy*0.07
                if distance < best { nearest=index;best=distance }
            }
            maps[nearest][i] = alpha[i]
        }
        return try boxes.indices.map { (boxes[$0].midX,try person(maps[$0])) }
    }

    // 备用模型适合近距离人像。只在有独立的人脸或人体检测结果时接受，防止误选山峰等前景。
    static func fallback(_ image: CGImage, faces: [DetectedFace]) throws -> PersonSelection {
        let candidates: [CGRect]
        if faces.isEmpty {
            let request = VNDetectHumanRectanglesRequest()
            try SceneVision.perform(request,on:image)
            candidates = (request.results ?? []).filter { $0.confidence >= 0.6 }.map { person in
                let b = person.boundingBox
                return CGRect(x:b.minX,y:1-b.maxY,width:b.width,height:b.height)
            }
        } else {
            candidates = faces.map(\.box)
        }
        guard !candidates.isEmpty else { throw Note("没有检测到清晰人物。") }
        let result = try predict(image)
        guard candidates.contains(where:result.contains), result.alpha.contains(where:{ $0>235 }) else {
            throw Note("未识别到与人物位置一致的轮廓。")
        }
        return result
    }

    static func predict(_ image: CGImage) throws -> PersonSelection {
        let side = 256
        let output = try PortraitModels.prediction("PersonMatte",image)
        guard let array = output.featureValue(for:"person")?.multiArrayValue,
              array.count == side*side, array.dataType == .float32,
              array.shape.suffix(2).map({ $0.intValue }) == [side,side] else { throw Note("人物选区不可用") }
        let strides = array.strides
        let row = strides[strides.count-2].intValue
        let col = strides[strides.count-1].intValue
        let levels = array.withUnsafeBufferPointer(ofType:Float.self) { values in
            var map = [UInt8](repeating:0,count:side*side)
            for y in 0..<side {
                for x in 0..<side {
                    let p = values[y*row+x*col]
                    if p.isFinite { map[y*side+x] = UInt8(min(255,max(0,p*255))) }
                }
            }
            return map
        }
        return try PersonSelection(levels,width:side,height:side)
    }
}

import Foundation
import CoreGraphics

// 分数只用于同一组的相对排序。拍摄时间不明的照片不按导入时间冒充连拍。
struct FrameReview: Identifiable, Sendable {
    var shot: Shot
    var id: UUID { shot.id }
    var detail: Int
    var clipped: Int
    var people: Int
    var checked: Int
    var closed: Int
    var signature: [Int]
    var readable: Bool { !signature.isEmpty }
    var score: Int { detail - min(45,clipped*2) - 35*closed + min(9,3*(checked-closed)) }
    var eyeLabel: String {
        if !readable { return "无法读取，请单独检查" }
        if people == 0 { return "未检出清晰人脸" }
        if closed > 0 { return "\(closed) 人疑似闭眼" }
        return checked == people ? "\(people) 人未见明显闭眼" : "部分眼睛无法判断"
    }
    var summary: String { readable ? "清晰度 \(detail) · 明暗溢出 \(clipped)%" : "" }

    static func analyze(_ shot: Shot, image: CGImage) throws -> FrameReview {
        let sample = try PixelSample(image,edge:448)
        let w = sample.width, h = sample.height
        guard w>5 && h>5 else { throw Note("照片太小") }
        let faces = SceneVision.faces(image)
        let size = CGSize(width:image.width,height:image.height)
        let eyes = faces.compactMap { $0.possiblyClosed(in:size) }
        var y = [Int](repeating:0,count:w*h), blocks = [Int](repeating:0,count:64)
        var counts = blocks, blown = 0
        var red = 0, blue = 0
        for i in y.indices {
            let c = sample.rgb(i)
            let luma = (c.x*54+c.y*183+c.z*19)>>8
            let ix = i%w*8/w+i/w*8/h*8
            y[i] = luma
            blocks[ix] += luma
            counts[ix] += 1
            red += c.x-c.y
            blue += c.z-c.y
            if luma < 5 || luma > 250 { blown += 1 }
        }
        let avg = y.reduce(0,+)/y.count
        var fingerprint = blocks.indices.map { blocks[$0]/max(1,counts[$0])-avg }
        fingerprint += [red/y.count,blue/y.count]
        // 在同一分辨率比较短/长距离对比度。排除平坦区与噪点，优先看面部范围。
        let boxes = faces.map { face in
            CGRect(x:face.box.minX*CGFloat(w),y:face.box.minY*CGFloat(h),
                   width:face.box.width*CGFloat(w),height:face.box.height*CGFloat(h))
        }
        var short = 0, long = 0, faceShort = 0, faceLong = 0
        for row in stride(from:2,to:h-2,by:2) {
            for col in stride(from:2,to:w-2,by:2) {
                let i = row*w+col
                let near = abs(y[i+1]-y[i-1])+abs(y[i+w]-y[i-w])
                let far = abs(y[i+2]-y[i-2])+abs(y[i+2*w]-y[i-2*w])
                if near+far < 32 { continue }
                let a = min(200,near), b = min(200,far)
                short += a
                long += b
                if boxes.contains(where:{ $0.contains(CGPoint(x:col,y:row)) }) {
                    faceShort += a
                    faceLong += b
                }
            }
        }
        func focus(_ a:Int,_ b:Int) -> Int { min(100,max(0,Int((Double(a)/Double(max(b,200))-0.44)*186))) }
        var detail = focus(short,long)
        if faceLong>1400 { detail = (detail+2*focus(faceShort,faceLong))/3 }
        return FrameReview(shot:shot,detail:detail,clipped:blown*100/y.count,people:faces.count,checked:eyes.count,
                           closed:eyes.filter { $0 }.count,signature:fingerprint)
    }

    static func unreadable(_ shot: Shot) -> FrameReview {
        FrameReview(shot:shot,detail:0,clipped:0,people:0,checked:0,closed:0,signature:[])
    }

    private func matches(_ previous: FrameReview) -> Bool {
        let model = shot.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let time = shot.date, let prior = previous.shot.date,
              (0...2).contains(time.timeIntervalSince(prior)), !model.isEmpty,
              model == previous.shot.model.trimmingCharacters(in: .whitespacesAndNewlines),
              signature.count == 66, previous.signature.count == 66 else { return false }
        let aspect = Double(shot.width)/Double(max(1,shot.height))
        let other = Double(previous.shot.width)/Double(max(1,previous.shot.height))
        if abs(aspect-other)>0.08 { return false }
        let diff = (0..<64).reduce(0) { $0+abs(signature[$1]-previous.signature[$1]) }
        let cast = abs(signature[64]-previous.signature[64])+abs(signature[65]-previous.signature[65])
        return diff <= 64*27 && cast <= 46
    }

    static func groups(_ items: [FrameReview], together: Bool) -> [[FrameReview]] {
        let sorted = items.sorted { ($0.shot.date ?? .distantFuture) < ($1.shot.date ?? .distantFuture) }
        var groups = [[FrameReview]]()
        for item in sorted {
            if let last = groups.last?.last, let first = groups.last?.first,
               (together || (item.matches(last) && (item.shot.date ?? .distantFuture).timeIntervalSince(first.shot.date ?? .distantPast)<=20)) {
                groups[groups.count-1].append(item)
            } else { groups.append([item]) }
        }
        return groups.map { group in
            group.sorted { lhs,rhs in lhs.readable == rhs.readable ? lhs.score>rhs.score : lhs.readable }
        }.sorted { $0.count>1 && $1.count==1 }
    }
    static func suggestions(_ groups: [[FrameReview]]) -> Set<UUID> {
        Set(groups.compactMap { group in
            guard group.lazy.filter(\.readable).prefix(2).count == 2 else { return nil }
            return group.first?.id
        })
    }
}

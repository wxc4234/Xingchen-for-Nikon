import XCTest

import UIKit
import CoreImage
@testable import FramePort

final class PrecisionTests: XCTestCase {
    private func sample(_ which: Demo) throws -> CGImage {
        let url = try XCTUnwrap(which.url)
        return try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
    }

    func testDetection() throws {
        let portrait = try sample(.Portrait)
        let faces = SceneVision.faces(portrait)
        XCTAssertFalse(faces.isEmpty)
        let size = CGSize(width: portrait.width,height: portrait.height)
        print("FACE",faces.map { ($0.box,$0.possiblyClosed(in:size) as Any) })
        XCTAssertEqual(faces.first?.possiblyClosed(in:size),false)
        var totals = [MaskKind:Int]()
        var personMask = Data()
        for kind in [MaskKind.face,.skin,.person,.background,.sky] {
            let source = kind == .sky ? try sample(.Coast) : portrait
            let option = try XCTUnwrap(SceneVision.selection(kind,image:source).first)
            let alpha = try option.layer.raster(width:240,height:320)
            if kind == .person {
                personMask = try XCTUnwrap(alpha.dataProvider?.data) as Data
                func checkRegion(_ x: Int,_ y: Int) -> Bool {
                    personMask[(y*alpha.height/100)*alpha.bytesPerRow+x*alpha.width/100] > 127
                }
                // 仅检查到脸部中心不足以发现横向错位的蒙版，还要核对左右背景与下方衣物。
                XCTAssertTrue(checkRegion(49,34))
                XCTAssertTrue(checkRegion(21,78))
                XCTAssertTrue(checkRegion(53,91))
                XCTAssertFalse(checkRegion(4,43))
                XCTAssertFalse(checkRegion(92,47))
            }
            if kind == .face || kind == .skin {
                let data = try XCTUnwrap(alpha.dataProvider?.data) as Data
                func selected(_ x: CGFloat,_ y: CGFloat) -> Bool {
                    data[Int(y*CGFloat(alpha.height))*alpha.bytesPerRow + Int(x*CGFloat(alpha.width))] > 127
                }
                XCTAssertTrue(selected(0.417,0.327),"脸颊")
                XCTAssertFalse(selected(0.67,0.31),"头发或背景")
                if kind == .skin {
                    let face = try XCTUnwrap(faces.first)
                    XCTAssertEqual(face.eyes.count,2)
                    for points in face.eyes + [face.lips] {
                        XCTAssertFalse(points.isEmpty)
                        let n = CGFloat(max(1,points.count))
                        let x = points.reduce(0) { $0 + $1.x }/n
                        let y = points.reduce(0) { $0 + $1.y }/n
                        XCTAssertFalse(selected(x,y),"皮肤应避开眼唇")
                    }
                }
            }
            if kind == .background {
                let background = try XCTUnwrap(alpha.dataProvider?.data) as Data
                var error = 0
                for y in 0..<alpha.height {
                    for x in 0..<alpha.width {
                        let i = y*alpha.bytesPerRow+x
                        error += abs(Int(personMask[i])+Int(background[i])-255)
                    }
                }
                print("Complement error",Double(error)/Double(alpha.width*alpha.height))
                XCTAssertLessThan(error,2*alpha.width*alpha.height)
            }
            let pixels = try PixelSample(alpha,edge:320)
            let count = stride(from:0,to:pixels.data.count,by:4).filter { pixels.data[$0]>120 }.count
            print("SELECTION",kind,count)
            XCTAssertGreaterThan(count,100)
            XCTAssertLessThan(count,240*320)
            totals[kind]=count
        }
        let nextPortrait = try sample(.Portrait)

        XCTAssertFalse(try SceneVision.selection(.background,image:nextPortrait).isEmpty)
        XCTAssertLessThan(totals[.skin]!,totals[.face]!)
        XCTAssertLessThan(totals[.face]!,totals[.person]!)
        let solid = UIGraphicsImageRenderer(size:CGSize(width:130,height:130)).image { ctx in
            UIColor.darkGray.setFill()
            ctx.fill(CGRect(x:0,y:0,width:130,height:130))
        }
        XCTAssertThrowsError(try SceneVision.selection(.face,image:XCTUnwrap(solid.cgImage)))
    }

    func testIndividualSelectionForTwoPeople() throws {
        let portrait = UIImage(cgImage:try sample(.Portrait))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // 左右各放一张同样的人像，检查三个工具的顺序以及另一张脸是否被误选。
        let pair = UIGraphicsImageRenderer(size:CGSize(width:960,height:720),format:format).image { _ in
            portrait.draw(in:CGRect(x:0,y:0,width:480,height:720))
            portrait.draw(in:CGRect(x:480,y:0,width:480,height:720))
        }
        for kind in [MaskKind.face,.skin,.person] {
            let options = try SceneVision.selection(kind,image:XCTUnwrap(pair.cgImage))
            print("Pair",kind,"count",options.count)
            XCTAssertEqual(options.count,2)
            for (index,option) in options.prefix(2).enumerated() {
                let mask = try option.layer.raster(width:480,height:360)
                let bytes = try XCTUnwrap(mask.dataProvider?.data) as Data
                func coverage(_ person: Int) -> Double {
                    let start = person*240+86
                    var hit = 0
                    for y in 90..<151 {
                        for x in start..<start+58 where bytes[y*mask.bytesPerRow+x]>127 { hit+=1 }
                    }
                    return Double(hit)/Double(61*58)
                }
                XCTAssertGreaterThan(coverage(index),0.12)
                XCTAssertLessThan(coverage(1-index),0.01)
            }
        }
        let people = try SceneVision.selection(.person,image:XCTUnwrap(pair.cgImage))
        let background = try SceneVision.selection(.background,image:XCTUnwrap(pair.cgImage))
        var sum = [Int](repeating:0,count:320*240)
        for option in people+background {
            let raster = try option.layer.raster(width:320,height:240)
            let bytes = try XCTUnwrap(raster.dataProvider?.data) as Data
            for y in 0..<240 {
                for x in 0..<320 { sum[y*320+x] += Int(bytes[y*raster.bytesPerRow+x]) }
            }
        }
        let error = sum.reduce(0) { $0 + abs($1-255) }
        print("Pair mean coverage error",Double(error)/Double(sum.count))
        XCTAssertLessThan(error,2*sum.count)
        SceneVision.releasePreviews()
    }

    func testLocalPersonModelAndDifferentFrames() throws {
        let portrait = try sample(.Portrait), summit = try sample(.Summit)
        let faces = SceneVision.faces(portrait)
        let first = try PersonSelection.fallback(portrait,faces:faces)
        XCTAssertTrue(first.contains(try XCTUnwrap(faces.first).box))
        XCTAssertFalse(first.contains(CGRect(x:0,y:0,width:0.05,height:0.05)))
        XCTAssertThrowsError(try PersonSelection.fallback(summit,faces:SceneVision.faces(summit)))
        XCTAssertThrowsError(try SceneVision.selection(.person,image:summit))
        let second = try PersonSelection.fallback(portrait,faces:faces)
        XCTAssertEqual(first.alpha,second.alpha)
        SceneVision.releasePreviews()
        let people = try SceneVision.selection(.person,image:portrait)
        XCTAssertEqual(people.count,1)
    }

    func testSkyExcludesSea() throws {
        let image = UIGraphicsImageRenderer(size:CGSize(width:140,height:130)).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x:0,y:0,width:140,height:130))
            UIColor.black.setFill()
            ctx.fill(CGRect(x:0,y:45,width:140,height:9))
        }
        let sample = try PixelSample(XCTUnwrap(image.cgImage),edge:130)
        let mask = sample.sky()
        XCTAssertEqual(mask[10*sample.width+6],255)
        XCTAssertEqual(mask[70*sample.width+6],0)
    }

    func testCoastAndSunsetSkyBoundaries() throws {
        func coverage(_ mask: [UInt8], _ raster: CGImage, _ x: Range<Int>,_ y: Range<Int>) -> Double {
            let w = raster.width, h = raster.height
            var hit = 0, total = 0
            for v in y.lowerBound*h/100..<y.upperBound*h/100 {
                for u in x.lowerBound*w/100..<x.upperBound*w/100 {
                    if mask[v*raster.bytesPerRow+u] > 127 { hit += 1 }
                    total += 1
                }
            }
            return Double(hit)/Double(total)
        }
        for scene in [Demo.Coast,Demo.Summit] {
            let image = try sample(scene), w = 480, h = 600
            let option = try XCTUnwrap(SceneVision.selection(.sky,image:image).first)
            let raster = try option.layer.raster(width:w,height:h)
            let data = try XCTUnwrap(raster.dataProvider?.data)
            let mask = Array(data as Data)
            let sky = coverage(mask,raster,40..<61,scene == .Coast ? 23..<37 : 0..<5)
            let other = coverage(mask,raster,45..<60,scene == .Coast ? 54..<59 : 22..<35)
            print("Sky mask",scene.rawValue,"sky",sky,"sea or mountain",other)
            XCTAssertGreaterThan(sky,0.88)
            XCTAssertLessThan(other,0.04)
        }
    }

    func testFaceLightProtectsBackground() async throws {
        let portrait = try sample(.Portrait)
        let mask = try XCTUnwrap(SceneVision.selection(.face,image:portrait).first?.layer)
        XCTAssertEqual(mask.ev,40)
        try FileManager.default.createDirectory(at:Paths.originals,withIntermediateDirectories:true)
        let shot = try await ImportWorker.shared.stage(XCTUnwrap(Demo.Portrait.url),name:"portrait.jpg",origin:.sample,date:nil)
        let out = try Paths.temporary("measured.png")
        defer {
            try? FileManager.default.removeItem(at:shot.original)
            try? FileManager.default.removeItem(at:out.deletingLastPathComponent())
        }
        let engine = RenderEngine()
        let context = CIContext()
        for size in [768,0] {
            func render(_ recipe: Recipe) async throws -> PixelSample {
                let image: UIImage
                if size==0 {
                    var copy = shot
                    copy.recipe = recipe
                    try await engine.export(copy,kind:.png,limit:0,quality:1,url:out)
                    image = try XCTUnwrap(UIImage(contentsOfFile:out.path))
                    try FileManager.default.removeItem(at:out)
                } else { image = try await engine.render(shot,recipe,limit:size) }
                return try PixelSample(XCTUnwrap(image.cgImage),edge:2048)
            }
            let before = try await render(Recipe())
            let after = try await render(Recipe(local:LocalEdits(layers:[mask])))
            XCTAssertEqual(before.width,after.width)
            XCTAssertEqual(before.height,after.height)
            let bounds = CGRect(x:0,y:0,width:before.width,height:before.height)
            let alpha = try mask.mask(in:bounds)
            let selection = try PixelSample(XCTUnwrap(context.createCGImage(alpha,from:bounds)),edge:2048)
            var face = 0, gain = 0, outside = 0, worst = 0, highlights = 0, changed = 0
            var worstAt = 0
            for i in stride(from:0,to:before.width*before.height,by:3) {
                let weight = selection.rgb(i).x
                let a = before.rgb(i), b = after.rgb(i)
                if weight>190 {
                    face+=1
                    gain += b.y-a.y
                    if b.x>=254 && a.x<254 { highlights+=1 }
                } else if weight==0 {
                    outside+=1
                    let diff = max(abs(a.x-b.x),abs(a.y-b.y),abs(a.z-b.z))
                    if diff>2 { changed+=1 }
                    if diff>worst { worst=diff;worstAt=i }
                }
            }
            print("Face +0.40 EV",before.width,before.height,face,"mean green lift",Double(gain)/Double(max(1,face)),
                  "new red highlights",highlights,"background samples",outside,"max delta",worst,"changed",changed,
                  "worst xy",worstAt%before.width,worstAt/before.width,"before",before.rgb(worstAt),"after",after.rgb(worstAt))
            XCTAssertGreaterThan(face,100)
            XCTAssertGreaterThan(gain,face*2)
            XCTAssertLessThan(Double(highlights)/Double(face),0.001,"默认补光不应让肤色大面积接近饱和")
            XCTAssertGreaterThan(outside,face)
            XCTAssertLessThanOrEqual(worst,2)
        }
    }

    func testResampleSpotInPlace() throws {
        var workspace = LocalWorkspace(edit:LocalEdits())
        workspace.focus(-1)
        let size = CGSize(width:300,height:600)
        let target = CGPoint(x:0.25,y:0.35)
        workspace.move(from:target,to:target,size:size,finished:true)
        let first = try XCTUnwrap(workspace.edit.fixes.first)
        let sample = CGPoint(x:0.72,y:0.44)
        workspace.size = 19
        workspace.move(from:first.sample,to:sample,size:size,finished:false)
        XCTAssertEqual(workspace.edit.fixes,[first])
        XCTAssertEqual(workspace.spot?.sample,sample)
        workspace.move(from:first.sample,to:sample,size:size,finished:true)
        let second = SpotFix(target:target,sample:sample,size:first.size)
        XCTAssertEqual(workspace.edit.fixes,[second])
        workspace.move(from:sample,to:sample,size:size,finished:true)
        XCTAssertEqual(workspace.edit.fixes,[second])
        workspace.move(from:.zero,to:.zero,size:size,finished:true)
        XCTAssertEqual(workspace.edit.fixes.count,2)
        XCTAssertEqual(workspace.edit.fixes.last?.size,19)
    }

    func testPaintAndTransform() throws {
        var edit = LocalEdits()
        var mask = LocalMask(kind:.brush)
        mask.ev = 100
        mask.feather = 0
        XCTAssertFalse(mask.active)
        mask.invertSelection()
        XCTAssertTrue(mask.active)
        XCTAssertEqual(try PixelSample(mask.raster(width:24,height:24),edge:24).rgb(12*24+12).x,255)
        mask.invertSelection()
        mask.strokes = [MaskStroke(erase:false,width:220,points:[CGPoint(x:0.2,y:0.25),CGPoint(x:0.5,y:0.25)]),
                        MaskStroke(erase:true,width:80,points:[CGPoint(x:0.45,y:0.25)])]
        edit.layers = [mask]
        let ci = CIContext()
        for n in [160,640] {
            let box = CGRect(x:0,y:0,width:n,height:n)
            let original = CIImage(color:CIColor(red:0.3,green:0.3,blue:0.3)).cropped(to:box)
            let result = try edit.apply(to:original)
            let cg = try XCTUnwrap(ci.createCGImage(result,from:box))
            let pix = try PixelSample(cg,edge:n)
            let pre = try PixelSample(XCTUnwrap(ci.createCGImage(original,from:box)),edge:n)
            XCTAssertGreaterThan(pix.rgb(n*n/4+n/4).x,pre.rgb(0).x)
            let area = try PixelSample(mask.raster(width:n,height:n),edge:n)
            var inverse = mask
            inverse.invertSelection()
            let opposite = try PixelSample(inverse.raster(width:n,height:n),edge:n)
            XCTAssertEqual(opposite.rgb(n*n/4+n/4).x,0)
            XCTAssertEqual(opposite.rgb(n*n/4+45*n/100).x,255)
            XCTAssertEqual(opposite.rgb(n*n*3/4+n/4).x,255)
            inverse.invertSelection()
            XCTAssertEqual(mask,inverse)
            for i in [n*n/4+45*n/100,n*n*3/4+n/4] {
                XCTAssertEqual(area.rgb(i),.zero)
                // Core Image 的浮点色彩转换到 8 位时，允许末位舍入差。
                for channel in 0..<3 { XCTAssertLessThanOrEqual(abs(pix.rgb(i)[channel]-pre.rgb(i)[channel]),1) }
            }
            let perspective = Keystone(vertical:50,horizontal:-20).correct(result)
            XCTAssertEqual(perspective.extent,box)
        }
        let initial = Recipe(local:edit)
        var other = Recipe()
        other.grade.exposure = 1.4
        other.crop.keystone = Keystone(vertical:30)
        XCTAssertEqual(initial.applying(other,full:true).local,edit)
        XCTAssertNil(initial.applying(other,full:true).crop.keystone)
        XCTAssertEqual(try JSONDecoder().decode(Recipe.self,from:JSONEncoder().encode(initial)),initial)
    }

    func testProColor() throws {
        var value=ProColor()
        let identity=value.table()
        XCTAssertEqual(ProColor.nearest(358),0)
        for i in [0,1,2,24,28,31,34,37,39,41,43,44,45] {
            var c=ProColor()
            c[i]=16
            XCTAssertNotEqual(c.table(),identity,"color channel \(i)")
            XCTAssertTrue(c.table().allSatisfy { $0.isFinite && (0...1).contains($0) })
        }
        value[24]=100
        value[25] = -100
        XCTAssertLessThan(25+value[24],50+value[25])
        let grade=Grade(pro:value)
        XCTAssertEqual(try JSONDecoder().decode(Grade.self,from:JSONEncoder().encode(grade)),grade)
    }

    func testCombinedNefAtOriginalSizeWhenProvided() async throws {
        let url = URL.documentsDirectory.appending(path: "FramePortFixtures/DSC_0060_DX_Lossless.NEF")
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("未提供 NEF 样本。") }
        try FileManager.default.createDirectory(at: Paths.originals, withIntermediateDirectories: true)
        let shot = try await ImportWorker.shared.stage(url, name: url.lastPathComponent, origin: .camera, date: nil)
        let out = try Paths.temporary("combined.png")
        defer {
            try? FileManager.default.removeItem(at: shot.original)
            try? FileManager.default.removeItem(at: out.deletingLastPathComponent())
        }
        let engine = RenderEngine()
        var base = Recipe()
        base.raw.ev = 0.26
        let stats = try await engine.analyze(shot, recipe: base)
        base.grade.smart = stats.recommendation("暖调", scene: stats.scene)
        var pro = ProColor()
        pro[4] = 20
        pro[25] = 5
        base.grade.pro = pro
        base.crop.turns = 1
        base.crop.mirror = true
        var layer = LocalMask(kind: .radial)
        layer.center = CGPoint(x: 0.32, y: 0.64)
        layer.radius = 165
        layer.ev = 80
        var localized = base
        localized.local = LocalEdits(layers: [layer])
        let reopened = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(localized))
        for limit in [406, 0] {
            func rendered(_ recipe: Recipe) async throws -> PixelSample {
                let image: UIImage
                if limit == 0 {
                    var copy = shot
                    copy.recipe = recipe
                    try await engine.export(copy, kind: .png, limit: 0, quality: 1, url: out)
                    image = try XCTUnwrap(UIImage(contentsOfFile: out.path))
                    try FileManager.default.removeItem(at: out)
                    XCTAssertEqual(image.cgImage?.width, shot.height)
                    XCTAssertEqual(image.cgImage?.height, shot.width)
                } else { image = try await engine.render(shot, recipe, limit: limit) }
                return try PixelSample(XCTUnwrap(image.cgImage), edge: 432)
            }
            let before = try await rendered(base)
            let after = try await rendered(reopened)
            XCTAssertEqual(before.width, after.width)
            XCTAssertEqual(before.height, after.height)
            guard before.data.count == after.data.count else { return XCTFail("应用蒙版后画幅发生变化") }
            // 顺时针旋转再镜像后，非居中选区从 (x,y) 移至 (y,x)。在预览及原尺寸成片上分别验证。
            let w = Double(before.width), h = Double(before.height)
            var gain = 0, inside = 0, outside = 0
            for i in 0..<(before.width * before.height) {
                let r = hypot(Double(i % before.width) - 0.64*w, Double(i / before.width) - 0.32*h) / w
                let delta = after.rgb(i).y - before.rgb(i).y
                if r < 0.10 { gain += delta; inside += 1 }
                if r > 0.23 { outside = max(outside, abs(delta)) }
            }
            print("Rotated NEF", limit, "mean green lift", Double(gain) / Double(inside), "outside max green delta", outside)
            XCTAssertGreaterThan(gain, inside * 2)
            XCTAssertLessThanOrEqual(outside, 1)
        }
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: shot.original.path, andPath: url.path))
    }

    func testPhotoAndExport() async throws {
        try FileManager.default.createDirectory(at: Paths.originals,withIntermediateDirectories:true)
        let url=try XCTUnwrap(Demo.Portrait.url)
        var shot=try await ImportWorker.shared.stage(url,name:"portrait.jpg",origin:.sample,date:nil)
        let out=try Paths.temporary("render.png")
        defer {
            try? FileManager.default.removeItem(at:shot.original)
            try? FileManager.default.removeItem(at:out.deletingLastPathComponent())
        }
        let engine=RenderEngine()
        shot.recipe.grade.film = .cream
        shot.recipe.grade.exposure=0.26
        shot.recipe.crop.turns=1
        shot.recipe.crop.ratio = .square
        shot.recipe.crop.mirror=true
        let base=shot.recipe
        let before=try await engine.render(shot,base,limit:720)
        let mask=try XCTUnwrap(SceneVision.selection(.face,image:sample(.Portrait)).first?.layer)
        shot.recipe.local=LocalEdits(layers:[mask],fixes:[SpotFix(target:CGPoint(x:0.1,y:0.5),sample:CGPoint(x:0.2,y:0.5),size:35)])
        var color=ProColor()
        color[4]=40
        color[46]=30
        shot.recipe.grade.pro=color
        shot.recipe.crop.keystone=Keystone(vertical:20,horizontal:-5)
        let after=try await engine.render(shot,shot.recipe,limit:720)
        XCTAssertEqual(before.size,after.size)
        XCTAssertNotEqual(before.pngData(),after.pngData())
        try await engine.export(shot,kind:.png,limit:900,quality:1,url:out)
        let saved=try XCTUnwrap(UIImage(contentsOfFile:out.path))
        XCTAssertEqual(saved.size.width,900,accuracy:2)
        let restored=try await engine.render(shot,base,limit:720)
        XCTAssertEqual(before.pngData(),restored.pngData())
        XCTAssertTrue(FileManager.default.contentsEqual(atPath:url.path,andPath:shot.original.path))
    }
}

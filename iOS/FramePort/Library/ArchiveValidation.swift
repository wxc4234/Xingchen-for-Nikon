import Foundation
import ImageIO

// 从文件恢复会绕过编辑器的滑杆与画布约束，所以在任何目标路径或渲染器使用数据之前校验索引。
enum ArchiveValidation {
    static func label(_ name: String) -> Bool {
        !name.isEmpty && name.count<=256 && name != "." && name != ".." &&
            name == (name as NSString).lastPathComponent && !name.contains("\0")
    }

    static func grade(_ g: Grade) -> Bool {
        guard (0...1).contains(g.strength), (0...1).contains(g.autoMix),
              g.pro?.valid != false, g.smart?.valid != false else { return false }
        let parameters = [g.exposure,g.brilliance,g.contrast,g.highlights,g.shadows,g.saturation,
                          g.vibrance,g.warmth,g.tint,g.sharpness,g.vignette,g.grain,g.noise]
        return parameters.allSatisfy { (-10...10).contains($0) }
    }

    private static func point(_ p: CGPoint) -> Bool {
        (-0.001...1.001).contains(p.x) && (-0.001...1.001).contains(p.y)
    }
    private static func local(_ edit: LocalEdits) -> Bool {
        guard edit.layers.count<=12, edit.fixes.count<=100 else { return false }
        for fix in edit.fixes {
            guard (1...100).contains(fix.size), point(fix.sample), point(fix.target) else { return false }
        }
        for layer in edit.layers {
            guard point(layer.center),point(layer.end),(1...1000).contains(layer.radius),
                  (0...100).contains(layer.feather),(-300...300).contains(layer.ev),
                  [layer.warmth,layer.saturation,layer.texture].allSatisfy({(-100...100).contains($0)}),
                  layer.strokes.count<=512 else { return false }
            for stroke in layer.strokes {
                guard (1...1000).contains(stroke.width),(1...2048).contains(stroke.points.count),
                      stroke.points.allSatisfy(point) else { return false }
            }
            if layer.kind.detected {
                guard let data = layer.map, data.count<=4*1024*1024,
                      let source = CGImageSourceCreateWithData(data as CFData,nil),
                      CGImageSourceGetType(source) as String? == "public.png",
                      let info = CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
                      let w = info[kCGImagePropertyPixelWidth] as? Int,let h = info[kCGImagePropertyPixelHeight] as? Int,
                      (1...2048).contains(w),(1...2048).contains(h),
                      CGImageSourceCreateImageAtIndex(source,0,nil) != nil else { return false }
            } else if layer.map != nil { return false }
        }
        return true
    }

    private static func recipe(_ r: Recipe) -> Bool {
        let c = r.crop
        guard grade(r.grade), r.text.count<=4096, (0...3).contains(c.turns),
              (-90...90).contains(c.straight), (0.01...100).contains(c.zoom),
              (-2...2).contains(c.x),(-2...2).contains(c.y),
              (-100...100).contains(c.keystone?.vertical ?? 0),
              (-100...100).contains(c.keystone?.horizontal ?? 0),
              (-10...10).contains(r.raw.ev),(-20000...20000).contains(r.raw.temperature),
              (-10...10).contains(r.raw.boost),(-10...10).contains(r.raw.noise),
              (0...1).contains(r.cameraMark?.blur ?? 0),r.local.map(local) != false else { return false }
        if let window = c.window {
            guard (-1...1).contains(window.x),(-1...1).contains(window.y),
                  (0.000001...2).contains(window.width),(0.000001...2).contains(window.height) else { return false }
        }
        return true
    }

    private static func date(_ date: Date) -> Bool {
        (-62_135_596_800...253_402_300_799).contains(date.timeIntervalSince1970)
    }
    static func album(_ album: Album) -> Bool {
        let movies = album.movies ?? [], smart = album.smartLooks ?? []
        guard album.shots.count+movies.count<=200_000, album.looks.count+smart.count<=20_000,
              Set(album.looks.map(\.id)).count == album.looks.count,
              Set(smart.map(\.name)).count == smart.count,
              smart.allSatisfy(\.valid),
              album.looks.allSatisfy({ !$0.name.isEmpty && $0.name.count<=64 && grade($0.grade) }) else { return false }
        for photo in album.shots {
            guard label(photo.name),photo.ext.range(of:"^[a-z0-9]{1,12}$",options:.regularExpression) != nil,
                  (1...65536).contains(photo.width),(1...65536).contains(photo.height),
                  photo.width*photo.height<=150_000_000,(0...5).contains(photo.stars),
                  date(photo.added),photo.date.map(date) != false,recipe(photo.recipe) else { return false }
        }
        return movies.allSatisfy {
            label($0.name) && ["mp4","mov","m4v"].contains($0.ext) &&
            ($0.name as NSString).pathExtension.lowercased() == $0.ext &&
            $0.seconds>0 && $0.seconds<1e9 && date($0.added)
        }
    }
}

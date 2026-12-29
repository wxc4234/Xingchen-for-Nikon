import UIKit

enum Mat {
    static func signature(photo: Shot, recipe: Recipe, rect: CGRect, postcard: Bool = false) {
        let stamp = [recipe.text.trimmingCharacters(in: .whitespacesAndNewlines),
                     recipe.showDate ? photo.dateLabel : ""].filter { !$0.isEmpty }.joined(separator: "  ·  ")
        let caption = postcard && stamp.isEmpty ? photo.dateLabel : stamp
        guard !caption.isEmpty else { return }
        let unit = min(rect.width, rect.height) / 100
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = recipe.signature == .right ? .right : recipe.signature == .left ? .left : .center
        paragraph.lineBreakMode = .byTruncatingTail
        var attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: unit * (postcard ? 4 : 3.1), weight: .medium),
            .foregroundColor: postcard ? UIColor.black : UIColor.white, .paragraphStyle: paragraph
        ]
        if !postcard {
            let shadow = NSShadow()
            shadow.shadowBlurRadius = unit * 0.6
            shadow.shadowColor = UIColor.black
            attributes[.shadow] = shadow
        }
        let box = CGRect(x: rect.minX + unit * 3, y: rect.maxY + unit * (postcard ? 6 : -7),
                         width: rect.width - unit * 6, height: unit * 6)
        (caption as NSString).draw(in: box, withAttributes: attributes)
    }

    static func draw(_ image: UIImage, photo: Shot, recipe: Recipe) -> UIImage {
        let w = image.size.width, h = image.size.height
        let unit = min(w, h) / 100
        let border = recipe.border
        let light = border == .paper || border == .details || border == .postcard
        let inset: CGFloat = [.off, .cinema].contains(border) ? 0 : (border == .postcard ? 6 : 3) * unit
        let top = border == .cinema ? unit * 9 : inset
        let bottom = border == .details ? unit * 13 : border == .postcard ? unit * 20 : top
        let size = CGSize(width: w + inset * 2, height: h + top + bottom)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { surface in
            (light ? UIColor.white : .black).setFill()
            surface.fill(CGRect(origin: .zero, size: size))
            image.draw(at: CGPoint(x: inset, y: top))
            func write(_ str: String, at rect: CGRect, font: UIFont, color: UIColor, align: NSTextAlignment) {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = align
                paragraph.lineBreakMode = .byTruncatingTail
                let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
                (str as NSString).draw(in: rect, withAttributes: attributes)
            }
            if border == .details {
                let headline = photo.model.isEmpty ? (photo.name as NSString).deletingPathExtension : photo.model
                write(headline, at: CGRect(x: inset, y: top + h + unit * 2.2, width: w, height: unit * 4.8),
                      font: .systemFont(ofSize: unit * 3.7, weight: .bold), color: .black, align: .left)
                write(photo.settings.isEmpty ? "\(photo.width) × \(photo.height)  ·  \(photo.ext.uppercased())" : photo.settings,
                      at: CGRect(x: inset, y: top + h + unit * 7.3, width: w, height: unit * 4),
                      font: .monospacedSystemFont(ofSize: unit * 2.65, weight: .medium), color: .darkGray, align: .left)
            }
            signature(photo: photo, recipe: recipe, rect: CGRect(x: inset, y: top, width: w, height: h),
                      postcard: border == .postcard)
        }
    }
}

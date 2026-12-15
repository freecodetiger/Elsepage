import LibraryCore
import SwiftUI
import UIKit

/// Procedural, tileable paper/bookcloth micro-grain cached once as a
/// premultiplied-alpha image so it composites via fast hardware srcOver
/// blending (no `.blendMode(.overlay)` offscreen passes during 120Hz scroll).
enum BookPaperGrain {
    static let tile: UIImage = makeTile(size: 64)

    private static func makeTile(size: Int) -> UIImage {
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        var state: UInt64 = 0x5EED_CAFE_1234_9876
        func nextByte() -> UInt8 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return UInt8(truncatingIfNeeded: state >> 56)
        }

        var rowBias = [Int](repeating: 0, count: size)
        var colBias = [Int](repeating: 0, count: size)
        for i in 0..<size {
            rowBias[i] = Int(nextByte()) / 28 - 4
            colBias[i] = Int(nextByte()) / 32 - 4
        }

        for y in 0..<size {
            for x in 0..<size {
                let raw = Int(nextByte()) - 128
                let delta = (raw * 2) / 5 + rowBias[y] + colBias[x]
                // Map signed deviation directly to premultiplied translucent white/black.
                let alpha = UInt8(min(56, abs(delta)))
                let rgb: UInt8 = delta >= 0 ? alpha : 0
                let offset = (y * size + x) * 4
                bytes[offset] = rgb
                bytes[offset + 1] = rgb
                bytes[offset + 2] = rgb
                bytes[offset + 3] = alpha
            }
        }

        return makeImage(bytes: bytes, width: size, height: size, scale: 2)
    }

    fileprivate static func makeImage(bytes: [UInt8], width: Int, height: Int, scale: CGFloat) -> UIImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: true,
                  intent: .defaultIntent
              )
        else {
            return UIImage()
        }
        return UIImage(cgImage: cgImage, scale: scale, orientation: .up)
    }
}

/// Pre-baked ultra-soft optical shadow sprites cached once in memory.
/// Replaces all per-frame Canvas vector trapezoids, hard strokes, and blur passes
/// with pure GPU textured quads that stay buttery smooth at 120Hz.
enum BookShadowSprites {
    /// Wide, diffused studio floor pool (warm umber in Light, pure neutral in Dark).
    static let lightAmbientPool: UIImage = makeEllipse(w: 128, h: 64, r: 28, g: 23, b: 16, peakAlpha: 0.18, power: 2.8)
    static let darkAmbientPool: UIImage = makeEllipse(w: 128, h: 64, r: 0, g: 0, b: 0, peakAlpha: 0.38, power: 2.6)

    /// Tighter velvety contact pillow hugging the book foot with 360° feathered edges.
    static let lightContactPillow: UIImage = makeEllipse(w: 128, h: 32, r: 26, g: 21, b: 15, peakAlpha: 0.25, power: 2.2)
    static let darkContactPillow: UIImage = makeEllipse(w: 128, h: 32, r: 0, g: 0, b: 0, peakAlpha: 0.50, power: 2.2)

    /// Pre-baked soft rectangular drop-shadow behind the pulled-out focused book cover,
    /// eliminating expensive CoreAnimation dynamic `.shadow(radius: 22)` during 3D flips.
    static let lightCoverFloatShadow: UIImage = makeRoundedRectShadow(w: 128, h: 176, inset: 22, peakAlpha: 0.24)
    static let darkCoverFloatShadow: UIImage = makeRoundedRectShadow(w: 128, h: 176, inset: 22, peakAlpha: 0.52)

    static func ambientPool(dark: Bool) -> UIImage { dark ? darkAmbientPool : lightAmbientPool }
    static func contactPillow(dark: Bool) -> UIImage { dark ? darkContactPillow : lightContactPillow }
    static func coverFloatShadow(dark: Bool) -> UIImage { dark ? darkCoverFloatShadow : lightCoverFloatShadow }

    private static func makeRoundedRectShadow(w: Int, h: Int, inset: Double, peakAlpha: Double) -> UIImage {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let halfW = Double(w) * 0.5 - inset
        let halfH = Double(h) * 0.5 - inset
        let cx = Double(w) * 0.5
        let cy = Double(h) * 0.5
        for y in 0..<h {
            let dy = max(0.0, abs(Double(y) + 0.5 - cy) - halfH)
            for x in 0..<w {
                let dx = max(0.0, abs(Double(x) + 0.5 - cx) - halfW)
                let dist = hypot(dx, dy)
                let t = min(1.0, dist / max(1.0, inset))
                let falloff = t >= 1.0 ? 0.0 : pow(cos(t * .pi * 0.5), 2.1)
                let a = falloff * peakAlpha
                let offset = (y * w + x) * 4
                bytes[offset] = 0
                bytes[offset + 1] = 0
                bytes[offset + 2] = 0
                bytes[offset + 3] = UInt8(min(255, 255.0 * a))
            }
        }
        return BookPaperGrain.makeImage(bytes: bytes, width: w, height: h, scale: 2)
    }

    /// Smooth cosine-feathered elliptical shadow with zero sharp edges anywhere.
    private static func makeEllipse(
        w: Int,
        h: Int,
        r: Double,
        g: Double,
        b: Double,
        peakAlpha: Double,
        power: Double
    ) -> UIImage {
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let ny = (Double(y) + 0.5) / Double(h) * 2.0 - 1.0
            for x in 0..<w {
                let nx = (Double(x) + 0.5) / Double(w) * 2.0 - 1.0
                let d = hypot(nx, ny)
                let falloff: Double = d >= 1.0 ? 0.0 : pow(cos(d * .pi / 2.0), power)
                let a = falloff * peakAlpha
                let offset = (y * w + x) * 4
                bytes[offset] = UInt8(min(255, r * a))
                bytes[offset + 1] = UInt8(min(255, g * a))
                bytes[offset + 2] = UInt8(min(255, b * a))
                bytes[offset + 3] = UInt8(min(255, 255.0 * a))
            }
        }
        return BookPaperGrain.makeImage(bytes: bytes, width: w, height: h, scale: 2)
    }
}

/// Bakes each shelf book's static front cover (artwork OR palette + modernist
/// print motif + title/author + matte cloth grain + French hinge groove + hairline
/// rim) ONCE into a cached `UIImage` GPU texture.
///
/// This eliminates mid-turn `isFarEdge` structural view swaps (zero text/artwork
/// pop at 84°) and collapses 12+ nested SwiftUI layers into a single GPU quad
/// undergoing `ProjectionTransform` during 120Hz scrolling.
@MainActor
enum ShelfCoverTextureCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 80
        return c
    }()

    static func texture(
        for book: Book,
        image: UIImage?,
        seed: Int,
        width: CGFloat,
        cornerRadius: CGFloat,
        isAccessibilitySize: Bool
    ) -> UIImage {
        let wBucket = Int(width.rounded())
        let imgTag = image.map { String(ObjectIdentifier($0).hashValue) } ?? "gen"
        let key = "\(book.id.rawValue.uuidString)-\(imgTag)-\(wBucket)-\(isAccessibilitySize ? 1 : 0)-\(book.title.hashValue)-\(book.author?.hashValue ?? 0)" as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }

        let size = CGSize(width: max(1, width), height: max(1, width / ElsepageBookCoverMetrics.aspectRatio))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false

        let baked = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let cg = renderer.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let clipPath = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
            clipPath.addClip()

            // 1. Base cover artwork or deterministic print-edition gradient + motif
            if let image {
                let aspectFill = aspectFillRect(for: image.size, in: rect)
                image.draw(in: aspectFill)
            } else {
                let (topColor, bottomColor) = ElsepageBookCoverMetrics.uiColors(seed: seed)
                if let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [topColor.cgColor, bottomColor.cgColor] as CFArray,
                    locations: [0, 1]
                ) {
                    cg.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: 0, y: 0),
                        end: CGPoint(x: size.width, y: size.height),
                        options: []
                    )
                }
                let motif = EditorialCoverMotifCache.image(variant: abs(seed) % 4)
                motif.draw(in: rect)
            }

            // 2. Matte bookcloth / archival paper grain
            cg.saveGState()
            cg.setAlpha(image == nil ? 0.52 : 0.28)
            BookPaperGrain.tile.drawAsPattern(in: rect)
            cg.restoreGState()

            // 3. Hardcover French hinge groove along the leading spine seam
            let grooveWidth = min(12, size.width * 0.068)
            let grooveColors: [CGColor] = [
                UIColor.black.withAlphaComponent(0.24).cgColor,
                UIColor.black.withAlphaComponent(0.08).cgColor,
                UIColor.white.withAlphaComponent(0.07).cgColor,
                UIColor.black.withAlphaComponent(0.20).cgColor,
                UIColor.white.withAlphaComponent(0.06).cgColor,
                UIColor.clear.cgColor,
            ]
            let grooveLocations: [CGFloat] = [0.00, 0.22, 0.36, 0.56, 0.74, 1.00]
            if let grooveGradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: grooveColors as CFArray,
                locations: grooveLocations
            ) {
                cg.saveGState()
                cg.clip(to: CGRect(x: 0, y: 0, width: grooveWidth, height: size.height))
                cg.drawLinearGradient(
                    grooveGradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: grooveWidth, y: 0),
                    options: []
                )
                cg.restoreGState()
            }

            // 4. Generated cover typography (always baked into texture — never pops mid-turn!)
            if image == nil, width >= 64, !isAccessibilitySize {
                drawCoverLabel(
                    title: book.title,
                    author: book.author,
                    in: rect
                )
            }

            // 5. Subtle board rim stroke
            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.16).cgColor)
            cg.setLineWidth(0.6)
            cg.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: 0.3, dy: 0.3), cornerRadius: cornerRadius).cgPath)
            cg.strokePath()
        }

        cache.setObject(baked, forKey: key)
        return baked
    }

    private static func aspectFillRect(for imageSize: CGSize, in bounds: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let scale = max(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(
            x: bounds.midX - drawSize.width / 2,
            y: bounds.midY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
    }

    private static func drawCoverLabel(title: String, author: String?, in rect: CGRect) {
        let hPad = max(10, rect.width * 0.085)
        let vPad = max(12, rect.width * 0.095)
        let maxTextWidth = max(1, rect.width - hPad * 2)

        let titleSize = min(16.5, max(11.5, rect.width * 0.105))
        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineBreakMode = .byTruncatingTail
        titleStyle.lineSpacing = 2.5
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: titleSize, weight: .regular),
            .foregroundColor: UIColor(white: 0.97, alpha: 0.92),
            .kern: 0.7,
            .paragraphStyle: titleStyle,
        ]

        let hasAuthor = (author?.isEmpty == false) && rect.width >= 140
        let authorHeight: CGFloat
        let authorAttrs: [NSAttributedString.Key: Any]
        if hasAuthor {
            let authorStyle = NSMutableParagraphStyle()
            authorStyle.lineBreakMode = .byTruncatingTail
            authorAttrs = [
                .font: UIFont.systemFont(ofSize: 10.5, weight: .regular),
                .foregroundColor: UIColor(white: 0.97, alpha: 0.62),
                .kern: 0.4,
                .paragraphStyle: authorStyle,
            ]
            authorHeight = ceil(("Ag" as NSString).size(withAttributes: authorAttrs).height)
        } else {
            authorAttrs = [:]
            authorHeight = 0
        }

        let singleLineTitleH = ceil(("汉" as NSString).size(withAttributes: titleAttrs).height)
        let maxTitleH = singleLineTitleH * 2 + titleStyle.lineSpacing + 2
        let titleBounds = (title as NSString).boundingRect(
            with: CGSize(width: maxTextWidth, height: maxTitleH),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: titleAttrs,
            context: nil
        )
        let titleH = min(maxTitleH, ceil(titleBounds.height))
        let gap: CGFloat = hasAuthor ? 4 : 0
        let totalH = titleH + gap + authorHeight
        let originY = rect.maxY - vPad - totalH

        (title as NSString).draw(
            with: CGRect(x: hPad, y: originY, width: maxTextWidth, height: titleH),
            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
            attributes: titleAttrs,
            context: nil
        )

        if hasAuthor, let author {
            (author as NSString).draw(
                with: CGRect(x: hPad, y: originY + titleH + gap, width: maxTextWidth, height: authorHeight),
                options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                attributes: authorAttrs,
                context: nil
            )
        }
    }
}

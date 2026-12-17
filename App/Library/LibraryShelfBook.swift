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

/// The physical board supplies the rim, hinge and fibre normals. Keep the
/// print itself flat so the lighting remains correct as the book turns.
enum PickupPrint {
    nonisolated static func image(
        artwork: UIImage?, title: String, author: String?, seed: Int, aspect: CGFloat
    ) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        if let artwork, artwork.imageOrientation == .up, let original = artwork.cgImage {
            return original
        }

        let width: CGFloat = 216
        let size = artwork?.size ?? CGSize(width: width, height: width / aspect)
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = artwork?.scale ?? (2048 / max(size.width, size.height))
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let rect = CGRect(origin: .zero, size: size)
            if let artwork {
                artwork.draw(in: rect)
                return
            }

            let cg = renderer.cgContext
            let (top, bottom) = ElsepageBookCoverMetrics.uiColors(seed: seed)
            cg.setFillColor(top.cgColor)
            cg.fill(rect)
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [top.cgColor, bottom.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                cg.drawLinearGradient(
                    gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: []
                )
            }
            EditorialCoverMotifCache.image(variant: seed % 4).draw(in: rect)
            drawCoverLabel(title: title, author: author, in: rect)
        }.cgImage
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

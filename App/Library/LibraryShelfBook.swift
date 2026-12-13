import LibraryCore
import SwiftUI
import UIKit

/// Procedural, tileable paper/bookcloth micro-grain cached once in memory.
/// Keeps scrolling at a steady 120Hz with zero per-frame CPU or filter work.
enum BookPaperGrain {
    static let tile: UIImage = makeTile(size: 64)

    private static func makeTile(size: Int) -> UIImage {
        var bytes = [UInt8](repeating: 128, count: size * size * 4)
        var state: UInt64 = 0x5EED_CAFE_1234_9876
        func nextByte() -> UInt8 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return UInt8(truncatingIfNeeded: state >> 56)
        }

        // Subtle woven linen/matte-paper fiber bias: combine fine isotropic grain
        // with gentle horizontal and vertical thread modulation.
        var rowBias = [Int](repeating: 0, count: size)
        var colBias = [Int](repeating: 0, count: size)
        for i in 0..<size {
            rowBias[i] = Int(nextByte()) / 20 - 6
            colBias[i] = Int(nextByte()) / 24 - 5
        }

        for y in 0..<size {
            for x in 0..<size {
                let raw = Int(nextByte())
                // Center around mid-gray (128) with controlled amplitude for .overlay blend.
                let centered = 128 + ((raw - 128) * 3) / 5 + rowBias[y] + colBias[x]
                let clamped = UInt8(max(48, min(208, centered)))
                let offset = (y * size + x) * 4
                bytes[offset] = clamped
                bytes[offset + 1] = clamped
                bytes[offset + 2] = clamped
                bytes[offset + 3] = 255
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cgImage = CGImage(
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: size * 4,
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
        return UIImage(cgImage: cgImage, scale: 2, orientation: .up)
    }
}

/// The front pivots at its seam with the spine, so they stay joined as the book turns.
struct LibraryShelfBook: View {
    static let shadowClearance: CGFloat = 38

    @Environment(\.colorScheme) private var colorScheme

    let book: Book
    let image: UIImage?
    let bindingColor: UIColor?
    let namespace: Namespace.ID
    let zoomActive: Bool
    let facesLeft: Bool
    let coverWidth: CGFloat
    let turn: Double

    private var seed: Int { Int(book.id.rawValue.uuid.0) }
    private var height: CGFloat { coverWidth / ElsepageBookCoverMetrics.aspectRatio }
    private var cornerRadius: CGFloat { min(3.5, coverWidth * 0.024) }

    /// Warm dark umber-charcoal in light mode avoids dead gray cast on warm paper;
    /// pure neutral dark in dark mode matches Apple's native dark chrome.
    private var shadowTint: Color {
        colorScheme == .dark
            ? Color.black
            : Color(red: 0.11, green: 0.09, blue: 0.06)
    }

    var body: some View {
        let projection = ShelfBookProjection(coverWidth: coverWidth, height: height, turn: turn, facesLeft: facesLeft)

        ZStack {
            if projection.spineWidth >= 1 {
                spine(width: projection.spineWidth, depth: projection.depth)
                    .opacity(min(1, projection.spineWidth / 5.5))
                    .offset(x: projection.spineOffset)
            }

            cover(depth: projection.depth)
                .projectionEffect(projection.coverTransform)
                .offset(x: projection.coverOffset)
        }
        .frame(width: projection.layoutWidth, height: height)
        .overlay(alignment: facesLeft ? .trailing : .leading) {
            // Soft, vertically feathered inter-book ambient occlusion between standing spines.
            if projection.depth > 0.3 {
                let aoStrength = Double(min(1, (projection.depth - 0.3) / 0.65))
                LinearGradient(
                    colors: [
                        shadowTint.opacity((colorScheme == .dark ? 0.24 : 0.11) * aoStrength),
                        .clear
                    ],
                    startPoint: facesLeft ? .trailing : .leading,
                    endPoint: facesLeft ? .leading : .trailing
                )
                .frame(width: 6, height: height)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black, location: 0.14),
                            .init(color: .black, location: 0.88),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .offset(x: facesLeft ? 5 : -5)
                .allowsHitTesting(false)
            }
        }
        .background(alignment: .bottom) {
            groundShadow(projection: projection, length: min(30, height * 0.115))
        }
        .accessibilityHidden(true)
    }

    private func cover(depth: CGFloat) -> some View {
        let board = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let edgeWidth = min(4.2, coverWidth * 0.028)
        let grooveWidth = min(11.5, coverWidth * 0.072)
        // Upper-left 35° studio key light: covers turning right enter soft shadow,
        // while forward-facing covers catch subtle top-left velvet sheen.
        let coverShade = 0.06 + (facesLeft ? 0.10 : 0.32) * Double(depth)
        let topLeftSheen = 0.10 * (1 - Double(depth) * 0.65)

        return ElsepageBookCover(
            image: image,
            title: book.title,
            author: book.author,
            seed: seed,
            showsShadow: false,
            width: coverWidth,
            cornerRadius: cornerRadius
        )
        // Matte bookcloth / archival paper micro-grain.
        .overlay {
            Image(uiImage: BookPaperGrain.tile)
                .resizable(resizingMode: .tile)
                .blendMode(.overlay)
                .opacity(image == nil ? 0.10 : 0.055)
                .allowsHitTesting(false)
        }
        // Warm archival page block along the fore-edge with board overhang & striations.
        .overlay(alignment: .trailing) {
            pageBlockEdge(width: edgeWidth)
                .padding(.vertical, 2.2)
                .padding(.trailing, 0.8)
                .opacity(max(0, 1 - Double(depth) * 1.15))
        }
        // Hardcover French groove (hinge valley + raised specular ridge along the spine seam).
        .overlay(alignment: .leading) {
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.32), location: 0.00),
                    .init(color: .black.opacity(0.14), location: 0.18),
                    .init(color: .white.opacity(0.16), location: 0.34),
                    .init(color: .black.opacity(0.28), location: 0.56),
                    .init(color: .white.opacity(0.16), location: 0.74),
                    .init(color: .clear, location: 1.00)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: grooveWidth)
        }
        // Studio directional illumination + gentle tabletop bottom darkening.
        .overlay {
            board.fill(
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(topLeftSheen), location: 0.00),
                        .init(color: .clear, location: 0.42),
                        .init(color: .black.opacity(coverShade), location: 1.00)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
        // Crisp overhead rim catchlight along the top board edge.
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [.white.opacity(0.28 * (1 - Double(depth) * 0.4)), .white.opacity(0.06), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 1.0)
            .padding(.horizontal, 1)
        }
        .clipShape(board)
        .overlay {
            board.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.30), .black.opacity(0.22)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.7
            )
        }
        .modifier(ZoomSource(id: book.id, namespace: namespace, active: zoomActive, cornerRadius: cornerRadius))
    }

    /// Warm cream multi-page fore-edge with fine paper striations and inner board lip shadow.
    private func pageBlockEdge(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            LinearGradient(
                stops: [
                    .init(color: Color(red: 0.76, green: 0.73, blue: 0.67), location: 0.00),
                    .init(color: Color(red: 0.96, green: 0.94, blue: 0.90), location: 0.22),
                    .init(color: Color(red: 0.85, green: 0.82, blue: 0.76), location: 0.46),
                    .init(color: Color(red: 0.95, green: 0.93, blue: 0.88), location: 0.68),
                    .init(color: Color(red: 0.80, green: 0.77, blue: 0.71), location: 0.88),
                    .init(color: Color(red: 0.66, green: 0.63, blue: 0.58), location: 1.00)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            // Subtle shadow tucked right inside the front board overhang.
            LinearGradient(
                colors: [.black.opacity(0.24), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: max(1, width * 0.35))
        }
        .frame(width: width)
        .clipShape(RoundedRectangle(cornerRadius: 0.6))
    }

    private func spine(width: CGFloat, depth: CGFloat) -> some View {
        let corners = RoundedRectangle(cornerRadius: min(2.2, cornerRadius), style: .continuous)
        let base = bindingColor.map { Color(uiColor: $0) }
            ?? ElsepageBookCoverMetrics.palette(seed: seed).first
            ?? .secondary
        // Shift cylindrical highlight slightly based on which side the spine faces.
        let highlightLoc: CGFloat = facesLeft ? 0.68 : 0.32

        return corners
            .fill(base)
            .frame(width: width, height: height)
            // Subtle woven cloth texture on the spine.
            .overlay {
                Image(uiImage: BookPaperGrain.tile)
                    .resizable(resizingMode: .tile)
                    .blendMode(.overlay)
                    .opacity(0.11)
                    .allowsHitTesting(false)
            }
            // Cylindrical spine curvature lighting across the width.
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(facesLeft ? 0.34 : 0.22), location: 0.00),
                        .init(color: .white.opacity(facesLeft ? 0.08 : 0.18), location: highlightLoc),
                        .init(color: .black.opacity(0.08), location: 0.55),
                        .init(color: .black.opacity(facesLeft ? 0.24 : 0.38), location: 1.00)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
            // Overhead key light + tabletop bottom ambient occlusion.
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.14), location: 0.00),
                        .init(color: .clear, location: 0.16),
                        .init(color: .clear, location: 0.78),
                        .init(color: .black.opacity(0.24), location: 1.00)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            // Delicate linen headband bands at top & bottom of standing spines.
            .overlay(alignment: .top) {
                if width >= 10 {
                    Rectangle()
                        .fill(Color(red: 0.94, green: 0.91, blue: 0.85).opacity(0.26 * Double(depth)))
                        .frame(height: 1.5)
                        .padding(.horizontal, 2)
                        .padding(.top, 2)
                }
            }
            .overlay(alignment: .bottom) {
                if width >= 10 {
                    Rectangle()
                        .fill(Color.black.opacity(0.28 * Double(depth)))
                        .frame(height: 1.5)
                        .padding(.horizontal, 2)
                        .padding(.bottom, 2)
                }
            }
            // Foil-stamped spine title with tiny deboss shadow.
            .overlay {
                Text(book.title)
                    .font(.system(size: 11, weight: .semibold, design: .serif))
                    .foregroundStyle(Color(white: 0.96).opacity(0.94))
                    .shadow(color: .black.opacity(0.35), radius: 0.5, x: 0, y: 0.5)
                    .lineLimit(1)
                    .frame(width: max(0, height - 28))
                    .rotationEffect(.degrees(90))
                    .opacity(min(1, max(0, width - 10) / 8))
            }
            .clipShape(corners)
            .overlay {
                corners.strokeBorder(.white.opacity(facesLeft ? 0.14 : 0.24), lineWidth: 0.5)
            }
    }

    /// Three-layer optical ground shadow:
    /// 1) Wide soft ambient pool (diffuse indoor light)
    /// 2) Mid-range directional cast tracking the live rotating bottom edge
    /// 3) Tight, high-density contact AO pinning the book solidly to the desk
    private func groundShadow(projection: ShelfBookProjection, length: CGFloat) -> some View {
        let aboveBaseline = 6 + max(0, -projection.farCorner.y)
        let isDark = colorScheme == .dark
        let tint = shadowTint

        return Canvas { context, size in
            let edge = projection.bottomEdge.map { point in
                CGPoint(x: point.x + size.width / 2, y: point.y + aboveBaseline)
            }

            // Layer 1: Wide diffuse ambient pool beneath and slightly trailing right.
            context.drawLayer { ambientPool in
                ambientPool.addFilter(.blur(radius: 10.5))
                let direction = CGVector(dx: length * 0.38, dy: length * 1.05)
                let opacityScale = isDark ? 0.26 : 0.13
                for (start, end) in zip(edge, edge.dropFirst()) {
                    drawCast(
                        from: start,
                        to: end,
                        direction: direction,
                        tint: tint,
                        nearOpacity: opacityScale,
                        midOpacity: opacityScale * 0.42,
                        in: ambientPool
                    )
                }
            }

            // Layer 2: Mid-range directional cast that pivots smoothly with the book.
            context.drawLayer { midCast in
                midCast.addFilter(.blur(radius: 3.8))
                let direction = CGVector(dx: length * 0.24, dy: length * 0.62)
                let opacityScale = isDark ? 0.34 : 0.20
                for (start, end) in zip(edge, edge.dropFirst()) {
                    drawCast(
                        from: start,
                        to: end,
                        direction: direction,
                        tint: tint,
                        nearOpacity: opacityScale,
                        midOpacity: opacityScale * 0.45,
                        in: midCast
                    )
                }
            }

            // Layer 3: Tight contact ambient occlusion anchoring the book base.
            context.drawLayer { contact in
                contact.addFilter(.blur(radius: 1.0))
                let near = facesLeft ? edge[2] : edge[0]
                let far = facesLeft ? edge[0] : edge[2]
                let nearAlpha = isDark ? 0.55 : 0.36
                let farAlpha = (isDark ? 0.30 : 0.24) - (isDark ? 0.14 : 0.13) * Double(projection.depth)
                contact.stroke(
                    Path { $0.addLines(edge) },
                    with: .linearGradient(
                        Gradient(colors: [tint.opacity(nearAlpha), tint.opacity(max(0.06, farAlpha))]),
                        startPoint: near,
                        endPoint: CGPoint(x: far.x, y: near.y)
                    ),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .frame(width: projection.layoutWidth + 46, height: Self.shadowClearance + aboveBaseline)
        .offset(y: Self.shadowClearance)
        .allowsHitTesting(false)
    }

    private func drawCast(
        from start: CGPoint,
        to end: CGPoint,
        direction: CGVector,
        tint: Color,
        nearOpacity: Double,
        midOpacity: Double,
        in context: GraphicsContext
    ) {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 0.5 else { return }

        // Fade perpendicular to the contact edge so the far edge of each
        // strip reaches zero opacity, including along a receding cover.
        let normal = CGVector(dx: -dy / length, dy: dx / length)
        let falloff = normal.dx * direction.dx + normal.dy * direction.dy
        let cast = Path { path in
            path.addLines([
                start, end,
                CGPoint(x: end.x + direction.dx, y: end.y + direction.dy),
                CGPoint(x: start.x + direction.dx, y: start.y + direction.dy)
            ])
            path.closeSubpath()
        }
        context.fill(
            cast,
            with: .linearGradient(
                Gradient(colors: [tint.opacity(nearOpacity), tint.opacity(midOpacity), .clear]),
                startPoint: start,
                endPoint: CGPoint(x: start.x + normal.dx * falloff, y: start.y + normal.dy * falloff)
            )
        )
    }
}

/// The rendered cover and its shadow use the same projection and seam.
private struct ShelfBookProjection {
    let depth: CGFloat
    let spineWidth: CGFloat
    let layoutWidth: CGFloat
    let spineOffset: CGFloat
    let coverOffset: CGFloat
    let coverTransform: ProjectionTransform
    let farCorner: CGPoint
    /// Ordered left to right, relative to the center and base of the book.
    let bottomEdge: [CGPoint]

    init(coverWidth: CGFloat, height: CGFloat, turn: Double, facesLeft: Bool) {
        let radians = turn * .pi / 180
        let facing: CGFloat = facesLeft ? -1 : 1
        let cosine = CGFloat(cos(radians))
        depth = CGFloat(sin(radians))
        let frontWidth = coverWidth * cosine
        spineWidth = min(25, coverWidth * 0.2) * depth
        layoutWidth = frontWidth + spineWidth
        spineOffset = -facing * frontWidth / 2
        coverOffset = facing * (spineWidth - frontWidth + coverWidth) / 2

        let hingeX = facesLeft ? coverWidth : 0
        let hingeY = height / 2
        var turnTransform = ProjectionTransform()
        turnTransform.m11 = cosine
        turnTransform.m13 = facing * 0.22 * depth / coverWidth
        coverTransform = ProjectionTransform(CGAffineTransform(translationX: -hingeX, y: -hingeY))
            .concatenating(turnTransform)
            .concatenating(ProjectionTransform(CGAffineTransform(translationX: hingeX, y: hingeY)))

        let leftInView = coverOffset - coverWidth / 2
        let farOnCover = CGPoint(x: facesLeft ? 0 : coverWidth, y: height).applying(coverTransform)
        farCorner = CGPoint(x: farOnCover.x + leftInView, y: farOnCover.y - height)
        let seam = CGPoint(x: hingeX + leftInView, y: 0)
        let outsideSpine = CGPoint(x: -facing * layoutWidth / 2, y: 0)
        bottomEdge = facesLeft ? [farCorner, seam, outsideSpine] : [outsideSpine, seam, farCorner]
    }
}

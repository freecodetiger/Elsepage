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

/// Pre-baked soft shadow sprites cached once in memory. Replaces 30+ per-frame
/// Gaussian `.blur` passes and `.mask` offscreen passes with direct GPU texture draws.
enum BookShadowSprites {
    static let lightPool: UIImage = makePool(r: 28, g: 23, b: 16, peakAlpha: 0.22)
    static let darkPool: UIImage = makePool(r: 0, g: 0, b: 0, peakAlpha: 0.42)
    static let lightLateralAO: UIImage = makeLateralAO(r: 28, g: 23, b: 16, peakAlpha: 0.14)
    static let darkLateralAO: UIImage = makeLateralAO(r: 0, g: 0, b: 0, peakAlpha: 0.30)

    static func pool(dark: Bool) -> UIImage { dark ? darkPool : lightPool }
    static func lateralAO(dark: Bool) -> UIImage { dark ? darkLateralAO : lightLateralAO }

    /// Smooth feathered elliptical floor shadow (cosine-squared falloff).
    private static func makePool(r: Double, g: Double, b: Double, peakAlpha: Double) -> UIImage {
        let w = 96, h = 48
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let ny = (Double(y) + 0.5) / Double(h) * 2.0 - 1.0
            for x in 0..<w {
                let nx = (Double(x) + 0.5) / Double(w) * 2.0 - 1.0
                let d = hypot(nx, ny)
                let falloff: Double = d >= 1.0 ? 0.0 : pow(cos(d * .pi / 2.0), 2.4)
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

    /// Horizontally decaying and vertically feathered ambient occlusion strip.
    /// Left edge is opaque (`peakAlpha`), fading smoothly to transparent on the right.
    private static func makeLateralAO(r: Double, g: Double, b: Double, peakAlpha: Double) -> UIImage {
        let w = 16, h = 64
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            let ty = (Double(y) + 0.5) / Double(h)
            let verticalFeather: Double
            if ty < 0.14 {
                verticalFeather = ty / 0.14
            } else if ty > 0.88 {
                verticalFeather = (1.0 - ty) / 0.12
            } else {
                verticalFeather = 1.0
            }
            for x in 0..<w {
                let tx = (Double(x) + 0.5) / Double(w)
                let horiz = pow(1.0 - tx, 1.8)
                let a = horiz * verticalFeather * peakAlpha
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

/// The front pivots at its seam with the spine, so they stay joined as the book turns.
/// Layout stays fixed at `coverWidth`; perspective shrinking uses GPU `scaleEffect`
/// so text and artwork never reflow during horizontal scrolling.
struct LibraryShelfBook: View {
    static let shadowClearance: CGFloat = 34

    @Environment(\.colorScheme) private var colorScheme

    let book: Book
    let image: UIImage?
    let bindingColor: UIColor?
    let namespace: Namespace.ID
    let zoomActive: Bool
    let facesLeft: Bool
    let coverWidth: CGFloat
    let scale: CGFloat
    let turn: Double

    private var seed: Int { Int(book.id.rawValue.uuid.0) }
    private var height: CGFloat { coverWidth / ElsepageBookCoverMetrics.aspectRatio }
    private var cornerRadius: CGFloat { min(3.5, coverWidth * 0.022) }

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

            cover(depth: projection.depth, isFarEdge: turn >= 84)
                .projectionEffect(projection.coverTransform)
                .offset(x: projection.coverOffset)
        }
        .frame(width: projection.layoutWidth, height: height)
        .overlay(alignment: facesLeft ? .trailing : .leading) {
            // Pre-feathered lateral ambient occlusion between standing spines (zero .mask pass).
            if projection.depth > 0.32 {
                let aoOpacity = Double(min(1, (projection.depth - 0.32) / 0.65))
                Image(uiImage: BookShadowSprites.lateralAO(dark: colorScheme == .dark))
                    .resizable()
                    .scaleEffect(x: facesLeft ? -1 : 1, y: 1)
                    .frame(width: 7, height: height)
                    .opacity(aoOpacity)
                    .offset(x: facesLeft ? 6 : -6)
                    .allowsHitTesting(false)
            }
        }
        .background(alignment: .bottom) {
            groundShadow(projection: projection, length: min(28, height * 0.10))
        }
        .scaleEffect(scale, anchor: .bottom)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func cover(depth: CGFloat, isFarEdge: Bool) -> some View {
        let board = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        if isFarEdge {
            // LOD fast path for flanking spines turned almost edge-on: skips
            // front-face grain, groove, page striations, and rim strokes.
            let fallback = bindingColor.map { Color(uiColor: $0) }
                ?? ElsepageBookCoverMetrics.palette(seed: seed).first
                ?? .secondary
            board
                .fill(fallback)
                .overlay(board.fill(Color.black.opacity(facesLeft ? 0.16 : 0.36)))
                .frame(width: coverWidth, height: height)
        } else {
            let edgeWidth = min(4.2, coverWidth * 0.026)
            let grooveWidth = min(12, coverWidth * 0.068)
            let coverShade = 0.05 + (facesLeft ? 0.10 : 0.32) * Double(depth)
            let topLeftSheen = 0.09 * (1 - Double(depth) * 0.65)

            ElsepageBookCover(
                image: image,
                title: book.title,
                author: book.author,
                seed: seed,
                showsShadow: false,
                width: coverWidth,
                cornerRadius: cornerRadius
            )
            // Matte bookcloth / archival paper grain via direct hardware Alpha blend.
            .overlay {
                Image(uiImage: BookPaperGrain.tile)
                    .resizable(resizingMode: .tile)
                    .opacity(image == nil ? 0.55 : 0.30)
                    .allowsHitTesting(false)
            }
            // Warm archival page block along the fore-edge with board overhang & striations.
            .overlay(alignment: .trailing) {
                if depth < 0.78 {
                    pageBlockEdge(width: edgeWidth)
                        .padding(.vertical, 2.4)
                        .padding(.trailing, 0.8)
                        .opacity(max(0, 1 - Double(depth) * 1.25))
                }
            }
            // Hardcover French groove (hinge valley + raised specular ridge along the spine seam).
            .overlay(alignment: .leading) {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.30), location: 0.00),
                        .init(color: .black.opacity(0.13), location: 0.18),
                        .init(color: .white.opacity(0.15), location: 0.34),
                        .init(color: .black.opacity(0.26), location: 0.56),
                        .init(color: .white.opacity(0.15), location: 0.74),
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
                    colors: [.white.opacity(0.26 * (1 - Double(depth) * 0.4)), .white.opacity(0.05), .clear],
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
                        colors: [.white.opacity(0.28), .black.opacity(0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.7
                )
            }
            .modifier(ZoomSource(id: book.id, namespace: namespace, active: zoomActive, cornerRadius: cornerRadius))
        }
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
        let highlightLoc: CGFloat = facesLeft ? 0.68 : 0.32

        return corners
            .fill(base)
            .frame(width: width, height: height)
            // Direct Alpha woven cloth grain (zero offscreen blend pass).
            .overlay {
                Image(uiImage: BookPaperGrain.tile)
                    .resizable(resizingMode: .tile)
                    .opacity(0.50)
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
            // Editorial binding trim bands: gives standing spines visual rhythm
            // beyond dense small lettering.
            .overlay(alignment: .top) {
                if width >= 11 {
                    VStack(spacing: 14) {
                        Rectangle()
                            .fill(Color(red: 0.94, green: 0.91, blue: 0.85).opacity(0.24 * Double(depth)))
                            .frame(height: 1.5)
                            .padding(.horizontal, 2)
                        Rectangle()
                            .fill(Color.white.opacity(0.16 * Double(depth)))
                            .frame(height: 0.75)
                            .padding(.horizontal, 3)
                    }
                    .padding(.top, 2)
                }
            }
            .overlay(alignment: .bottom) {
                if width >= 11 {
                    VStack(spacing: 14) {
                        Rectangle()
                            .fill(Color.white.opacity(0.14 * Double(depth)))
                            .frame(height: 0.75)
                            .padding(.horizontal, 3)
                        Rectangle()
                            .fill(Color.black.opacity(0.26 * Double(depth)))
                            .frame(height: 1.5)
                            .padding(.horizontal, 2)
                    }
                    .padding(.bottom, 2)
                }
            }
            // Quieter, refined spine title so flanking volumes read as calm cloth & color first.
            .overlay {
                Text(book.title)
                    .font(.system(size: 10.5, weight: .medium, design: .serif))
                    .tracking(0.8)
                    .foregroundStyle(Color(white: 0.96).opacity(0.78))
                    .lineLimit(1)
                    .frame(width: max(0, height - 56))
                    .rotationEffect(.degrees(90))
                    .opacity(min(1, max(0, width - 11) / 8))
            }
            .clipShape(corners)
            .overlay {
                corners.strokeBorder(.white.opacity(facesLeft ? 0.14 : 0.24), lineWidth: 0.5)
            }
    }

    /// Zero-blur three-layer optical ground shadow (120Hz-safe):
    /// 1) Pre-baked feathered ambient pool sprite (single textured quad, 0 blur passes)
    /// 2) Live rotating soft-gradient directional cast trapezoid (0 blur passes)
    /// 3) Two-band tight contact AO hugging `bottomEdge` (0 blur passes)
    private func groundShadow(projection: ShelfBookProjection, length: CGFloat) -> some View {
        let aboveBaseline = 6 + max(0, -projection.farCorner.y)
        let isDark = colorScheme == .dark
        let tint = shadowTint
        let poolSprite = BookShadowSprites.pool(dark: isDark)

        return Canvas { context, size in
            let edge = projection.bottomEdge.map { point in
                CGPoint(x: point.x + size.width / 2, y: point.y + aboveBaseline)
            }

            // Layer 1: Pre-baked feathered ambient pool anchored below the book footprint.
            let minX = edge.map(\.x).min() ?? 0
            let maxX = edge.map(\.x).max() ?? size.width
            let baseY = edge.map(\.y).max() ?? aboveBaseline
            let poolRect = CGRect(
                x: minX - 14,
                y: baseY - 7,
                width: (maxX - minX) + 34,
                height: length * 1.12
            )
            context.draw(Image(uiImage: poolSprite), in: poolRect)

            // Layer 2: Live rotating directional cast with smooth perpendicular alpha falloff.
            let direction = CGVector(dx: length * 0.24, dy: length * 0.64)
            let castAlpha = isDark ? 0.30 : 0.16
            for (start, end) in zip(edge, edge.dropFirst()) {
                drawCast(
                    from: start,
                    to: end,
                    direction: direction,
                    tint: tint,
                    nearOpacity: castAlpha,
                    midOpacity: castAlpha * 0.38,
                    in: context
                )
            }

            // Layer 3: Two-band tight contact ambient occlusion pinning the book to the desk.
            let near = facesLeft ? edge[2] : edge[0]
            let far = facesLeft ? edge[0] : edge[2]
            let contactPath = Path { $0.addLines(edge) }
            let haloAlpha = isDark ? 0.28 : 0.15
            context.stroke(
                contactPath,
                with: .linearGradient(
                    Gradient(colors: [tint.opacity(haloAlpha), tint.opacity(haloAlpha * 0.45)]),
                    startPoint: near,
                    endPoint: CGPoint(x: far.x, y: near.y)
                ),
                style: StrokeStyle(lineWidth: 4.0, lineCap: .round, lineJoin: .round)
            )
            let coreNear = isDark ? 0.56 : 0.34
            let coreFar = (isDark ? 0.30 : 0.20) - (isDark ? 0.12 : 0.10) * Double(projection.depth)
            context.stroke(
                contactPath,
                with: .linearGradient(
                    Gradient(colors: [tint.opacity(coreNear), tint.opacity(max(0.06, coreFar))]),
                    startPoint: near,
                    endPoint: CGPoint(x: far.x, y: near.y)
                ),
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            )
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
                Gradient(stops: [
                    .init(color: tint.opacity(nearOpacity), location: 0.0),
                    .init(color: tint.opacity(midOpacity), location: 0.42),
                    .init(color: tint.opacity(midOpacity * 0.25), location: 0.78),
                    .init(color: .clear, location: 1.0)
                ]),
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

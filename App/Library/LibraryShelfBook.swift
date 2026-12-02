import LibraryCore
import SwiftUI

/// The front pivots at its seam with the spine, so they stay joined as the book turns.
struct LibraryShelfBook: View {
    static let shadowClearance: CGFloat = 34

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
    private var cornerRadius: CGFloat { min(3, coverWidth * 0.022) }

    var body: some View {
        let projection = ShelfBookProjection(coverWidth: coverWidth, height: height, turn: turn, facesLeft: facesLeft)

        ZStack {
            if projection.spineWidth >= 1 {
                spine(width: projection.spineWidth)
                    .opacity(min(1, projection.spineWidth / 6))
                    .offset(x: projection.spineOffset)
            }

            cover(depth: projection.depth)
                .projectionEffect(projection.coverTransform)
                .offset(x: projection.coverOffset)
        }
        .frame(width: projection.layoutWidth, height: height)
        .background(alignment: .bottom) {
            groundShadow(projection: projection, length: min(27, height * 0.105))
        }
        .accessibilityHidden(true)
    }

    private func cover(depth: CGFloat) -> some View {
        let board = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let edgeWidth = min(3.4, coverWidth * 0.025)
        let coverShade = 0.08 + (facesLeft ? 0.04 : 0.24) * Double(depth)
        return ElsepageBookCover(
            image: image,
            title: book.title,
            author: book.author,
            seed: seed,
            showsShadow: false,
            width: coverWidth,
            cornerRadius: cornerRadius
        )
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.94), Color(red: 0.73, green: 0.71, blue: 0.67)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: edgeWidth)
                .padding(.vertical, 1.4)
                .padding(.trailing, 0.6)
                .opacity(1 - Double(depth))
        }
        .overlay(alignment: .leading) {
            LinearGradient(
                colors: [.black.opacity(0.25), .white.opacity(0.11), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: min(7, coverWidth * 0.048))
        }
        .overlay {
            board.fill(
                LinearGradient(
                    colors: [.white.opacity(0.07), .clear, .black.opacity(coverShade)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
        .clipShape(board)
        .overlay {
            board.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.29), .black.opacity(0.24)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.7
            )
        }
        .modifier(ZoomSource(id: book.id, namespace: namespace, active: zoomActive, cornerRadius: cornerRadius))
    }

    private func spine(width: CGFloat) -> some View {
        let corners = RoundedRectangle(cornerRadius: min(2, cornerRadius))
        let base = bindingColor.map { Color(uiColor: $0) }
            ?? ElsepageBookCoverMetrics.palette(seed: seed).first
            ?? .secondary
        return corners
            .fill(base)
            .frame(width: width, height: height)
            .overlay {
                LinearGradient(
                    colors: [
                        .white.opacity(facesLeft ? 0.03 : 0.10),
                        .black.opacity(facesLeft ? 0.14 : 0.03),
                        .black.opacity(facesLeft ? 0.38 : 0.25)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .overlay {
                Text(book.title)
                    .font(.system(size: 11, weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(width: max(0, height - 24))
                    .rotationEffect(.degrees(90))
                    .opacity(min(1, max(0, width - 10) / 8))
            }
            .clipShape(corners)
            .overlay {
                corners.strokeBorder(.white.opacity(facesLeft ? 0.12 : 0.22), lineWidth: 0.5)
            }
    }

    private func groundShadow(projection: ShelfBookProjection, length: CGFloat) -> some View {
        let aboveBaseline = 5 + max(0, -projection.farCorner.y)
        return Canvas { context, size in
            let edge = projection.bottomEdge.map { point in
                CGPoint(x: point.x + size.width / 2, y: point.y + aboveBaseline)
            }
            context.drawLayer { light in
                light.addFilter(.blur(radius: 2.8))
                let direction = CGVector(dx: length * 0.30, dy: length)
                for (start, end) in zip(edge, edge.dropFirst()) {
                    drawCast(from: start, to: end, direction: direction, in: light)
                }
            }
            context.drawLayer { ambient in
                ambient.addFilter(.blur(radius: 0.9))
                let near = facesLeft ? edge[2] : edge[0]
                let far = facesLeft ? edge[0] : edge[2]
                let fade = 0.20 - 0.17 * Double(projection.depth)
                ambient.stroke(
                    Path { $0.addLines(edge) },
                    with: .linearGradient(
                        Gradient(colors: [.black.opacity(0.20), .black.opacity(fade)]),
                        startPoint: near,
                        endPoint: CGPoint(x: far.x, y: near.y)
                    ),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .frame(width: projection.layoutWidth + 30, height: Self.shadowClearance + aboveBaseline)
        .offset(y: Self.shadowClearance)
        .allowsHitTesting(false)
    }

    private func drawCast(from start: CGPoint, to end: CGPoint, direction: CGVector, in context: GraphicsContext) {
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
                Gradient(colors: [.black.opacity(0.18), .black.opacity(0.09), .clear]),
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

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
        let radians = turn * .pi / 180
        let frontWidth = coverWidth * CGFloat(cos(radians))
        let depth = CGFloat(abs(sin(radians)))
        let spineWidth = min(25, coverWidth * 0.2) * depth
        let footprint = frontWidth + spineWidth
        let facing: CGFloat = facesLeft ? -1 : 1

        ZStack {
            if spineWidth >= 1 {
                spine(width: spineWidth)
                    .opacity(min(1, spineWidth / 6))
                    .offset(x: -facing * frontWidth / 2)
            }

            cover(depth: depth)
                .rotation3DEffect(
                    .degrees(Double(facing) * turn),
                    axis: (x: 0, y: 1, z: 0),
                    anchor: facesLeft ? .trailing : .leading,
                    perspective: 0.22
                )
                .offset(x: facing * (spineWidth - frontWidth + coverWidth) / 2)
        }
        .frame(width: footprint, height: height)
        .background(alignment: .bottom) {
            groundShadow(width: footprint, length: min(27, height * 0.105))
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

    private func groundShadow(width: CGFloat, length: CGFloat) -> some View {
        Canvas { context, size in
            let foot = CGPoint(x: size.width / 2, y: 5)
            let far = CGPoint(x: foot.x + length * 0.40, y: foot.y + length)
            let nearHalf = width * 0.48
            let farHalf = width * 0.43
            let cast = Path { path in
                path.move(to: CGPoint(x: foot.x - nearHalf, y: foot.y))
                path.addLine(to: CGPoint(x: foot.x + nearHalf, y: foot.y))
                path.addLine(to: CGPoint(x: far.x + farHalf, y: far.y))
                path.addLine(to: CGPoint(x: far.x - farHalf, y: far.y))
                path.closeSubpath()
            }
            context.drawLayer { light in
                light.addFilter(.blur(radius: 2.8))
                light.fill(
                    cast,
                    with: .linearGradient(
                        Gradient(colors: [.black.opacity(0.24), .black.opacity(0.15), .clear]),
                        startPoint: foot,
                        endPoint: far
                    )
                )
            }
            context.drawLayer { contact in
                contact.addFilter(.blur(radius: 0.8))
                let edge = CGRect(x: foot.x - width * 0.44, y: foot.y - 0.6, width: width * 0.88, height: 1.9)
                contact.fill(Path(roundedRect: edge, cornerRadius: 0.8), with: .color(.black.opacity(0.29)))
            }
        }
        .frame(width: width + 30, height: Self.shadowClearance + 5)
        .offset(y: Self.shadowClearance)
        .allowsHitTesting(false)
    }
}

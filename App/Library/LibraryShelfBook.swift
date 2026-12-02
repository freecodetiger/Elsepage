import LibraryCore
import SwiftUI

/// The front pivots at its seam with the spine, so they stay joined as the book turns.
struct LibraryShelfBook: View, Animatable {
    let book: Book
    let image: UIImage?
    let namespace: Namespace.ID
    let zoomActive: Bool
    let facesLeft: Bool
    nonisolated var coverWidth: CGFloat
    nonisolated var turn: Double

    nonisolated var animatableData: AnimatablePair<CGFloat, Double> {
        get { AnimatablePair(coverWidth, turn) }
        set {
            coverWidth = newValue.first
            turn = newValue.second
        }
    }

    private var seed: Int { Int(book.id.rawValue.uuid.0) }
    private var height: CGFloat { coverWidth / ElsepageBookCoverMetrics.aspectRatio }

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

            ElsepageBookCover(
                image: image,
                title: book.title,
                author: book.author,
                seed: seed,
                showsShadow: false,
                width: coverWidth
            )
            .modifier(ZoomSource(id: book.id, namespace: namespace, active: zoomActive))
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
            groundShadow(width: footprint, length: 12 + 5 * (1 - depth))
        }
        .accessibilityHidden(true)
    }

    private func spine(width: CGFloat) -> some View {
        let corners = RoundedRectangle(cornerRadius: 3)
        return corners
            .fill(
                LinearGradient(
                    colors: ElsepageBookCoverMetrics.palette(seed: seed),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: width, height: height)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: coverWidth, height: height)
                        .clipped()
                        .frame(width: width, height: height, alignment: facesLeft ? .trailing : .leading)
                        .clipped()
                        .opacity(0.36)
                }
            }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.45), location: 0),
                        .init(color: .black.opacity(0.20), location: 0.24),
                        .init(color: .black.opacity(0.45), location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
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
                corners.strokeBorder(.white.opacity(0.15), lineWidth: 0.5)
            }
    }

    private func groundShadow(width: CGFloat, length: CGFloat) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: [.black.opacity(0.23), .black.opacity(0.08), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.13),
                        .init(color: .black, location: 0.83),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }

            Capsule()
                .fill(.black.opacity(0.26))
                .frame(width: width * 0.88, height: 2)
                .blur(radius: 1)
        }
        .frame(width: width, height: length)
        .offset(x: 2, y: length - 1)
    }
}

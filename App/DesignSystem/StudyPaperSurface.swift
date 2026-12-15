import SwiftUI
import UIKit

/// Pre-baked 256×256 cotton-paper grain. Generated once on first use from a
/// deterministic seed with two soft box-blur passes (wrapping edges so the tile
/// is seamless), then reused as a static `UIImage`. Keeps 120Hz scrolling free
/// of per-frame Canvas noise or large-radius blur.
// ponytail: 256px grayscale tile, upgrade to a baked asset catalog texture if
// the in-memory render ever shows up in launch profiles.
enum StudyPaperGrain {
    static let tile: UIImage = renderTile()

    private static func renderTile() -> UIImage {
        let side = 256
        var values = [UInt8](repeating: 0, count: side * side)

        // Deterministic LCG so the grain is identical across launches.
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in values.indices {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            values[index] = UInt8((state >> 33) & 0xFF)
        }

        // Two 3×3 box-blur passes with wrapped indices: soft pulp fibers, no
        // visible pixel speckle, and edges still tile seamlessly.
        for _ in 0..<2 {
            var blurred = values
            for y in 0..<side {
                for x in 0..<side {
                    var sum = 0
                    for dy in -1...1 {
                        let yy = (y + dy + side) % side
                        for dx in -1...1 {
                            let xx = (x + dx + side) % side
                            sum += Int(values[yy * side + xx])
                        }
                    }
                    blurred[y * side + x] = UInt8(sum / 9)
                }
            }
            values = blurred
        }

        // Compress the blurred noise into a gentle 0.65...0.91 luminance band so
        // it reads as paper texture rather than visible static.
        let pixels = values.map { byte -> UInt8 in
            let normalized = (Double(byte) - 127.5) / 127.5
            let luminance = 0.78 + normalized * 0.13
            return UInt8(min(max(luminance, 0), 1) * 255)
        }

        let colorSpace = CGColorSpaceCreateDeviceGray()
        var bytes = pixels
        let image: CGImage? = bytes.withUnsafeMutableBytes { buffer in
            guard let base = buffer.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: side,
                      height: side,
                      bitsPerComponent: 8,
                      bytesPerRow: side,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else { return nil }
            return ctx.makeImage()
        }
        guard let image else {
            return UIImage()
        }
        return UIImage(cgImage: image)
    }
}

private struct StudyPaperCanvasModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                ElsepageColor.canvas
                if !reduceTransparency, contrast != .increased {
                    Image(uiImage: StudyPaperGrain.tile)
                        .resizable(resizingMode: .tile)
                        .blendMode(colorScheme == .dark ? .screen : .multiply)
                        .opacity(colorScheme == .dark ? 0.022 : 0.028)
                }
            }
            .compositingGroup()
            .allowsHitTesting(false)
            .ignoresSafeArea()
        }
    }
}

extension View {
    /// Full-bleed Private Study paper canvas: warm cotton paper (light) or
    /// night-reading charcoal (dark) with a 2–3% baked grain overlay.
    func studyPaperCanvas() -> some View {
        modifier(StudyPaperCanvasModifier())
    }
}

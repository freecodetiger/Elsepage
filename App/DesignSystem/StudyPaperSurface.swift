import SwiftUI
import UIKit

/// Pre-baked 256×256 cotton-paper grain. Generated once on first use from a
/// deterministic seed by bilinearly upsampling half-resolution noise with
/// wrapped indices (seamless tile), then reused as a static `UIImage`. Keeps
/// 120Hz scrolling free of per-frame Canvas noise or large-radius blur.
// ponytail: 256px grayscale tile, upgrade to a baked asset catalog texture if
// the in-memory render ever shows up in launch profiles.
enum StudyPaperGrain {
    static let tile: UIImage = renderTile()

    private static func renderTile() -> UIImage {
        let side = 256
        let coarse = 128
        var noise = [UInt8](repeating: 0, count: coarse * coarse)

        // Deterministic LCG so the grain is identical across launches.
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        for index in noise.indices {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            noise[index] = UInt8((state >> 33) & 0xFF)
        }

        // Bilinear upsample of the half-resolution noise: very soft pulp
        // fibers, no visible pixel speckle, and wrapped indices keep the 256×256
        // tile seamless on all four edges.
        var pixels = [UInt8](repeating: 0, count: side * side)
        for y in 0..<side {
            for x in 0..<side {
                let gx = Double(x) / 2
                let gy = Double(y) / 2
                let ix = Int(gx)
                let iy = Int(gy)
                let x0 = ix % coarse
                let y0 = iy % coarse
                let x1 = (x0 + 1) % coarse
                let y1 = (y0 + 1) % coarse
                let fx = gx - Double(ix)
                let fy = gy - Double(iy)
                let v00 = Double(noise[y0 * coarse + x0])
                let v10 = Double(noise[y0 * coarse + x1])
                let v01 = Double(noise[y1 * coarse + x0])
                let v11 = Double(noise[y1 * coarse + x1])
                let top = v00 * (1 - fx) + v10 * fx
                let bottom = v01 * (1 - fx) + v11 * fx
                let value = top * (1 - fy) + bottom * fy

                // Compress into a gentle luminance band so it reads as paper
                // texture rather than visible static.
                let normalized = (value - 127.5) / 127.5
                let luminance = 0.78 + normalized * 0.26
                pixels[y * side + x] = UInt8(min(max(luminance, 0), 1) * 255)
            }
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

import SwiftUI
import UIKit

/// Architectural light-wood & monochrome matte-charcoal palette for the multi-tier
/// library bookcase. Light mode evokes pale white ash / oak paired with Elsepage's
/// warm paper canvas; Dark mode strictly upholds pure monochrome discipline (`r == g == b`).
enum ShelfWoodPalette {
    static func bookcaseWall(dark: Bool) -> Color {
        dark ? Color(red: 0.047, green: 0.047, blue: 0.047) : ElsepageColor.canvas
    }

    static func bookcaseBackboard(dark: Bool) -> Color {
        dark
            ? Color(red: 0.067, green: 0.067, blue: 0.067)
            : Color(red: 0.937, green: 0.925, blue: 0.902)
    }

    static func woodPlankTop(dark: Bool) -> Color {
        dark
            ? Color(red: 0.141, green: 0.141, blue: 0.141)
            : Color(red: 0.918, green: 0.886, blue: 0.839)
    }

    static func woodPlankFront(dark: Bool) -> Color {
        dark
            ? Color(red: 0.106, green: 0.106, blue: 0.106)
            : Color(red: 0.875, green: 0.831, blue: 0.769)
    }

    static func woodSideStile(dark: Bool) -> Color {
        dark
            ? Color(red: 0.118, green: 0.118, blue: 0.118)
            : Color(red: 0.890, green: 0.851, blue: 0.792)
    }

    static func woodBevelHighlight(dark: Bool) -> Color {
        Color.white.opacity(dark ? 0.08 : 0.48)
    }

    static func woodEdgeShadow(dark: Bool) -> Color {
        dark
            ? Color.black.opacity(0.55)
            : Color(red: 0.561, green: 0.494, blue: 0.408).opacity(0.18)
    }

    static func woodCastShadow(dark: Bool) -> Color {
        dark
            ? Color.black.opacity(0.46)
            : Color(red: 0.290, green: 0.251, blue: 0.204).opacity(0.12)
    }

    static func slotRecessFill(dark: Bool) -> Color {
        dark
            ? Color(red: 0.031, green: 0.031, blue: 0.031).opacity(0.84)
            : Color(red: 0.824, green: 0.784, blue: 0.725).opacity(0.46)
    }

    static func bookendFill(dark: Bool) -> Color {
        dark
            ? Color(red: 0.243, green: 0.243, blue: 0.243)
            : Color(red: 0.725, green: 0.710, blue: 0.682)
    }

    static func bookendHighlight(dark: Bool) -> Color {
        Color.white.opacity(dark ? 0.12 : 0.36)
    }

    static func dropZoneValidFill(dark: Bool) -> Color {
        dark
            ? Color(white: 0.894).opacity(0.10)
            : Color(red: 0.137, green: 0.294, blue: 0.353).opacity(0.11)
    }

    static func dropZoneValidStroke(dark: Bool) -> Color {
        dark
            ? Color(white: 0.894).opacity(0.42)
            : Color(red: 0.137, green: 0.294, blue: 0.353).opacity(0.45)
    }

    static func dropZoneFullFill(dark: Bool) -> Color {
        dark
            ? Color(white: 0.894).opacity(0.15)
            : Color(red: 0.604, green: 0.353, blue: 0.290).opacity(0.12)
    }

    static func dropZoneFullStroke(dark: Bool) -> Color {
        dark
            ? Color(white: 0.894).opacity(0.55)
            : Color(red: 0.604, green: 0.353, blue: 0.290).opacity(0.48)
    }

    static func dropZoneFullLabel(dark: Bool) -> Color {
        dark
            ? Color(white: 0.894)
            : Color(red: 0.478, green: 0.247, blue: 0.196)
    }

    static func locatorAccent(dark: Bool) -> Color {
        dark ? Color(white: 0.894) : ElsepageColor.accent
    }

    static func focusScrim(dark: Bool) -> Color {
        dark
            ? Color.black.opacity(0.44)
            : Color(red: 0.965, green: 0.961, blue: 0.949).opacity(0.36)
    }
}

/// Pre-baked delicate wood grain tiles cached once in memory so planks and side
/// stiles composite at zero per-frame Canvas cost during 120Hz scrolling.
enum ShelfWoodTextureCache {
    static let lightHorizontal: UIImage = makeGrainTile(width: 256, height: 28, horizontal: true, dark: false)
    static let darkHorizontal: UIImage = makeGrainTile(width: 256, height: 28, horizontal: true, dark: true)
    static let lightVertical: UIImage = makeGrainTile(width: 24, height: 256, horizontal: false, dark: false)
    static let darkVertical: UIImage = makeGrainTile(width: 24, height: 256, horizontal: false, dark: true)

    static func horizontal(dark: Bool) -> UIImage { dark ? darkHorizontal : lightHorizontal }
    static func vertical(dark: Bool) -> UIImage { dark ? darkVertical : lightVertical }

    /// Generates delicate, straight, knot-free wood fibers (white ash in Light,
    /// pure neutral charcoal in Dark) via premultiplied-alpha bitmap pixels.
    private static func makeGrainTile(width: Int, height: Int, horizontal: Bool, dark: Bool) -> UIImage {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var state: UInt64 = horizontal ? 0xA11C_E042_7731_9021 : 0xB72D_1194_4810_C007
        func nextUnit() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 40) / Double(1 << 24)
        }

        let crossCount = horizontal ? height : width
        var fiberStrength = [Double](repeating: 0, count: crossCount)
        var fiberPhase = [Double](repeating: 0, count: crossCount)
        for idx in 0..<crossCount {
            fiberStrength[idx] = (nextUnit() - 0.5) * 2.0
            fiberPhase[idx] = nextUnit() * .pi * 2.0
        }

        // Base grain tint: warm oak fiber in light mode, pure neutral grey in dark mode.
        let lightDarkR = 165.0, lightDarkG = 146.0, lightDarkB = 122.0
        let lightBrightR = 250.0, lightBrightG = 245.0, lightBrightB = 236.0

        for y in 0..<height {
            for x in 0..<width {
                let along = Double(horizontal ? x : y)
                let across = horizontal ? y : x
                let alongLen = Double(horizontal ? width : height)

                // Smooth gentle wave along the board length + per-fiber density.
                let wave = sin(along / alongLen * .pi * 2.0 + fiberPhase[across]) * 0.35
                let fineWave = sin(along / alongLen * .pi * 6.0 + Double(across) * 0.9) * 0.15
                let combined = fiberStrength[across] * 0.65 + wave + fineWave

                let magnitude = min(1.0, abs(combined))
                let alpha: Double
                let r: Double
                let g: Double
                let b: Double

                if dark {
                    alpha = magnitude * (combined >= 0 ? 0.12 : 0.18)
                    let shade = combined >= 0 ? 220.0 : 0.0
                    r = shade; g = shade; b = shade
                } else {
                    alpha = magnitude * (combined >= 0 ? 0.10 : 0.17)
                    if combined >= 0 {
                        r = lightBrightR; g = lightBrightG; b = lightBrightB
                    } else {
                        r = lightDarkR; g = lightDarkG; b = lightDarkB
                    }
                }

                let offset = (y * width + x) * 4
                bytes[offset] = UInt8(min(255, r * alpha))
                bytes[offset + 1] = UInt8(min(255, g * alpha))
                bytes[offset + 2] = UInt8(min(255, b * alpha))
                bytes[offset + 3] = UInt8(min(255, 255.0 * alpha))
            }
        }

        return makePremultipliedImage(bytes: bytes, width: width, height: height, scale: 2)
    }

    private static func makePremultipliedImage(bytes: [UInt8], width: Int, height: Int, scale: CGFloat) -> UIImage {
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

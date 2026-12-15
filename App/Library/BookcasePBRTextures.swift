import CoreGraphics
import Foundation
import RealityKit
import UIKit

/// Procedural high-craft PBR material maps & warm study IBL environments cached once
/// in memory for the RealityKit 3D wooden bookcase.
/// Generates organic multi-octave oak/walnut wood grain, tangent-space normal maps,
/// satin roughness maps, baked shelf-cavity ambient occlusion, woven bookcloth/paper
/// micro-normals, and an equirectangular private-study lighting environment.
@MainActor
enum BookcasePBRTextures {
    struct WoodMaterialSet {
        let plank: PhysicallyBasedMaterial
        let backboard: PhysicallyBasedMaterial
        let sideWall: PhysicallyBasedMaterial
    }

    private static var lightWoodSet: WoodMaterialSet?
    private static var darkWoodSet: WoodMaterialSet?
    private static var cachedLightIBL: EnvironmentResource?
    private static var cachedDarkIBL: EnvironmentResource?
    private static var cachedPaperNormal: TextureResource?
    private static var cachedClothNormal: TextureResource?
    private static var cachedPageBlockMaterial: PhysicallyBasedMaterial?
    private static var cachedBrassMaterial: PhysicallyBasedMaterial?

    // MARK: - Study IBL Environment

    static func studyIBL(dark: Bool) async -> EnvironmentResource? {
        if dark, let hit = cachedDarkIBL { return hit }
        if !dark, let hit = cachedLightIBL { return hit }

        let cg = makeStudyEquirectangularImage(width: 256, height: 128, dark: dark)
        guard let cg else { return nil }
        let env = try? await EnvironmentResource(equirectangular: cg, withName: dark ? "study-dark" : "study-light")
        if let env {
            if dark { cachedDarkIBL = env } else { cachedLightIBL = env }
        }
        return env
    }

    // MARK: - Wood PBR Materials (Afternoon Oak / Evening Walnut)

    static func woodMaterials(dark: Bool) -> WoodMaterialSet {
        if dark, let hit = darkWoodSet { return hit }
        if !dark, let hit = lightWoodSet { return hit }

        let (albedoCG, normalCG, roughCG) = makeWoodMaps(size: 512, dark: dark)
        let aoCG = makeShelfCavityAOMap(size: 256, dark: dark)
        let floorAOCG = makeShelfFloorAOMap(size: 256, dark: dark)

        let albedoTex = albedoCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
        let normalTex = normalCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .normal)) }
        let roughTex = roughCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }
        let cavityAOTex = aoCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }
        let floorAOTex = floorAOCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }

        let fallbackTint = dark
            ? UIColor(red: 0.24, green: 0.17, blue: 0.12, alpha: 1)
            : UIColor(red: 0.72, green: 0.59, blue: 0.44, alpha: 1)

        var plank = PhysicallyBasedMaterial()
        if let albedoTex {
            plank.baseColor = .init(tint: .white, texture: .init(albedoTex))
        } else {
            plank.baseColor = .init(tint: fallbackTint)
        }
        if let normalTex { plank.normal = .init(texture: .init(normalTex)) }
        if let roughTex {
            plank.roughness = .init(texture: .init(roughTex))
        } else {
            plank.roughness = .init(floatLiteral: 0.56)
        }
        if let floorAOTex { plank.ambientOcclusion = .init(texture: .init(floorAOTex)) }
        plank.metallic = .init(floatLiteral: 0.0)
        plank.specular = .init(floatLiteral: 0.35)

        var backboard = PhysicallyBasedMaterial()
        let backTint = dark
            ? UIColor(red: 0.56, green: 0.52, blue: 0.48, alpha: 1)
            : UIColor(red: 0.78, green: 0.73, blue: 0.67, alpha: 1)
        if let albedoTex {
            backboard.baseColor = .init(tint: backTint, texture: .init(albedoTex))
        } else {
            backboard.baseColor = .init(tint: backTint)
        }
        if let normalTex { backboard.normal = .init(texture: .init(normalTex)) }
        backboard.roughness = .init(floatLiteral: 0.78)
        if let cavityAOTex { backboard.ambientOcclusion = .init(texture: .init(cavityAOTex)) }
        backboard.metallic = .init(floatLiteral: 0.0)

        var sideWall = PhysicallyBasedMaterial()
        let sideTint = dark
            ? UIColor(red: 0.84, green: 0.80, blue: 0.76, alpha: 1)
            : UIColor(red: 0.93, green: 0.90, blue: 0.86, alpha: 1)
        if let albedoTex {
            sideWall.baseColor = .init(tint: sideTint, texture: .init(albedoTex))
        } else {
            sideWall.baseColor = .init(tint: fallbackTint)
        }
        if let normalTex { sideWall.normal = .init(texture: .init(normalTex)) }
        if let roughTex { sideWall.roughness = .init(texture: .init(roughTex)) }
        sideWall.metallic = .init(floatLiteral: 0.0)

        let set = WoodMaterialSet(plank: plank, backboard: backboard, sideWall: sideWall)
        if dark { darkWoodSet = set } else { lightWoodSet = set }
        return set
    }

    // MARK: - Bookcloth / Paper Micro-Normals, Cream Page-Block & Brushed Brass

    static func paperNormalTexture() -> TextureResource? {
        if let hit = cachedPaperNormal { return hit }
        let cg = makeMicroNormalMap(size: 256, wovenCloth: false)
        let tex = cg.flatMap { try? TextureResource(image: $0, options: .init(semantic: .normal)) }
        cachedPaperNormal = tex
        return tex
    }

    static func clothNormalTexture() -> TextureResource? {
        if let hit = cachedClothNormal { return hit }
        let cg = makeMicroNormalMap(size: 256, wovenCloth: true)
        let tex = cg.flatMap { try? TextureResource(image: $0, options: .init(semantic: .normal)) }
        cachedClothNormal = tex
        return tex
    }

    static func pageBlockMaterial() -> PhysicallyBasedMaterial {
        if let hit = cachedPageBlockMaterial { return hit }
        var mat = PhysicallyBasedMaterial()
        if let cg = makePageBlockAlbedo(size: 128),
           let tex = try? TextureResource(image: cg, options: .init(semantic: .color)) {
            mat.baseColor = .init(tint: .white, texture: .init(tex))
        } else {
            mat.baseColor = .init(tint: UIColor(red: 0.93, green: 0.90, blue: 0.83, alpha: 1))
        }
        mat.roughness = .init(floatLiteral: 0.92)
        mat.metallic = .init(floatLiteral: 0.0)
        cachedPageBlockMaterial = mat
        return mat
    }

    static func brassBookendMaterial() -> PhysicallyBasedMaterial {
        if let hit = cachedBrassMaterial { return hit }
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: UIColor(red: 0.78, green: 0.65, blue: 0.40, alpha: 1))
        mat.metallic = .init(floatLiteral: 0.86)
        mat.roughness = .init(floatLiteral: 0.30)
        cachedBrassMaterial = mat
        return mat
    }

    static func silkRibbonMaterial(dark: Bool) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: dark
            ? UIColor(red: 0.56, green: 0.19, blue: 0.17, alpha: 1) // Warm burgundy silk
            : UIColor(red: 0.18, green: 0.25, blue: 0.44, alpha: 1) // Deep indigo silk (matches 北极星图 1)
        )
        if let clothNormal = clothNormalTexture() {
            mat.normal = .init(texture: .init(clothNormal))
        }
        mat.roughness = .init(floatLiteral: 0.44)
        mat.metallic = .init(floatLiteral: 0.06)
        mat.sheen = .init(tint: UIColor(white: 0.85, alpha: 1))
        return mat
    }

    // MARK: - Procedural Noise & Bitmap Builders

    @inline(__always)
    private static func hash2(_ ix: Int, _ iy: Int, _ seed: Int) -> Double {
        var n = ix &* 374761393 &+ iy &* 668265263 &+ seed &* 1442695041
        n = (n ^ (n >> 13)) &* 1274126177
        let u = UInt32(bitPattern: Int32(truncatingIfNeeded: n ^ (n >> 16)))
        return Double(u) / 4294967295.0
    }

    private static func valueNoise(_ x: Double, _ y: Double, periodX: Int, periodY: Int, seed: Int) -> Double {
        let xi = Int(floor(x))
        let yi = Int(floor(y))
        let fx = x - Double(xi)
        let fy = y - Double(yi)
        let ux = fx * fx * (3 - 2 * fx)
        let uy = fy * fy * (3 - 2 * fy)

        let x0 = ((xi % periodX) + periodX) % periodX
        let x1 = (x0 + 1) % periodX
        let y0 = ((yi % periodY) + periodY) % periodY
        let y1 = (y0 + 1) % periodY

        let a = hash2(x0, y0, seed)
        let b = hash2(x1, y0, seed)
        let c = hash2(x0, y1, seed)
        let d = hash2(x1, y1, seed)
        return a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy
    }

    private static func seamlessFBM(_ u: Double, _ v: Double, freqX: Int, freqY: Int, seed: Int) -> Double {
        let n1 = valueNoise(u * Double(freqX), v * Double(freqY), periodX: freqX, periodY: freqY, seed: seed)
        let n2 = valueNoise(u * Double(freqX * 2), v * Double(freqY * 2), periodX: freqX * 2, periodY: freqY * 2, seed: seed + 17)
        let n3 = valueNoise(u * Double(freqX * 4), v * Double(freqY * 4), periodX: freqX * 4, periodY: freqY * 4, seed: seed + 41)
        return n1 * 0.56 + n2 * 0.30 + n3 * 0.14
    }

    /// Generates tileable natural European White Oak (light) or Warm Satin Walnut (dark)
    /// Albedo + Tangent-Space Normal + Roughness maps.
    private static func makeWoodMaps(size: Int, dark: Bool) -> (CGImage?, CGImage?, CGImage?) {
        var heights = [Double](repeating: 0, count: size * size)
        var albedoBytes = [UInt8](repeating: 255, count: size * size * 4)
        var roughBytes = [UInt8](repeating: 255, count: size * size * 4)

        // Honey white oak vs rich warm satin walnut
        let darkR = dark ? 64.0 : 148.0
        let darkG = dark ? 44.0 : 114.0
        let darkB = dark ? 30.0 : 79.0
        let lightR = dark ? 114.0 : 210.0
        let lightG = dark ? 82.0 : 178.0
        let lightB = dark ? 58.0 : 138.0

        for y in 0..<size {
            let v = Double(y) / Double(size)
            for x in 0..<size {
                let u = Double(x) / Double(size)

                // Longitudinal oak grain along X, organic warped cathedral rings along Y
                let warp = seamlessFBM(u, v, freqX: 2, freqY: 6, seed: 11) * 2.6
                let ringPhase = (v * 14.0 + warp) * .pi * 2.0
                let rings = 0.5 + 0.5 * sin(ringPhase)
                let sharpenedRings = pow(rings, 0.72)

                let fineFibers = seamlessFBM(u, v, freqX: 6, freqY: 48, seed: 29)
                let microPores = valueNoise(u * 24.0, v * 128.0, periodX: 24, periodY: 128, seed: 67)
                let poreDip = microPores < 0.16 ? -0.22 * (0.16 - microPores) / 0.16 : 0.0
                let rayGlow = seamlessFBM(u, v, freqX: 4, freqY: 4, seed: 91) * 0.10

                let h = min(1.0, max(0.0, sharpenedRings * 0.52 + fineFibers * 0.42 + rayGlow + poreDip))
                heights[y * size + x] = h

                let r = darkR + (lightR - darkR) * h
                let g = darkG + (lightG - darkG) * h
                let b = darkB + (lightB - darkB) * h

                let idx = (y * size + x) * 4
                albedoBytes[idx] = UInt8(min(255, max(0, r)))
                albedoBytes[idx + 1] = UInt8(min(255, max(0, g)))
                albedoBytes[idx + 2] = UInt8(min(255, max(0, b)))
                albedoBytes[idx + 3] = 255

                // Satin lacquer: flatter grain is smoother (~0.52), recessed pores rougher (~0.78)
                let roughVal = min(0.84, max(0.46, (dark ? 0.50 : 0.54) + (1.0 - h) * 0.24 - poreDip * 0.6))
                let rv = UInt8(min(255, max(0, roughVal * 255.0)))
                roughBytes[idx] = rv
                roughBytes[idx + 1] = rv
                roughBytes[idx + 2] = rv
                roughBytes[idx + 3] = 255
            }
        }

        // Compute tangent-space normal map from height field
        var normalBytes = [UInt8](repeating: 255, count: size * size * 4)
        let bumpStrength = 1.65
        for y in 0..<size {
            let yUp = (y - 1 + size) % size
            let yDn = (y + 1) % size
            for x in 0..<size {
                let xL = (x - 1 + size) % size
                let xR = (x + 1) % size
                let dx = (heights[y * size + xR] - heights[y * size + xL]) * bumpStrength
                let dy = (heights[yDn * size + x] - heights[yUp * size + x]) * bumpStrength
                let nx = -dx
                let ny = -dy
                let nz = 1.0
                let invLen = 1.0 / sqrt(nx * nx + ny * ny + nz * nz)
                let idx = (y * size + x) * 4
                normalBytes[idx] = UInt8(min(255, max(0, (nx * invLen * 0.5 + 0.5) * 255.0)))
                normalBytes[idx + 1] = UInt8(min(255, max(0, (ny * invLen * 0.5 + 0.5) * 255.0)))
                normalBytes[idx + 2] = UInt8(min(255, max(0, (nz * invLen * 0.5 + 0.5) * 255.0)))
                normalBytes[idx + 3] = 255
            }
        }

        return (
            makeCGImage(bytes: albedoBytes, width: size, height: size),
            makeCGImage(bytes: normalBytes, width: size, height: size),
            makeCGImage(bytes: roughBytes, width: size, height: size)
        )
    }

    /// Baked soft ambient occlusion map for the recessed shelf backboard (deep top plank
    /// shadow + gentle left/right/bottom corner occlusion — key to photographic depth).
    private static func makeShelfCavityAOMap(size: Int, dark: Bool) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            let v = Double(y) / Double(size - 1) // 0 = top, 1 = bottom
            let topPenumbra = 0.28 + 0.72 * pow(min(1.0, v / 0.36), 0.75)
            let bottomShadow = 0.74 + 0.26 * pow(min(1.0, (1.0 - v) / 0.16), 0.8)
            for x in 0..<size {
                let u = Double(x) / Double(size - 1)
                let edgeDist = min(u, 1.0 - u)
                let sideAO = 0.52 + 0.48 * pow(min(1.0, edgeDist / 0.14), 0.75)
                let combined = topPenumbra * bottomShadow * sideAO * (dark ? 0.85 : 0.96)
                let c = UInt8(min(255, max(0, combined * 255.0)))
                let idx = (y * size + x) * 4
                bytes[idx] = c; bytes[idx + 1] = c; bytes[idx + 2] = c; bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: size, height: size)
    }

    /// Baked soft ambient occlusion for wooden shelf floors (darker toward back wall & sides,
    /// warm sunlit toward the front plank lip).
    private static func makeShelfFloorAOMap(size: Int, dark: Bool) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            let v = Double(y) / Double(size - 1) // 0 = back, 1 = front lip
            let depthAO = 0.58 + 0.42 * pow(v, 0.7)
            for x in 0..<size {
                let u = Double(x) / Double(size - 1)
                let edgeDist = min(u, 1.0 - u)
                let sideAO = 0.78 + 0.22 * min(1.0, edgeDist / 0.10)
                let val = depthAO * sideAO * (dark ? 0.90 : 1.0)
                let c = UInt8(min(255, max(0, val * 255.0)))
                let idx = (y * size + x) * 4
                bytes[idx] = c; bytes[idx + 1] = c; bytes[idx + 2] = c; bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: size, height: size)
    }

    /// Generates seamless archival paper or woven bookcloth micro-normal map.
    private static func makeMicroNormalMap(size: Int, wovenCloth: Bool) -> CGImage? {
        var heights = [Double](repeating: 0, count: size * size)
        for y in 0..<size {
            let v = Double(y) / Double(size)
            for x in 0..<size {
                let u = Double(x) / Double(size)
                if wovenCloth {
                    let warp = sin(u * .pi * 2.0 * 44.0) * 0.5 + 0.5
                    let weft = sin(v * .pi * 2.0 * 44.0) * 0.5 + 0.5
                    let weave = ((x + y) % 4 < 2) ? warp : weft
                    let organic = valueNoise(u * 24, v * 24, periodX: 24, periodY: 24, seed: 37)
                    heights[y * size + x] = weave * 0.65 + organic * 0.35
                } else {
                    let grain = valueNoise(u * 48, v * 48, periodX: 48, periodY: 48, seed: 83)
                    let fibers = valueNoise(u * 16, v * 32, periodX: 16, periodY: 32, seed: 19)
                    heights[y * size + x] = grain * 0.65 + fibers * 0.35
                }
            }
        }

        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        let strength = wovenCloth ? 1.15 : 0.65
        for y in 0..<size {
            let yUp = (y - 1 + size) % size
            let yDn = (y + 1) % size
            for x in 0..<size {
                let xL = (x - 1 + size) % size
                let xR = (x + 1) % size
                let dx = (heights[y * size + xR] - heights[y * size + xL]) * strength
                let dy = (heights[yDn * size + x] - heights[yUp * size + x]) * strength
                let inv = 1.0 / sqrt(dx * dx + dy * dy + 1.0)
                let idx = (y * size + x) * 4
                bytes[idx] = UInt8(min(255, max(0, (-dx * inv * 0.5 + 0.5) * 255.0)))
                bytes[idx + 1] = UInt8(min(255, max(0, (-dy * inv * 0.5 + 0.5) * 255.0)))
                bytes[idx + 2] = UInt8(min(255, max(0, (inv * 0.5 + 0.5) * 255.0)))
                bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: size, height: size)
    }

    /// Subtle stacked warm cream paper-sheet texture for 3D book top page-blocks.
    private static func makePageBlockAlbedo(size: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let sheetWave = sin(Double(x) * 1.45) * 0.5 + 0.5
                let noise = hash2(x, y / 4, 73)
                let shade = 0.89 + sheetWave * 0.06 + (noise - 0.5) * 0.04
                let idx = (y * size + x) * 4
                bytes[idx] = UInt8(min(255, max(0, 246.0 * shade)))
                bytes[idx + 1] = UInt8(min(255, max(0, 239.0 * shade)))
                bytes[idx + 2] = UInt8(min(255, max(0, 224.0 * shade)))
                bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: size, height: size)
    }

    /// Generates an equirectangular private-study lighting environment for RealityKit IBL.
    /// Light mode: sunlit warm afternoon study window upper-left + warm cream room bounce.
    /// Dark mode: intimate amber study lamp overhead + warm dark walnut room bounce.
    private static func makeStudyEquirectangularImage(width: Int, height: Int, dark: Bool) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            let v = Double(y) / Double(height - 1) // 0 = zenith, 1 = nadir
            let elev = (0.5 - v) * .pi // +pi/2 top, -pi/2 bottom
            for x in 0..<width {
                let u = Double(x) / Double(width - 1)
                let azim = (u - 0.5) * .pi * 2.0

                // Base studio sky-to-floor warm gradient
                var r: Double
                var g: Double
                var b: Double
                if dark {
                    let sky = max(0.0, sin(elev))
                    r = 46.0 + sky * 58.0
                    g = 34.0 + sky * 42.0
                    b = 24.0 + sky * 26.0
                } else {
                    let sky = max(0.0, sin(elev))
                    r = 165.0 + sky * 65.0
                    g = 152.0 + sky * 62.0
                    b = 132.0 + sky * 56.0
                }

                // Soft warm key window / study lamp highlight patch
                let targetAzim = dark ? 0.35 : -0.65
                let targetElev = dark ? 0.55 : 0.42
                let dA = azim - targetAzim
                let dE = elev - targetElev
                let spot = exp(-(dA * dA * 2.2 + dE * dE * 3.8))
                if dark {
                    r += spot * 185.0
                    g += spot * 138.0
                    b += spot * 86.0
                } else {
                    r += spot * 95.0
                    g += spot * 88.0
                    b += spot * 72.0
                }

                let idx = (y * width + x) * 4
                bytes[idx] = UInt8(min(255, max(0, r)))
                bytes[idx + 1] = UInt8(min(255, max(0, g)))
                bytes[idx + 2] = UInt8(min(255, max(0, b)))
                bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: width, height: sizeOrHeight(height))
    }

    private static func sizeOrHeight(_ h: Int) -> Int { h }

    private static func makeCGImage(bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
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
    }
}

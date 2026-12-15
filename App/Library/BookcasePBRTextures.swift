import CoreGraphics
import Foundation
import RealityKit
import UIKit

/// Procedural high-craft PBR material maps & true floating-point HDR study IBL
/// environments cached once in memory for the RealityKit 3D wooden bookcase.
/// Features 1024px crisp horizontal-grain oak/walnut planks, dedicated vertical-grain
/// cabinetry side stiles (zero stretching), refined cavity AO, tactile paper/cloth
/// micro-normals, and linear HDR sunlight / warm reading-lamp IBL.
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

    // MARK: - True HDR Study IBL Environment

    static func studyIBL(dark: Bool) async -> EnvironmentResource? {
        if dark, let hit = cachedDarkIBL { return hit }
        if !dark, let hit = cachedLightIBL { return hit }

        let cg = makeStudyHDREquirectangularImage(width: 256, height: 128, dark: dark)
        guard let cg else { return nil }
        let env = try? await EnvironmentResource(equirectangular: cg, withName: dark ? "study-hdr-dark" : "study-hdr-light")
        if let env {
            if dark { cachedDarkIBL = env } else { cachedLightIBL = env }
        }
        return env
    }

    // MARK: - Wood PBR Materials (Afternoon Warm Oak / Evening Satin Walnut)

    static func woodMaterials(dark: Bool) -> WoodMaterialSet {
        if dark, let hit = darkWoodSet { return hit }
        if !dark, let hit = lightWoodSet { return hit }

        // Crisp 1024x512 horizontal grain for planks & backboards + dedicated 256x1024 vertical grain for stiles
        let (hAlbedoCG, hNormalCG, hRoughCG) = makeWoodMaps(width: 1024, height: 512, verticalGrain: false, dark: dark)
        let (vAlbedoCG, vNormalCG, vRoughCG) = makeWoodMaps(width: 256, height: 1024, verticalGrain: true, dark: dark)
        let aoCG = makeShelfCavityAOMap(size: 256, dark: dark)
        let floorAOCG = makeShelfFloorAOMap(size: 256, dark: dark)

        let hAlbedoTex = hAlbedoCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
        let hNormalTex = hNormalCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .normal)) }
        let hRoughTex = hRoughCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }

        let vAlbedoTex = vAlbedoCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
        let vNormalTex = vNormalCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .normal)) }
        let vRoughTex = vRoughCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }

        let cavityAOTex = aoCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }
        let floorAOTex = floorAOCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }

        let fallbackTint = dark
            ? UIColor(red: 0.28, green: 0.20, blue: 0.14, alpha: 1)
            : UIColor(red: 0.77, green: 0.64, blue: 0.48, alpha: 1)

        // Horizontal shelf plank & crown
        var plank = PhysicallyBasedMaterial()
        if let hAlbedoTex {
            plank.baseColor = .init(tint: .white, texture: .init(hAlbedoTex))
        } else {
            plank.baseColor = .init(tint: fallbackTint)
        }
        if let hNormalTex { plank.normal = .init(texture: .init(hNormalTex)) }
        if let hRoughTex {
            plank.roughness = .init(texture: .init(hRoughTex))
        } else {
            plank.roughness = .init(floatLiteral: 0.50)
        }
        if let floorAOTex { plank.ambientOcclusion = .init(texture: .init(floorAOTex)) }
        plank.metallic = .init(floatLiteral: 0.0)
        plank.specular = .init(floatLiteral: 0.42)
        plank.clearcoat = .init(floatLiteral: 0.14)
        plank.clearcoatRoughness = .init(floatLiteral: 0.42)

        // Recessed backboard (lifted tint & balanced AO so warm light breathes cleanly)
        var backboard = PhysicallyBasedMaterial()
        let backTint = dark
            ? UIColor(red: 0.72, green: 0.68, blue: 0.64, alpha: 1)
            : UIColor(red: 0.93, green: 0.90, blue: 0.85, alpha: 1)
        if let hAlbedoTex {
            backboard.baseColor = .init(tint: backTint, texture: .init(hAlbedoTex))
        } else {
            backboard.baseColor = .init(tint: backTint)
        }
        if let hNormalTex { backboard.normal = .init(texture: .init(hNormalTex)) }
        backboard.roughness = .init(floatLiteral: 0.74)
        if let cavityAOTex { backboard.ambientOcclusion = .init(texture: .init(cavityAOTex)) }
        backboard.metallic = .init(floatLiteral: 0.0)

        // Upright carpentry vertical-grain side stiles (zero stretching!)
        var sideWall = PhysicallyBasedMaterial()
        let sideTint = dark
            ? UIColor(red: 0.92, green: 0.89, blue: 0.86, alpha: 1)
            : UIColor(red: 0.98, green: 0.96, blue: 0.93, alpha: 1)
        if let vAlbedoTex {
            sideWall.baseColor = .init(tint: sideTint, texture: .init(vAlbedoTex))
        } else {
            sideWall.baseColor = .init(tint: fallbackTint)
        }
        if let vNormalTex { sideWall.normal = .init(texture: .init(vNormalTex)) }
        if let vRoughTex { sideWall.roughness = .init(texture: .init(vRoughTex)) }
        sideWall.metallic = .init(floatLiteral: 0.0)
        sideWall.clearcoat = .init(floatLiteral: 0.14)
        sideWall.clearcoatRoughness = .init(floatLiteral: 0.42)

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
        if let cg = makePageBlockAlbedo(size: 256),
           let tex = try? TextureResource(image: cg, options: .init(semantic: .color)) {
            mat.baseColor = .init(tint: .white, texture: .init(tex))
        } else {
            mat.baseColor = .init(tint: UIColor(red: 0.95, green: 0.92, blue: 0.85, alpha: 1))
        }
        mat.roughness = .init(floatLiteral: 0.90)
        mat.metallic = .init(floatLiteral: 0.0)
        cachedPageBlockMaterial = mat
        return mat
    }

    static func brassBookendMaterial() -> PhysicallyBasedMaterial {
        if let hit = cachedBrassMaterial { return hit }
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: UIColor(red: 0.84, green: 0.70, blue: 0.44, alpha: 1))
        mat.metallic = .init(floatLiteral: 0.90)
        mat.roughness = .init(floatLiteral: 0.25)
        cachedBrassMaterial = mat
        return mat
    }

    static func silkRibbonMaterial(dark: Bool) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: dark
            ? UIColor(red: 0.62, green: 0.22, blue: 0.19, alpha: 1) // Warm burgundy silk
            : UIColor(red: 0.19, green: 0.27, blue: 0.48, alpha: 1) // Deep indigo silk
        )
        if let clothNormal = clothNormalTexture() {
            mat.normal = .init(texture: .init(clothNormal))
        }
        mat.roughness = .init(floatLiteral: 0.40)
        mat.metallic = .init(floatLiteral: 0.08)
        mat.sheen = .init(tint: UIColor(white: 0.90, alpha: 1))
        return mat
    }

    // MARK: - Procedural Noise & High-Resolution Bitmap Builders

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
        return n1 * 0.54 + n2 * 0.30 + n3 * 0.16
    }

    /// Generates razor-sharp seamless European White Oak (light) or Warm Satin Walnut (dark)
    /// Albedo + Tangent-Space Normal + Roughness maps with authentic grain direction.
    private static func makeWoodMaps(
        width: Int,
        height: Int,
        verticalGrain: Bool,
        dark: Bool
    ) -> (CGImage?, CGImage?, CGImage?) {
        var heights = [Double](repeating: 0, count: width * height)
        var albedoBytes = [UInt8](repeating: 255, count: width * height * 4)
        var roughBytes = [UInt8](repeating: 255, count: width * height * 4)

        // Brighter, warmer honey white-oak in light mode; rich warm satin walnut in dark mode
        let darkR = dark ? 76.0 : 162.0
        let darkG = dark ? 52.0 : 128.0
        let darkB = dark ? 35.0 : 90.0
        let lightR = dark ? 132.0 : 224.0
        let lightG = dark ? 96.0 : 193.0
        let lightB = dark ? 68.0 : 152.0

        for y in 0..<height {
            let vRaw = Double(y) / Double(height)
            for x in 0..<width {
                let uRaw = Double(x) / Double(width)
                let along = verticalGrain ? vRaw : uRaw
                let across = verticalGrain ? uRaw : vRaw

                // Crisp high-frequency oak grain + subtle warped growth rings + fine wood pores
                let warp = seamlessFBM(along, across, freqX: 2, freqY: 8, seed: verticalGrain ? 19 : 11) * 2.4
                let ringPhase = (across * 18.0 + warp) * .pi * 2.0
                let rings = 0.5 + 0.5 * sin(ringPhase)
                let sharpenedRings = pow(rings, 0.70)

                let fineFibers = seamlessFBM(along, across, freqX: 8, freqY: 72, seed: 29)
                let crispStrands = valueNoise(along * 16.0, across * 192.0, periodX: 16, periodY: 192, seed: 53)
                let microPores = valueNoise(along * 32.0, across * 160.0, periodX: 32, periodY: 160, seed: 67)
                let poreDip = microPores < 0.15 ? -0.26 * (0.15 - microPores) / 0.15 : 0.0
                let rayGlow = seamlessFBM(along, across, freqX: 4, freqY: 6, seed: 91) * 0.09

                let h = min(1.0, max(0.0, sharpenedRings * 0.44 + fineFibers * 0.34 + crispStrands * 0.22 + rayGlow + poreDip))
                heights[y * width + x] = h

                let r = darkR + (lightR - darkR) * h
                let g = darkG + (lightG - darkG) * h
                let b = darkB + (lightB - darkB) * h

                let idx = (y * width + x) * 4
                albedoBytes[idx] = UInt8(min(255, max(0, r)))
                albedoBytes[idx + 1] = UInt8(min(255, max(0, g)))
                albedoBytes[idx + 2] = UInt8(min(255, max(0, b)))
                albedoBytes[idx + 3] = 255

                let roughVal = min(0.80, max(0.42, (dark ? 0.46 : 0.48) + (1.0 - h) * 0.24 - poreDip * 0.6))
                let rv = UInt8(min(255, max(0, roughVal * 255.0)))
                roughBytes[idx] = rv
                roughBytes[idx + 1] = rv
                roughBytes[idx + 2] = rv
                roughBytes[idx + 3] = 255
            }
        }

        // Sharp tangent-space normal map so directional window light grazes real wood fibers
        var normalBytes = [UInt8](repeating: 255, count: width * height * 4)
        let bumpStrength = 2.35
        for y in 0..<height {
            let yUp = (y - 1 + height) % height
            let yDn = (y + 1) % height
            for x in 0..<width {
                let xL = (x - 1 + width) % width
                let xR = (x + 1) % width
                let dx = (heights[y * width + xR] - heights[y * width + xL]) * bumpStrength
                let dy = (heights[yDn * width + x] - heights[yUp * width + x]) * bumpStrength
                let invLen = 1.0 / sqrt(dx * dx + dy * dy + 1.0)
                let idx = (y * width + x) * 4
                normalBytes[idx] = UInt8(min(255, max(0, (-dx * invLen * 0.5 + 0.5) * 255.0)))
                normalBytes[idx + 1] = UInt8(min(255, max(0, (-dy * invLen * 0.5 + 0.5) * 255.0)))
                normalBytes[idx + 2] = UInt8(min(255, max(0, (invLen * 0.5 + 0.5) * 255.0)))
                normalBytes[idx + 3] = 255
            }
        }

        return (
            makeCGImage(bytes: albedoBytes, width: width, height: height),
            makeCGImage(bytes: normalBytes, width: width, height: height),
            makeCGImage(bytes: roughBytes, width: width, height: height)
        )
    }

    /// Balanced shelf-cavity AO: rich depth without double-darkening the warm wood back wall.
    private static func makeShelfCavityAOMap(size: Int, dark: Bool) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            let v = Double(y) / Double(size - 1)
            let topFloor = dark ? 0.42 : 0.54
            let topPenumbra = topFloor + (1.0 - topFloor) * pow(min(1.0, v / 0.30), 0.72)
            let bottomShadow = 0.84 + 0.16 * pow(min(1.0, (1.0 - v) / 0.14), 0.8)
            for x in 0..<size {
                let u = Double(x) / Double(size - 1)
                let edgeDist = min(u, 1.0 - u)
                let sideAO = 0.70 + 0.30 * pow(min(1.0, edgeDist / 0.12), 0.75)
                let combined = topPenumbra * bottomShadow * sideAO
                let c = UInt8(min(255, max(0, combined * 255.0)))
                let idx = (y * size + x) * 4
                bytes[idx] = c; bytes[idx + 1] = c; bytes[idx + 2] = c; bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: size, height: size)
    }

    private static func makeShelfFloorAOMap(size: Int, dark: Bool) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            let v = Double(y) / Double(size - 1)
            let depthAO = 0.70 + 0.30 * pow(v, 0.65)
            for x in 0..<size {
                let u = Double(x) / Double(size - 1)
                let edgeDist = min(u, 1.0 - u)
                let sideAO = 0.85 + 0.15 * min(1.0, edgeDist / 0.08)
                let val = depthAO * sideAO * (dark ? 0.94 : 1.0)
                let c = UInt8(min(255, max(0, val * 255.0)))
                let idx = (y * size + x) * 4
                bytes[idx] = c; bytes[idx + 1] = c; bytes[idx + 2] = c; bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: size, height: size)
    }

    private static func makeMicroNormalMap(size: Int, wovenCloth: Bool) -> CGImage? {
        var heights = [Double](repeating: 0, count: size * size)
        for y in 0..<size {
            let v = Double(y) / Double(size)
            for x in 0..<size {
                let u = Double(x) / Double(size)
                if wovenCloth {
                    let warp = sin(u * .pi * 2.0 * 52.0) * 0.5 + 0.5
                    let weft = sin(v * .pi * 2.0 * 52.0) * 0.5 + 0.5
                    let weave = ((x + y) % 4 < 2) ? warp : weft
                    let organic = valueNoise(u * 28, v * 28, periodX: 28, periodY: 28, seed: 37)
                    heights[y * size + x] = weave * 0.65 + organic * 0.35
                } else {
                    let grain = valueNoise(u * 56, v * 56, periodX: 56, periodY: 56, seed: 83)
                    let fibers = valueNoise(u * 20, v * 40, periodX: 20, periodY: 40, seed: 19)
                    heights[y * size + x] = grain * 0.65 + fibers * 0.35
                }
            }
        }

        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        let strength = wovenCloth ? 1.25 : 0.70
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

    private static func makePageBlockAlbedo(size: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let sheetWave = sin(Double(x) * 1.9) * 0.5 + 0.5
                let noise = hash2(x, y / 3, 73)
                let shade = 0.89 + sheetWave * 0.07 + (noise - 0.5) * 0.04
                let idx = (y * size + x) * 4
                bytes[idx] = UInt8(min(255, max(0, 248.0 * shade)))
                bytes[idx + 1] = UInt8(min(255, max(0, 241.0 * shade)))
                bytes[idx + 2] = UInt8(min(255, max(0, 226.0 * shade)))
                bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: size, height: size)
    }

    /// Generates a true 32-bit floating-point linear HDR equirectangular IBL image
    /// (`extendedLinearSRGB`) so sunlit study windows & reading lamps radiate > 1.0
    /// luminance, producing genuine airy wood light & gleaming brushed-brass highlights.
    private static func makeStudyHDREquirectangularImage(width: Int, height: Int, dark: Bool) -> CGImage? {
        var floats = [Float](repeating: 1.0, count: width * height * 4)

        for y in 0..<height {
            let v = Float(y) / Float(height - 1)
            let elev = (0.5 - v) * .pi // +pi/2 zenith, -pi/2 nadir
            for x in 0..<width {
                let u = Float(x) / Float(width - 1)
                let azim = (u - 0.5) * .pi * 2.0

                let sky = max(Float(0), sin(elev))
                let bounce = max(Float(0), -sin(elev))
                var r: Float
                var g: Float
                var b: Float

                if dark {
                    // Cozy evening walnut study room ambient
                    r = 0.20 + sky * 0.24 + bounce * 0.08
                    g = 0.14 + sky * 0.17 + bounce * 0.05
                    b = 0.09 + sky * 0.10 + bounce * 0.03

                    // Luminous warm amber reading-lamp bulb in upper-right-front
                    let dA = azim - 0.42
                    let dE = elev - 0.52
                    let lamp = exp(-(dA * dA * 2.6 + dE * dE * 3.8))
                    r += lamp * 5.2
                    g += lamp * 3.5
                    b += lamp * 1.8

                    // Secondary soft warm fill from front-left room bounce
                    let dA2 = azim + 0.75
                    let fill = exp(-(dA2 * dA2 * 1.4 + elev * elev * 2.0))
                    r += fill * 0.55
                    g += fill * 0.40
                    b += fill * 0.25
                } else {
                    // Airy warm sunlit afternoon study ambient
                    r = 0.78 + sky * 0.55 + bounce * 0.28
                    g = 0.72 + sky * 0.50 + bounce * 0.22
                    b = 0.62 + sky * 0.44 + bounce * 0.16

                    // Luminous sunlit window panel in upper-left-front (true HDR radiance!)
                    let dA = azim + 0.62
                    let dE = elev - 0.36
                    let window = exp(-(dA * dA * 1.9 + dE * dE * 3.0))
                    r += window * 4.6
                    g += window * 4.1
                    b += window * 3.2

                    // Warm cream studio fill wall opposite the window
                    let dA2 = azim - 0.70
                    let fill = exp(-(dA2 * dA2 * 1.5 + elev * elev * 1.8))
                    r += fill * 0.95
                    g += fill * 0.86
                    b += fill * 0.72
                }

                let idx = (y * width + x) * 4
                floats[idx] = r
                floats[idx + 1] = g
                floats[idx + 2] = b
                floats[idx + 3] = 1.0
            }
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.noneSkipLast.rawValue
                | CGBitmapInfo.floatComponents.rawValue
                | CGImageByteOrderInfo.order32Little.rawValue
        )
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 32,
            bitsPerPixel: 128,
            bytesPerRow: width * 16,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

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

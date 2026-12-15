import CoreGraphics
import Foundation
import RealityKit
import UIKit

/// Procedural high-craft PBR material maps & warm 2700K study HDR IBL environments
/// for the RealityKit 3D wooden bookcase.
///
/// All wood surfaces (horizontal planks, vertical side stiles, and vertical recessed
/// backboards) sample the EXACT SAME physical-millimeter mahogany grain field
/// (`tileMeters = 0.24 m`) so grain width, pore sharpness, and color tone match 1:1
/// across every corner and seam with zero UV stretching or blur.
@MainActor
enum BookcasePBRTextures {
    /// Physical real-world size (in meters) covered by one `[0, 1]` seamless wood tile.
    static let woodTileMeters: Float = 0.24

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

    // MARK: - Warm 2700K Library HDR IBL Environment

    static func studyIBL(dark: Bool) async -> EnvironmentResource? {
        if dark, let hit = cachedDarkIBL { return hit }
        if !dark, let hit = cachedLightIBL { return hit }

        let cg = makeStudyHDREquirectangularImage(width: 256, height: 128, dark: dark)
        guard let cg else { return nil }
        let env = try? await EnvironmentResource(
            equirectangular: cg,
            withName: dark ? "mahogany-study-hdr-dark" : "mahogany-study-hdr-light"
        )
        if let env {
            if dark { cachedDarkIBL = env } else { cachedLightIBL = env }
        }
        return env
    }

    // MARK: - Unified Physical-Scale Matte Mahogany PBR Materials

    static func woodMaterials(dark: Bool) -> WoodMaterialSet {
        if dark, let hit = darkWoodSet { return hit }
        if !dark, let hit = lightWoodSet { return hit }

        let tileM = Double(woodTileMeters) // 0.24 m × 0.24 m seamless square tile

        // 1. Horizontal seamless mahogany tile (1024×1024 covering 0.24m × 0.24m) for planks & crown
        let (hAlbedoCG, hNormalCG, hRoughCG) = makeMetricWoodMaps(
            pixelWidth: 1024,
            pixelHeight: 1024,
            physicalWidthMeters: tileM,
            physicalHeightMeters: tileM,
            verticalGrain: false,
            dark: dark
        )

        // 2. Vertical seamless mahogany tile (1024×1024 covering 0.24m × 0.24m) for left/right side stiles
        let (vAlbedoCG, vNormalCG, vRoughCG) = makeMetricWoodMaps(
            pixelWidth: 1024,
            pixelHeight: 1024,
            physicalWidthMeters: tileM,
            physicalHeightMeters: tileM,
            verticalGrain: true,
            dark: dark
        )

        // 3. Dedicated Retina-crisp vertical backboard panel (1024×600 covering exact 0.366m × 0.214m)
        //    sampled from the IDENTICAL millimeter mahogany grain field so backboard grain matches
        //    left/right inner side walls 1:1 in sharpness, width, and color — while keeping clean non-tiled AO!
        let (bAlbedoCG, bNormalCG, bRoughCG) = makeMetricWoodMaps(
            pixelWidth: 1024,
            pixelHeight: 600,
            physicalWidthMeters: 0.366,
            physicalHeightMeters: 0.214,
            verticalGrain: true,
            dark: dark
        )

        let aoCG = makeShelfCavityAOMap(size: 256, dark: dark)

        let hAlbedoTex = hAlbedoCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
        let hNormalTex = hNormalCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .normal)) }
        let hRoughTex = hRoughCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }

        let vAlbedoTex = vAlbedoCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
        let vNormalTex = vNormalCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .normal)) }
        let vRoughTex = vRoughCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }

        let bAlbedoTex = bAlbedoCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
        let bNormalTex = bNormalCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .normal)) }
        let bRoughTex = bRoughCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }

        let cavityAOTex = aoCG.flatMap { try? TextureResource(image: $0, options: .init(semantic: .raw)) }

        let fallbackTint = dark
            ? UIColor(red: 0.20, green: 0.09, blue: 0.07, alpha: 1)
            : UIColor(red: 0.30, green: 0.14, blue: 0.10, alpha: 1)

        // Horizontal shelf plank & crown (world-space UVs tile seamlessly at 0.24m/tile)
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
            plank.roughness = .init(floatLiteral: 0.82)
        }
        plank.metallic = .init(floatLiteral: 0.0)
        plank.specular = .init(floatLiteral: 0.18)

        // Recessed vertical backboard: exact 1:1 millimeter grain match with side walls + non-tiled cavity AO
        var backboard = PhysicallyBasedMaterial()
        if let bAlbedoTex {
            backboard.baseColor = .init(tint: .white, texture: .init(bAlbedoTex))
        } else {
            backboard.baseColor = .init(tint: fallbackTint)
        }
        if let bNormalTex { backboard.normal = .init(texture: .init(bNormalTex)) }
        if let bRoughTex {
            backboard.roughness = .init(texture: .init(bRoughTex))
        } else {
            backboard.roughness = .init(floatLiteral: 0.84)
        }
        if let cavityAOTex { backboard.ambientOcclusion = .init(texture: .init(cavityAOTex)) }
        backboard.metallic = .init(floatLiteral: 0.0)
        backboard.specular = .init(floatLiteral: 0.16)

        // Continuous vertical side stiles (world-space UVs tile seamlessly at 0.24m/tile — zero squash/stretch!)
        var sideWall = PhysicallyBasedMaterial()
        if let vAlbedoTex {
            sideWall.baseColor = .init(tint: .white, texture: .init(vAlbedoTex))
        } else {
            sideWall.baseColor = .init(tint: fallbackTint)
        }
        if let vNormalTex { sideWall.normal = .init(texture: .init(vNormalTex)) }
        if let vRoughTex {
            sideWall.roughness = .init(texture: .init(vRoughTex))
        } else {
            sideWall.roughness = .init(floatLiteral: 0.82)
        }
        sideWall.metallic = .init(floatLiteral: 0.0)
        sideWall.specular = .init(floatLiteral: 0.18)

        let set = WoodMaterialSet(plank: plank, backboard: backboard, sideWall: sideWall)
        if dark { darkWoodSet = set } else { lightWoodSet = set }
        return set
    }

    // MARK: - Bookcloth / Paper Micro-Normals, Cream Page-Block & Antique Brass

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
            mat.baseColor = .init(tint: UIColor(red: 0.94, green: 0.91, blue: 0.84, alpha: 1))
        }
        mat.roughness = .init(floatLiteral: 0.92)
        mat.metallic = .init(floatLiteral: 0.0)
        cachedPageBlockMaterial = mat
        return mat
    }

    static func brassBookendMaterial() -> PhysicallyBasedMaterial {
        if let hit = cachedBrassMaterial { return hit }
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: UIColor(red: 0.68, green: 0.54, blue: 0.30, alpha: 1))
        mat.metallic = .init(floatLiteral: 0.85)
        mat.roughness = .init(floatLiteral: 0.34)
        cachedBrassMaterial = mat
        return mat
    }

    static func silkRibbonMaterial(dark: Bool) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: dark
            ? UIColor(red: 0.24, green: 0.33, blue: 0.54, alpha: 1)
            : UIColor(red: 0.16, green: 0.25, blue: 0.48, alpha: 1)
        )
        if let clothNormal = clothNormalTexture() {
            mat.normal = .init(texture: .init(clothNormal))
        }
        mat.roughness = .init(floatLiteral: 0.48)
        mat.metallic = .init(floatLiteral: 0.04)
        mat.sheen = .init(tint: UIColor(white: 0.80, alpha: 1))
        return mat
    }

    // MARK: - Physical-Metric Mahogany Noise Field (100% Scale-Matched Across All Surfaces)

    @inline(__always)
    private static func hash2(_ ix: Int, _ iy: Int, _ seed: Int) -> Double {
        var n = ix &* 374761393 &+ iy &* 668265263 &+ seed &* 1442695041
        n = (n ^ (n >> 13)) &* 1274126177
        let u = UInt32(bitPattern: Int32(truncatingIfNeeded: n ^ (n >> 16)))
        return Double(u) / 4294967295.0
    }

    private static func periodicNoise(_ x: Double, _ y: Double, periodX: Int, periodY: Int, seed: Int) -> Double {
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

    private static func periodicFBM(_ u: Double, _ v: Double, freqX: Int, freqY: Int, seed: Int) -> Double {
        let n1 = periodicNoise(u * Double(freqX), v * Double(freqY), periodX: freqX, periodY: freqY, seed: seed)
        let n2 = periodicNoise(u * Double(freqX * 2), v * Double(freqY * 2), periodX: freqX * 2, periodY: freqY * 2, seed: seed + 17)
        let n3 = periodicNoise(u * Double(freqX * 4), v * Double(freqY * 4), periodX: freqX * 4, periodY: freqY * 4, seed: seed + 41)
        return n1 * 0.54 + n2 * 0.30 + n3 * 0.16
    }

    /// Evaluates the exact same real-world millimeter mahogany grain height for ANY surface
    /// (planks, side stiles, or backboard), periodic every `woodTileMeters` (`0.24 m`).
    @inline(__always)
    private static func sampleMahoganyHeight(alongMeters: Double, acrossMeters: Double) -> Double {
        let tile = Double(woodTileMeters)
        let ua = alongMeters / tile
        let uc = acrossMeters / tile

        // Flowing hardwood cathedral grain (~10 growth rings per 24 cm = ~2.4 cm ring band)
        let warp = periodicFBM(ua, uc, freqX: 2, freqY: 6, seed: 11) * 1.9
        let ringPhase = (uc * 10.0 + warp) * .pi * 2.0
        let rings = 0.5 + 0.5 * sin(ringPhase)
        let softRings = pow(rings, 0.82)

        // Crisp high-frequency hardwood fibers & open mahogany pores (real millimeter scale!)
        let fineFibers = periodicFBM(ua, uc, freqX: 6, freqY: 44, seed: 29)
        let crispStrands = periodicNoise(ua * 14.0, uc * 140.0, periodX: 14, periodY: 140, seed: 53)
        let openPores = periodicNoise(ua * 22.0, uc * 132.0, periodX: 22, periodY: 132, seed: 67)
        let poreDip = openPores < 0.17 ? -0.32 * (0.17 - openPores) / 0.17 : 0.0
        let boardTone = periodicFBM(ua, uc, freqX: 2, freqY: 4, seed: 91) * 0.14

        return min(1.0, max(0.0, softRings * 0.38 + fineFibers * 0.34 + crispStrands * 0.22 + boardTone + poreDip))
    }

    /// Generates physical-metric Albedo + Normal + Roughness maps covering exact real-world
    /// dimensions `(physicalWidthMeters × physicalHeightMeters)`.
    private static func makeMetricWoodMaps(
        pixelWidth: Int,
        pixelHeight: Int,
        physicalWidthMeters: Double,
        physicalHeightMeters: Double,
        verticalGrain: Bool,
        dark: Bool
    ) -> (CGImage?, CGImage?, CGImage?) {
        var heights = [Double](repeating: 0, count: pixelWidth * pixelHeight)
        var albedoBytes = [UInt8](repeating: 255, count: pixelWidth * pixelHeight * 4)
        var roughBytes = [UInt8](repeating: 255, count: pixelWidth * pixelHeight * 4)

        let darkR = dark ? 26.0 : 38.0
        let darkG = dark ? 11.0 : 17.0
        let darkB = dark ? 8.0  : 12.0
        let lightR = dark ? 84.0 : 114.0
        let lightG = dark ? 39.0 : 56.0
        let lightB = dark ? 28.0 : 41.0

        for y in 0..<pixelHeight {
            let yM = (Double(y) / Double(pixelHeight)) * physicalHeightMeters
            for x in 0..<pixelWidth {
                let xM = (Double(x) / Double(pixelWidth)) * physicalWidthMeters
                let alongM = verticalGrain ? yM : xM
                let acrossM = verticalGrain ? xM : yM

                let h = sampleMahoganyHeight(alongMeters: alongM, acrossMeters: acrossM)
                heights[y * pixelWidth + x] = h

                let r = darkR + (lightR - darkR) * h
                let g = darkG + (lightG - darkG) * h
                let b = darkB + (lightB - darkB) * h

                let idx = (y * pixelWidth + x) * 4
                albedoBytes[idx] = UInt8(min(255, max(0, r)))
                albedoBytes[idx + 1] = UInt8(min(255, max(0, g)))
                albedoBytes[idx + 2] = UInt8(min(255, max(0, b)))
                albedoBytes[idx + 3] = 255

                // Open-pore matte oil finish (`0.76–0.92`, zero plastic sheen)
                let roughVal = min(0.93, max(0.76, 0.78 + (1.0 - h) * 0.14))
                let rv = UInt8(min(255, max(0, roughVal * 255.0)))
                roughBytes[idx] = rv
                roughBytes[idx + 1] = rv
                roughBytes[idx + 2] = rv
                roughBytes[idx + 3] = 255
            }
        }

        // Physical-derivative normal map (consistent slope strength regardless of pixel aspect!)
        var normalBytes = [UInt8](repeating: 255, count: pixelWidth * pixelHeight * 4)
        let dxScale = 2.4 * (physicalWidthMeters / Double(pixelWidth)) * 4000.0
        let dyScale = 2.4 * (physicalHeightMeters / Double(pixelHeight)) * 4000.0
        let safeScaleX = max(1.2, min(3.2, 2.4 / max(0.5, dxScale / 2.4)))
        let safeScaleY = max(1.2, min(3.2, 2.4 / max(0.5, dyScale / 2.4)))

        for y in 0..<pixelHeight {
            let yUp = max(0, y - 1)
            let yDn = min(pixelHeight - 1, y + 1)
            for x in 0..<pixelWidth {
                let xL = max(0, x - 1)
                let xR = min(pixelWidth - 1, x + 1)
                let dx = (heights[y * pixelWidth + xR] - heights[y * pixelWidth + xL]) * safeScaleX
                let dy = (heights[yDn * pixelWidth + x] - heights[yUp * pixelWidth + x]) * safeScaleY
                let invLen = 1.0 / sqrt(dx * dx + dy * dy + 1.0)
                let idx = (y * pixelWidth + x) * 4
                normalBytes[idx] = UInt8(min(255, max(0, (-dx * invLen * 0.5 + 0.5) * 255.0)))
                normalBytes[idx + 1] = UInt8(min(255, max(0, (-dy * invLen * 0.5 + 0.5) * 255.0)))
                normalBytes[idx + 2] = UInt8(min(255, max(0, (invLen * 0.5 + 0.5) * 255.0)))
                normalBytes[idx + 3] = 255
            }
        }

        return (
            makeCGImage(bytes: albedoBytes, width: pixelWidth, height: pixelHeight),
            makeCGImage(bytes: normalBytes, width: pixelWidth, height: pixelHeight),
            makeCGImage(bytes: roughBytes, width: pixelWidth, height: pixelHeight)
        )
    }

    private static func makeShelfCavityAOMap(size: Int, dark: Bool) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            let v = Double(y) / Double(size - 1)
            let topFloor = dark ? 0.36 : 0.44
            let topPenumbra = topFloor + (1.0 - topFloor) * pow(min(1.0, v / 0.32), 0.72)
            let bottomShadow = 0.80 + 0.20 * pow(min(1.0, (1.0 - v) / 0.14), 0.8)
            for x in 0..<size {
                let u = Double(x) / Double(size - 1)
                let edgeDist = min(u, 1.0 - u)
                let sideAO = 0.74 + 0.26 * pow(min(1.0, edgeDist / 0.12), 0.75)
                let combined = topPenumbra * bottomShadow * sideAO
                let c = UInt8(min(255, max(0, combined * 255.0)))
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
                    let organic = periodicNoise(u * 28, v * 28, periodX: 28, periodY: 28, seed: 37)
                    heights[y * size + x] = weave * 0.65 + organic * 0.35
                } else {
                    let grain = periodicNoise(u * 56, v * 56, periodX: 56, periodY: 56, seed: 83)
                    let fibers = periodicNoise(u * 20, v * 40, periodX: 20, periodY: 40, seed: 19)
                    heights[y * size + x] = grain * 0.65 + fibers * 0.35
                }
            }
        }

        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        let strength = wovenCloth ? 1.25 : 0.72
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
                bytes[idx] = UInt8(min(255, max(0, 246.0 * shade)))
                bytes[idx + 1] = UInt8(min(255, max(0, 239.0 * shade)))
                bytes[idx + 2] = UInt8(min(255, max(0, 224.0 * shade)))
                bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: size, height: size)
    }

    private static func makeStudyHDREquirectangularImage(width: Int, height: Int, dark: Bool) -> CGImage? {
        var floats = [Float](repeating: 1.0, count: width * height * 4)

        for y in 0..<height {
            let v = Float(y) / Float(height - 1)
            let elev = (0.5 - v) * .pi
            for x in 0..<width {
                let u = Float(x) / Float(width - 1)
                let azim = (u - 0.5) * .pi * 2.0

                let sky = max(Float(0), sin(elev))
                let bounce = max(Float(0), -sin(elev))
                var r: Float
                var g: Float
                var b: Float

                if dark {
                    r = 0.14 + sky * 0.18 + bounce * 0.05
                    g = 0.09 + sky * 0.12 + bounce * 0.03
                    b = 0.06 + sky * 0.08 + bounce * 0.02

                    let dA = azim - 0.36
                    let dE = elev - 0.48
                    let lamp = exp(-(dA * dA * 2.8 + dE * dE * 3.8))
                    r += lamp * 3.2
                    g += lamp * 2.1
                    b += lamp * 1.05
                } else {
                    r = 0.36 + sky * 0.34 + bounce * 0.14
                    g = 0.29 + sky * 0.28 + bounce * 0.10
                    b = 0.22 + sky * 0.21 + bounce * 0.07

                    let dA = azim + 0.55
                    let dE = elev - 0.38
                    let keyPatch = exp(-(dA * dA * 2.1 + dE * dE * 3.0))
                    r += keyPatch * 2.4
                    g += keyPatch * 2.0
                    b += keyPatch * 1.45

                    let dA2 = azim - 0.65
                    let warmFill = exp(-(dA2 * dA2 * 1.6 + elev * elev * 2.0))
                    r += warmFill * 0.48
                    g += warmFill * 0.38
                    b += warmFill * 0.28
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

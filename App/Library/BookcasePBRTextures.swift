import CoreGraphics
import Foundation
import RealityKit
import UIKit

/// Procedural high-craft PBR material maps & warm 2700K study HDR IBL environments
/// for the RealityKit 3D wooden bookcase.
/// Calibrated to authentic open-pore matte aged cherry / deep reddish-brown mahogany
/// (`#26120D` → `#4B241A` → `#6B3728`, zero plastic clearcoat, high matte roughness
/// `0.76–0.91`), with unified vertical mahogany grain shared seamlessly across the
/// side stiles and recessed backboard so there is zero material disconnect.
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

    // MARK: - Unified Deep Reddish-Brown Matte Mahogany PBR Materials

    static func woodMaterials(dark: Bool) -> WoodMaterialSet {
        if dark, let hit = darkWoodSet { return hit }
        if !dark, let hit = lightWoodSet { return hit }

        // Identical aged mahogany timber color & grain scale in horizontal (planks) and vertical (stiles + backboard)
        let (hAlbedoCG, hNormalCG, hRoughCG) = makeWoodMaps(width: 1024, height: 512, verticalGrain: false, dark: dark)
        let (vAlbedoCG, vNormalCG, vRoughCG) = makeWoodMaps(width: 512, height: 1024, verticalGrain: true, dark: dark)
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
            ? UIColor(red: 0.20, green: 0.09, blue: 0.07, alpha: 1)
            : UIColor(red: 0.30, green: 0.14, blue: 0.10, alpha: 1)

        // Horizontal shelf plank & crown: open-pore matte oil finish (ZERO clearcoat, low specular!)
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
        if let floorAOTex { plank.ambientOcclusion = .init(texture: .init(floorAOTex)) }
        plank.metallic = .init(floatLiteral: 0.0)
        plank.specular = .init(floatLiteral: 0.18)

        // Recessed backboard: EXACT SAME vertical mahogany wood & white tint as the side stiles
        // (zero material disconnect — depth comes naturally from recessed geometry & soft cavity AO!)
        var backboard = PhysicallyBasedMaterial()
        if let vAlbedoTex {
            backboard.baseColor = .init(tint: .white, texture: .init(vAlbedoTex))
        } else {
            backboard.baseColor = .init(tint: fallbackTint)
        }
        if let vNormalTex { backboard.normal = .init(texture: .init(vNormalTex)) }
        if let vRoughTex {
            backboard.roughness = .init(texture: .init(vRoughTex))
        } else {
            backboard.roughness = .init(floatLiteral: 0.86)
        }
        if let cavityAOTex { backboard.ambientOcclusion = .init(texture: .init(cavityAOTex)) }
        backboard.metallic = .init(floatLiteral: 0.0)
        backboard.specular = .init(floatLiteral: 0.15)

        // Upright continuous vertical mahogany side stiles: exact same timber & open-pore matte finish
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
        // Aged brushed antique bronze-brass harmonizing with dark mahogany
        mat.baseColor = .init(tint: UIColor(red: 0.68, green: 0.54, blue: 0.30, alpha: 1))
        mat.metallic = .init(floatLiteral: 0.85)
        mat.roughness = .init(floatLiteral: 0.34)
        cachedBrassMaterial = mat
        return mat
    }

    static func silkRibbonMaterial(dark: Bool) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: dark
            ? UIColor(red: 0.24, green: 0.33, blue: 0.54, alpha: 1) // Deep indigo silk pops warmly against mahogany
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

    // MARK: - Procedural Noise & Aged Mahogany Bitmap Builders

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

    /// Generates seamless open-pore matte aged cherry / deep reddish-brown mahogany
    /// (`#26120D` → `#4B241A` → `#6B3728` in Light; deeper smoked oxblood mahogany in Dark).
    /// High roughness (`0.76–0.91`) eliminates all plastic sheen while preserving rich wood grain.
    private static func makeWoodMaps(
        width: Int,
        height: Int,
        verticalGrain: Bool,
        dark: Bool
    ) -> (CGImage?, CGImage?, CGImage?) {
        var heights = [Double](repeating: 0, count: width * height)
        var albedoBytes = [UInt8](repeating: 255, count: width * height * 4)
        var roughBytes = [UInt8](repeating: 255, count: width * height * 4)

        // Deep reddish-brown mahogany / aged cherry heartwood (matching reference photo)
        let darkR = dark ? 26.0 : 38.0
        let darkG = dark ? 11.0 : 17.0
        let darkB = dark ? 8.0  : 12.0
        let lightR = dark ? 82.0 : 112.0
        let lightG = dark ? 38.0 : 55.0
        let lightB = dark ? 27.0 : 40.0

        for y in 0..<height {
            let vRaw = Double(y) / Double(height)
            for x in 0..<width {
                let uRaw = Double(x) / Double(width)
                let along = verticalGrain ? vRaw : uRaw
                let across = verticalGrain ? uRaw : vRaw

                // Organic flowing mahogany grain (subtle cathedral movement + fine open pores,
                // avoiding harsh high-contrast digital stripes)
                let warp = seamlessFBM(along, across, freqX: 2, freqY: 6, seed: 11) * 2.1
                let ringPhase = (across * 12.0 + warp) * .pi * 2.0
                let rings = 0.5 + 0.5 * sin(ringPhase)
                let softRings = pow(rings, 0.85)

                let fineFibers = seamlessFBM(along, across, freqX: 8, freqY: 64, seed: 29)
                let microStrands = valueNoise(along * 18.0, across * 180.0, periodX: 18, periodY: 180, seed: 53)
                let openPores = valueNoise(along * 28.0, across * 160.0, periodX: 28, periodY: 160, seed: 67)
                let poreDip = openPores < 0.16 ? -0.28 * (0.16 - openPores) / 0.16 : 0.0
                let boardTone = seamlessFBM(along, across, freqX: 2, freqY: 4, seed: 91) * 0.14

                let h = min(1.0, max(0.0, softRings * 0.36 + fineFibers * 0.36 + microStrands * 0.20 + boardTone + poreDip))
                heights[y * width + x] = h

                let r = darkR + (lightR - darkR) * h
                let g = darkG + (lightG - darkG) * h
                let b = darkB + (lightB - darkB) * h

                let idx = (y * width + x) * 4
                albedoBytes[idx] = UInt8(min(255, max(0, r)))
                albedoBytes[idx + 1] = UInt8(min(255, max(0, g)))
                albedoBytes[idx + 2] = UInt8(min(255, max(0, b)))
                albedoBytes[idx + 3] = 255

                // Open-pore matte oil/wax finish: velvety 0.76–0.92 roughness (ZERO plastic glare!)
                let roughVal = min(0.94, max(0.76, 0.78 + (1.0 - h) * 0.12 - poreDip * 0.25))
                let rv = UInt8(min(255, max(0, roughVal * 255.0)))
                roughBytes[idx] = rv
                roughBytes[idx + 1] = rv
                roughBytes[idx + 2] = rv
                roughBytes[idx + 3] = 255
            }
        }

        // Tactile open-pore normal map
        var normalBytes = [UInt8](repeating: 255, count: width * height * 4)
        let bumpStrength = 2.0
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

    /// Natural recessed shelf-cavity AO: subtle top plank shadow + gentle corner falloff.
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
                let sideAO = 0.72 + 0.28 * pow(min(1.0, edgeDist / 0.12), 0.75)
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
            let depthAO = 0.62 + 0.38 * pow(v, 0.65)
            for x in 0..<size {
                let u = Double(x) / Double(size - 1)
                let edgeDist = min(u, 1.0 - u)
                let sideAO = 0.82 + 0.18 * min(1.0, edgeDist / 0.08)
                let val = depthAO * sideAO * (dark ? 0.92 : 1.0)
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
        let strength = wovenCloth ? 1.25 : 0.72
        for y in 0..<size {
            let yUp = (y - 1 + size) % size
            let yDn = (y + 1) % size
            for x in 0..<size {
                let xL = (x - 1 + size) % size
                let xR = (x + 1) % size
                let dx = (heights[y * size + xR] - heights[y * size + xL]) * strength
                let dy = (heights[yDn * size + x] - heights[yUp * widthOrSize(size) + x]) * strength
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

    private static func widthOrSize(_ s: Int) -> Int { s }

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

    /// Generates a calibrated 2700K–3000K warm private-study HDR equirectangular IBL.
    /// Restrained radiance avoids washing dark mahogany into plastic grey while giving
    /// archival paper spines and aged brass warm, atmospheric studio light.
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
                    // Moody evening study ambient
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
                    // Warm 2700K–3000K architectural library ambient (Tsutaya-inspired)
                    r = 0.36 + sky * 0.34 + bounce * 0.14
                    g = 0.29 + sky * 0.28 + bounce * 0.10
                    b = 0.22 + sky * 0.21 + bounce * 0.07

                    // Soft warm reading-room window / overhead diffuser (no harsh white glare)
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

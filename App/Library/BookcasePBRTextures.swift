import CoreGraphics
import Foundation
import RealityKit
import UIKit

/// Real studio-scanned CC0 Poly Haven PBR mahogany wood & woven bookcloth linen
/// materials, paired with calibrated depth-recess AO maps that completely eliminate
/// grazing-angle Fresnel grey washout on inner shelf walls and plank undersides.
@MainActor
enum BookcasePBRTextures {
    /// Physical real-world size (in meters) covered by one `[0, 1]` wood texture tile.
    static let woodTileMeters: Float = 0.28

    struct WoodMaterialSet {
        let plankFront: PhysicallyBasedMaterial
        let shelfFloor: UnlitMaterial
        let plankUnderside: UnlitMaterial
        let backboard: PhysicallyBasedMaterial
        let sideStileFront: PhysicallyBasedMaterial
        let innerSideWallLeft: UnlitMaterial
        let innerSideWallRight: UnlitMaterial
    }

    private static var lightWoodSet: WoodMaterialSet?
    private static var darkWoodSet: WoodMaterialSet?
    private static var cachedLightIBL: EnvironmentResource?
    private static var cachedDarkIBL: EnvironmentResource?
    private static var cachedLinenGrainImage: UIImage?
    private static var cachedLinenNormal: TextureResource?
    private static var cachedPaperNormal: TextureResource?
    private static var cachedPageBlockMaterial: PhysicallyBasedMaterial?
    private static var cachedBrassMaterial: PhysicallyBasedMaterial?
    private static var cachedContactShadowMaterial: UnlitMaterial?

    // MARK: - Bundled CC0 Texture Loaders

    private static func loadBundleUIImage(_ name: String) -> UIImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: "jpg"),
           let data = try? Data(contentsOf: url),
           let image = UIImage(data: data) {
            return image
        }
        return nil
    }

    private static func loadBundleTexture(_ name: String, semantic: TextureResource.Semantic) -> TextureResource? {
        guard let cg = loadBundleUIImage(name)?.cgImage else { return nil }
        return try? TextureResource(image: cg, options: .init(semantic: semantic))
    }

    /// Real photographed neutral woven linen fabric tile for blending onto book spines.
    static func linenGrainImage() -> UIImage? {
        if let hit = cachedLinenGrainImage { return hit }
        let loaded = loadBundleUIImage("linen_grain_neutral")
        cachedLinenGrainImage = loaded
        return loaded
    }

    // MARK: - Warm 2700K Library HDR IBL Environment

    static func studyIBL(dark: Bool) async -> EnvironmentResource? {
        if dark, let hit = cachedDarkIBL { return hit }
        if !dark, let hit = cachedLightIBL { return hit }

        let cg = makeStudyHDREquirectangularImage(width: 256, height: 128, dark: dark)
        guard let cg else { return nil }
        let env = try? await EnvironmentResource(
            equirectangular: cg,
            withName: dark ? "real-mahogany-ibl-dark" : "real-mahogany-ibl-light"
        )
        if let env {
            if dark { cachedDarkIBL = env } else { cachedLightIBL = env }
        }
        return env
    }

    // MARK: - Real Photographed Matte Mahogany PBR Material Suite

    static func woodMaterials(dark: Bool) -> WoodMaterialSet {
        if dark, let hit = darkWoodSet { return hit }
        if !dark, let hit = lightWoodSet { return hit }

        let hAlbedoImg = loadBundleUIImage("mahogany_h_albedo")
        let vAlbedoImg = loadBundleUIImage("mahogany_v_albedo")
        let hNormalTex = loadBundleTexture("mahogany_h_normal", semantic: .normal)
        let vNormalTex = loadBundleTexture("mahogany_v_normal", semantic: .normal)
        let hRoughTex = loadBundleTexture("mahogany_h_rough", semantic: .raw)
        let vRoughTex = loadBundleTexture("mahogany_v_rough", semantic: .raw)

        let hAlbedoTex = hAlbedoImg?.cgImage.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }
        let vAlbedoTex = vAlbedoImg?.cgImage.flatMap { try? TextureResource(image: $0, options: .init(semantic: .color)) }

        // Build physically metric-tiled real mahogany maps with baked depth-recess occlusion
        // for the backboard (0.366m x 0.214m), inner side walls (0.192m x 0.214m), and
        // shelf floor (0.366m x 0.192m) so grain scale is 100% identical everywhere and
        // grazing Fresnel ash-grey bands are completely eliminated!
        let backboardTex = makeMetricTiledWoodTexture(
            source: vAlbedoImg,
            pixelWidth: 1024,
            pixelHeight: 600,
            physicalWidth: 0.366,
            physicalHeight: 0.214,
            dark: dark,
            shadingMode: .backboardCavity
        )
        let innerWallLeftTex = makeMetricTiledWoodTexture(
            source: vAlbedoImg,
            pixelWidth: 512,
            pixelHeight: 600,
            physicalWidth: 0.192,
            physicalHeight: 0.214,
            dark: dark,
            shadingMode: .innerSideWallLeft
        )
        let innerWallRightTex = makeMetricTiledWoodTexture(
            source: vAlbedoImg,
            pixelWidth: 512,
            pixelHeight: 600,
            physicalWidth: 0.192,
            physicalHeight: 0.214,
            dark: dark,
            shadingMode: .innerSideWallRight
        )
        let shelfFloorTex = makeMetricTiledWoodTexture(
            source: hAlbedoImg,
            pixelWidth: 1024,
            pixelHeight: 540,
            physicalWidth: 0.366,
            physicalHeight: 0.192,
            dark: dark,
            shadingMode: .shelfFloor
        )
        let plankUndersideTex = makeMetricTiledWoodTexture(
            source: hAlbedoImg,
            pixelWidth: 1024,
            pixelHeight: 540,
            physicalWidth: 0.366,
            physicalHeight: 0.192,
            dark: dark,
            shadingMode: .plankUnderside
        )

        let fallbackTint = dark
            ? UIColor(red: 0.18, green: 0.08, blue: 0.06, alpha: 1)
            : UIColor(red: 0.28, green: 0.13, blue: 0.09, alpha: 1)
        let modeTint = dark ? UIColor(white: 0.72, alpha: 1) : .white

        // Calibrated warm 2800K mahogany multipliers for grazing-angle interior surfaces.
        // Using `UnlitMaterial(applyPostProcessToneMap: true)` with baked depth shading
        // completely eliminates RealityKit's Schlick-Fresnel (~82° grazing) milky grey haze!
        let floorWarmTint = dark
            ? UIColor(red: 0.62, green: 0.54, blue: 0.46, alpha: 1)
            : UIColor(red: 0.90, green: 0.82, blue: 0.74, alpha: 1)
        let innerWallWarmTint = dark
            ? UIColor(red: 0.58, green: 0.50, blue: 0.43, alpha: 1)
            : UIColor(red: 0.86, green: 0.78, blue: 0.70, alpha: 1)
        let undersideWarmTint = dark
            ? UIColor(red: 0.48, green: 0.40, blue: 0.34, alpha: 1)
            : UIColor(red: 0.72, green: 0.62, blue: 0.54, alpha: 1)

        // 1. Horizontal Plank Front Edge & Top Crown (faces camera at ~0°, zero Fresnel haze)
        var plankFront = PhysicallyBasedMaterial()
        plankFront.baseColor = hAlbedoTex.map { .init(tint: modeTint, texture: .init($0)) } ?? .init(tint: fallbackTint)
        if let hNormalTex { plankFront.normal = .init(texture: .init(hNormalTex)) }
        plankFront.roughness = hRoughTex.map { .init(texture: .init($0)) } ?? .init(floatLiteral: 0.88)
        plankFront.metallic = .init(floatLiteral: 0.0)
        plankFront.specular = .init(floatLiteral: 0.03)

        // 2. Horizontal Shelf Floor Top (grazing-angle immune warm mahogany + baked recess shadow)
        var shelfFloor = UnlitMaterial(applyPostProcessToneMap: true)
        shelfFloor.color = (shelfFloorTex ?? hAlbedoTex).map { .init(tint: floorWarmTint, texture: .init($0)) } ?? .init(tint: fallbackTint)

        // 3. Plank Underside (deep recessed warm espresso-mahogany, zero grey veil)
        var plankUnderside = UnlitMaterial(applyPostProcessToneMap: true)
        plankUnderside.color = (plankUndersideTex ?? hAlbedoTex).map { .init(tint: undersideWarmTint, texture: .init($0)) } ?? .init(tint: fallbackTint)

        // 4. Recessed Vertical Backboard (faces camera at ~0°, 1:1 real mahogany + soft cavity AO)
        var backboard = PhysicallyBasedMaterial()
        backboard.baseColor = (backboardTex ?? vAlbedoTex).map { .init(tint: modeTint, texture: .init($0)) } ?? .init(tint: fallbackTint)
        if let vNormalTex { backboard.normal = .init(texture: .init(vNormalTex)) }
        backboard.roughness = vRoughTex.map { .init(texture: .init($0)) } ?? .init(floatLiteral: 0.90)
        backboard.metallic = .init(floatLiteral: 0.0)
        backboard.specular = .init(floatLiteral: 0.02)

        // 5. Outer Continuous Vertical Side Stiles (Front 16mm face + chamfer)
        var sideStileFront = PhysicallyBasedMaterial()
        sideStileFront.baseColor = vAlbedoTex.map { .init(tint: modeTint, texture: .init($0)) } ?? .init(tint: fallbackTint)
        if let vNormalTex { sideStileFront.normal = .init(texture: .init(vNormalTex)) }
        sideStileFront.roughness = vRoughTex.map { .init(texture: .init($0)) } ?? .init(floatLiteral: 0.88)
        sideStileFront.metallic = .init(floatLiteral: 0.0)
        sideStileFront.specular = .init(floatLiteral: 0.03)

        // 6. Recessed Inner Side Walls (grazing-angle immune warm mahogany + seamless front-to-back shadow)
        var innerSideWallLeft = UnlitMaterial(applyPostProcessToneMap: true)
        innerSideWallLeft.color = (innerWallLeftTex ?? vAlbedoTex).map { .init(tint: innerWallWarmTint, texture: .init($0)) } ?? .init(tint: fallbackTint)

        var innerSideWallRight = UnlitMaterial(applyPostProcessToneMap: true)
        innerSideWallRight.color = (innerWallRightTex ?? vAlbedoTex).map { .init(tint: innerWallWarmTint, texture: .init($0)) } ?? .init(tint: fallbackTint)

        let set = WoodMaterialSet(
            plankFront: plankFront,
            shelfFloor: shelfFloor,
            plankUnderside: plankUnderside,
            backboard: backboard,
            sideStileFront: sideStileFront,
            innerSideWallLeft: innerSideWallLeft,
            innerSideWallRight: innerSideWallRight
        )
        if dark { darkWoodSet = set } else { lightWoodSet = set }
        return set
    }

    // MARK: - Bookcloth Normal, Paper Normal, Cream Page-Block, Antique Bronze & Contact Shadow

    static func clothNormalTexture() -> TextureResource? {
        if let hit = cachedLinenNormal { return hit }
        let loaded = loadBundleTexture("linen_normal", semantic: .normal)
        cachedLinenNormal = loaded
        return loaded
    }

    static func paperNormalTexture() -> TextureResource? {
        if let hit = cachedPaperNormal { return hit }
        // Reuse subtle scanned linen/cotton fiber normal for tactile archival paper feel
        let loaded = clothNormalTexture()
        cachedPaperNormal = loaded
        return loaded
    }

    static func pageBlockMaterial() -> PhysicallyBasedMaterial {
        if let hit = cachedPageBlockMaterial { return hit }
        var mat = PhysicallyBasedMaterial()
        if let cg = makePageBlockAlbedo(size: 256),
           let tex = try? TextureResource(image: cg, options: .init(semantic: .color)) {
            mat.baseColor = .init(tint: .white, texture: .init(tex))
        } else {
            mat.baseColor = .init(tint: UIColor(red: 0.92, green: 0.88, blue: 0.81, alpha: 1))
        }
        mat.roughness = .init(floatLiteral: 0.94)
        mat.specular = .init(floatLiteral: 0.04)
        mat.metallic = .init(floatLiteral: 0.0)
        cachedPageBlockMaterial = mat
        return mat
    }

    static func brassBookendMaterial() -> PhysicallyBasedMaterial {
        if let hit = cachedBrassMaterial { return hit }
        var mat = PhysicallyBasedMaterial()
        // Deep aged antique bronze-brass (no bright yellow plastic look!)
        mat.baseColor = .init(tint: UIColor(red: 0.34, green: 0.26, blue: 0.14, alpha: 1))
        mat.metallic = .init(floatLiteral: 0.84)
        mat.roughness = .init(floatLiteral: 0.38)
        cachedBrassMaterial = mat
        return mat
    }

    static func silkRibbonMaterial(dark: Bool) -> PhysicallyBasedMaterial {
        var mat = PhysicallyBasedMaterial()
        mat.baseColor = .init(tint: dark
            ? UIColor(red: 0.20, green: 0.29, blue: 0.48, alpha: 1)
            : UIColor(red: 0.14, green: 0.22, blue: 0.44, alpha: 1)
        )
        if let clothNormal = clothNormalTexture() {
            mat.normal = .init(texture: .init(clothNormal))
        }
        mat.roughness = .init(floatLiteral: 0.52)
        mat.specular = .init(floatLiteral: 0.10)
        mat.metallic = .init(floatLiteral: 0.04)
        mat.sheen = .init(tint: UIColor(white: 0.72, alpha: 1))
        return mat
    }

    /// Velvety soft dark contact shadow quad placed right on the shelf floor under each
    /// book and bookend so every object feels physically heavy and grounded.
    static func bookContactShadowMaterial() -> UnlitMaterial {
        if let hit = cachedContactShadowMaterial { return hit }
        var mat = UnlitMaterial(applyPostProcessToneMap: false)
        if let cg = makeSoftContactShadowImage(width: 128, height: 128),
           let tex = try? TextureResource(image: cg, options: .init(semantic: .color)) {
            mat.color = .init(tint: .white, texture: .init(tex))
        } else {
            mat.color = .init(tint: UIColor.black.withAlphaComponent(0.45))
        }
        mat.blending = .transparent(opacity: .init(floatLiteral: 1.0))
        cachedContactShadowMaterial = mat
        return mat
    }

    // MARK: - Metric-Tiled Real Wood + Baked Architectural Cavity Shading

    private enum CavityShadingMode {
        case backboardCavity
        case innerSideWallLeft
        case innerSideWallRight
        case shelfFloor
        case plankUnderside
    }

    /// Tiles the real photographed mahogany scan at exact `woodTileMeters` physical scale
    /// and softly composites architectural shelf-cavity depth shadows so inner walls,
    /// floor, and backboard share 1:1 identical real wood grain and blend seamlessly.
    private static func makeMetricTiledWoodTexture(
        source: UIImage?,
        pixelWidth: Int,
        pixelHeight: Int,
        physicalWidth: Double,
        physicalHeight: Double,
        dark: Bool,
        shadingMode: CavityShadingMode
    ) -> TextureResource? {
        guard let source else { return nil }
        let size = CGSize(width: pixelWidth, height: pixelHeight)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true

        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)

            // Draw real mahogany scan at exact physical millimeter tile scale
            let tileMeters = Double(woodTileMeters)
            let tileW = CGFloat(Double(pixelWidth) * (tileMeters / physicalWidth))
            let tileH = CGFloat(Double(pixelHeight) * (tileMeters / physicalHeight))
            var y: CGFloat = 0
            while y < size.height {
                var x: CGFloat = 0
                while x < size.width {
                    source.draw(in: CGRect(x: x, y: y, width: tileW, height: tileH))
                    x += tileW
                }
                y += tileH
            }

            // Composite soft architectural cavity shadows (zero sharp lines)
            let shadowBase = UIColor(red: 0.05, green: 0.02, blue: 0.01, alpha: 1)
            switch shadingMode {
            case .backboardCavity:
                // Top plank penumbra shadow + subtle corner AO + overall slight interior recess
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height),
                    colors: [
                        shadowBase.withAlphaComponent(dark ? 0.72 : 0.64).cgColor,
                        shadowBase.withAlphaComponent(dark ? 0.34 : 0.24).cgColor,
                        shadowBase.withAlphaComponent(dark ? 0.22 : 0.14).cgColor,
                        shadowBase.withAlphaComponent(dark ? 0.44 : 0.36).cgColor,
                    ],
                    locations: [0.0, 0.26, 0.80, 1.0]
                )
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: 0),
                    colors: [
                        shadowBase.withAlphaComponent(0.42).cgColor,
                        UIColor.clear.cgColor,
                        UIColor.clear.cgColor,
                        shadowBase.withAlphaComponent(0.42).cgColor,
                    ],
                    locations: [0.0, 0.12, 0.88, 1.0]
                )

            case .innerSideWallLeft:
                // Left inner wall (+90° Y): x=0 meets front chamfer seamlessly (0.14),
                // smoothly deepening into the warm mahogany back corner (0.68).
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: 0),
                    colors: [
                        shadowBase.withAlphaComponent(0.14).cgColor,
                        shadowBase.withAlphaComponent(0.42).cgColor,
                        shadowBase.withAlphaComponent(0.68).cgColor,
                    ],
                    locations: [0.0, 0.48, 1.0]
                )
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height),
                    colors: [
                        shadowBase.withAlphaComponent(0.58).cgColor,
                        UIColor.clear.cgColor,
                        shadowBase.withAlphaComponent(0.28).cgColor,
                    ],
                    locations: [0.0, 0.34, 1.0]
                )

            case .innerSideWallRight:
                // Right inner wall (-90° Y): x=0 is back corner (0.68), x=width meets front chamfer (0.14)
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: 0),
                    colors: [
                        shadowBase.withAlphaComponent(0.68).cgColor,
                        shadowBase.withAlphaComponent(0.42).cgColor,
                        shadowBase.withAlphaComponent(0.14).cgColor,
                    ],
                    locations: [0.0, 0.52, 1.0]
                )
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height),
                    colors: [
                        shadowBase.withAlphaComponent(0.58).cgColor,
                        UIColor.clear.cgColor,
                        shadowBase.withAlphaComponent(0.28).cgColor,
                    ],
                    locations: [0.0, 0.34, 1.0]
                )

            case .shelfFloor:
                // Horizontal wooden shelf floor: rich shadow toward back wall (y=0), warm mahogany at front lip (y=height)
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height),
                    colors: [
                        shadowBase.withAlphaComponent(0.64).cgColor,
                        shadowBase.withAlphaComponent(0.32).cgColor,
                        shadowBase.withAlphaComponent(0.08).cgColor,
                    ],
                    locations: [0.0, 0.54, 1.0]
                )
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: 0),
                    colors: [
                        shadowBase.withAlphaComponent(0.32).cgColor,
                        UIColor.clear.cgColor,
                        UIColor.clear.cgColor,
                        shadowBase.withAlphaComponent(0.32).cgColor,
                    ],
                    locations: [0.0, 0.09, 0.91, 1.0]
                )

            case .plankUnderside:
                // Plank underside (rotated 180° X: y=0 is front lip, y=height is back wall):
                // deep warm recessed mahogany shadow with zero grey washout.
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size.height),
                    colors: [
                        shadowBase.withAlphaComponent(0.34).cgColor,
                        shadowBase.withAlphaComponent(0.58).cgColor,
                        shadowBase.withAlphaComponent(0.76).cgColor,
                    ],
                    locations: [0.0, 0.45, 1.0]
                )
                drawGradient(
                    cg, rect: rect,
                    start: CGPoint(x: 0, y: 0), end: CGPoint(x: size.width, y: 0),
                    colors: [
                        shadowBase.withAlphaComponent(0.30).cgColor,
                        UIColor.clear.cgColor,
                        UIColor.clear.cgColor,
                        shadowBase.withAlphaComponent(0.30).cgColor,
                    ],
                    locations: [0.0, 0.08, 0.92, 1.0]
                )
            }
        }

        guard let cgImage = rendered.cgImage else { return nil }
        return try? TextureResource(image: cgImage, options: .init(semantic: .color))
    }

    private static func drawGradient(
        _ cg: CGContext,
        rect: CGRect,
        start: CGPoint,
        end: CGPoint,
        colors: [CGColor],
        locations: [CGFloat]
    ) {
        guard let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors as CFArray,
            locations: locations
        ) else { return }
        cg.saveGState()
        cg.clip(to: rect)
        cg.drawLinearGradient(grad, start: start, end: end, options: [])
        cg.restoreGState()
    }

    // MARK: - Supporting Procedural Maps (Page Block, Soft Contact Shadow, Studio IBL)

    private static func makePageBlockAlbedo(size: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let sheetWave = sin(Double(x) * 2.1) * 0.5 + 0.5
                let shade = 0.87 + sheetWave * 0.08
                let idx = (y * size + x) * 4
                bytes[idx] = UInt8(min(255, max(0, 240.0 * shade)))
                bytes[idx + 1] = UInt8(min(255, max(0, 232.0 * shade)))
                bytes[idx + 2] = UInt8(min(255, max(0, 214.0 * shade)))
                bytes[idx + 3] = 255
            }
        }
        return makeCGImage(bytes: bytes, width: size, height: size, alpha: .premultipliedLast)
    }

    /// Feathered soft velvety dark shadow rectangle for book floor grounding.
    private static func makeSoftContactShadowImage(width: Int, height: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let ny = abs((Double(y) + 0.5) / Double(height) * 2.0 - 1.0)
            let fy = ny >= 1.0 ? 0.0 : pow(cos(ny * .pi * 0.5), 1.7)
            for x in 0..<width {
                let nx = abs((Double(x) + 0.5) / Double(width) * 2.0 - 1.0)
                let fx = nx >= 1.0 ? 0.0 : pow(cos(nx * .pi * 0.5), 1.5)
                let a = fx * fy * 0.72
                let idx = (y * width + x) * 4
                bytes[idx] = UInt8(min(255, 16.0 * a))
                bytes[idx + 1] = UInt8(min(255, 8.0 * a))
                bytes[idx + 2] = UInt8(min(255, 4.0 * a))
                bytes[idx + 3] = UInt8(min(255, 255.0 * a))
            }
        }
        return makeCGImage(bytes: bytes, width: width, height: height, alpha: .premultipliedLast)
    }

    /// Soft, natural 2700K private-library HDR IBL with low side-wall glare.
    private static func makeStudyHDREquirectangularImage(width: Int, height: Int, dark: Bool) -> CGImage? {
        var floats = [Float](repeating: 1.0, count: width * height * 4)

        for y in 0..<height {
            let v = Float(y) / Float(height - 1)
            let elev = (0.5 - v) * .pi
            for x in 0..<width {
                let u = Float(x) / Float(width - 1)
                let azim = (u - 0.5) * .pi * 2.0

                let sky = max(Float(0), sin(elev))
                var r: Float
                var g: Float
                var b: Float

                if dark {
                    r = 0.12 + sky * 0.16
                    g = 0.08 + sky * 0.11
                    b = 0.05 + sky * 0.07

                    let dA = azim - 0.25
                    let dE = elev - 0.52
                    let lamp = exp(-(dA * dA * 2.8 + dE * dE * 3.8))
                    r += lamp * 2.6
                    g += lamp * 1.75
                    b += lamp * 0.90
                } else {
                    // Warm soft library ambience biased toward front-top (avoids grazing side glare!)
                    let frontMask = max(Float(0), cos(azim))
                    r = 0.28 + sky * 0.26 + frontMask * 0.18
                    g = 0.23 + sky * 0.22 + frontMask * 0.15
                    b = 0.18 + sky * 0.17 + frontMask * 0.11

                    let dA = azim + 0.35
                    let dE = elev - 0.42
                    let keyPatch = exp(-(dA * dA * 2.4 + dE * dE * 3.2))
                    r += keyPatch * 2.1
                    g += keyPatch * 1.75
                    b += keyPatch * 1.28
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

    private static func makeCGImage(
        bytes: [UInt8],
        width: Int,
        height: Int,
        alpha: CGImageAlphaInfo
    ) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: alpha.rawValue)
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

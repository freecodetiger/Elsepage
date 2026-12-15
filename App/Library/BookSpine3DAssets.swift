import AppInfrastructure
import CoreGraphics
import CoreText
import Foundation
import LibraryCore
import RealityKit
import UIKit

/// Builds physically accurate 3D RealityKit meshes & cached PBR spine textures for
/// hardcover/paperback books, draped silk ribbon bookmarks, and antique bronze bookends.
/// Supports per-book customization (`BookSpineAppearance`) while providing a curated
/// default literary palette (~30% airy paper + ~70% muted heritage tones) and multi-font
/// editorial typography powered by bundled open-source LXGW WenKai Lite + system fonts.
@MainActor
enum BookSpine3DAssets {
    /// Physical scale: 1 UI point == 1 millimeter (`0.001 m`).
    static let ptToMeters: Float = 0.001
    static let bookDepthMeters: Float = 0.142

    private static let spineTextureCache: NSCache<NSString, TextureResource> = {
        let c = NSCache<NSString, TextureResource>()
        c.countLimit = 180
        return c
    }()

    private static var didRequestSystemSongti = false

    /// Silently requests iOS's built-in on-demand `STSongti-SC-Regular` font once in the
    /// background so Songti spines upgrade seamlessly without bundling extra megabytes.
    /// IMPORTANT: CoreText invokes the progress block on its private background queue
    /// (`com.apple.CoreText.progressCallback`), so the C callback MUST be created inside
    /// a `nonisolated` function to avoid Swift 6's implicit `@MainActor` queue assertion.
    static func prefetchOptionalSystemFontsIfNeeded(onAvailable: (@MainActor @Sendable () -> Void)? = nil) {
        guard !didRequestSystemSongti else { return }
        didRequestSystemSongti = true
        if UIFont(name: "STSongti-SC-Regular", size: 12) != nil { return }

        requestCoreTextFontMatch(postScriptName: "STSongti-SC-Regular") {
            Task { @MainActor in
                guard UIFont(name: "STSongti-SC-Regular", size: 12) != nil else { return }
                spineTextureCache.removeAllObjects()
                onAvailable?()
            }
        }
    }

    private nonisolated static func requestCoreTextFontMatch(
        postScriptName: String,
        onDidFinish: @escaping @Sendable () -> Void
    ) {
        let desc = CTFontDescriptorCreateWithNameAndSize(postScriptName as CFString, 0)
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler([desc] as CFArray, nil) { state, _ in
            if state == .didFinish {
                onDidFinish()
            }
            return true
        }
    }

    // MARK: - 3D Hardcover Book Entity

    static func makeBookEntity(
        book: Book,
        appearance: BookSpineAppearance,
        widthMeters w: Float,
        heightMeters h: Float,
        sampledCoverColor: UIColor?,
        progress: Double,
        dark: Bool
    ) -> Entity {
        let d = bookDepthMeters
        let resolvedBinding = resolveBinding(for: book, custom: appearance.binding)
        let resolvedFont = resolveFontPreset(for: book, custom: appearance.font)
        let palette = resolvePalette(
            for: book,
            binding: resolvedBinding,
            colorPreset: appearance.color,
            sampled: sampledCoverColor
        )

        let root = Entity()
        root.name = "book:\(book.id.rawValue.uuidString)"

        // 1. Curved cylindrical front spine face with baked @5x editorial CJK typography + linen normal
        let crownBulge = min(0.0040, w * 0.13)
        if let spineMesh = makeCurvedSpineMesh(width: w, height: h, depth: d, crownBulge: crownBulge) {
            var spineMat = PhysicallyBasedMaterial()
            if let tex = cachedSpineTexture(
                for: book,
                binding: resolvedBinding,
                fontPreset: resolvedFont,
                palette: palette,
                widthPt: CGFloat(w / ptToMeters),
                heightPt: CGFloat(h / ptToMeters),
                progress: progress,
                dark: dark
            ) {
                spineMat.baseColor = .init(tint: .white, texture: .init(tex))
            } else {
                spineMat.baseColor = .init(tint: palette.base)
            }
            let isCloth = (resolvedBinding == .clothRaisedBands || resolvedBinding == .classicFrame)
            if let microNormal = isCloth ? BookcasePBRTextures.clothNormalTexture() : BookcasePBRTextures.paperNormalTexture() {
                spineMat.normal = .init(texture: .init(microNormal))
            }
            spineMat.roughness = .init(floatLiteral: isCloth ? 0.90 : 0.95)
            spineMat.specular = .init(floatLiteral: 0.04)
            spineMat.metallic = .init(floatLiteral: 0.0)

            let spineEntity = ModelEntity(mesh: spineMesh, materials: [spineMat])
            root.addChild(spineEntity)
        }

        // 2. Softly rounded hardcover left & right board overhangs
        let boardThickness: Float = 0.0022
        var boardMat = PhysicallyBasedMaterial()
        boardMat.baseColor = .init(tint: palette.board)
        if let microNormal = BookcasePBRTextures.clothNormalTexture() {
            boardMat.normal = .init(texture: .init(microNormal))
        }
        boardMat.roughness = .init(floatLiteral: 0.90)
        boardMat.specular = .init(floatLiteral: 0.04)
        boardMat.metallic = .init(floatLiteral: 0.0)

        let sideBoardMesh = MeshResource.generateBox(size: [boardThickness, h, d], cornerRadius: 0.0010)
        let leftBoard = ModelEntity(mesh: sideBoardMesh, materials: [boardMat])
        leftBoard.position = SIMD3(-w / 2 + boardThickness / 2, h / 2, 0)
        root.addChild(leftBoard)

        let rightBoard = ModelEntity(mesh: sideBoardMesh, materials: [boardMat])
        rightBoard.position = SIMD3(w / 2 - boardThickness / 2, h / 2, 0)
        root.addChild(rightBoard)

        // 3. Recessed warm cream paper page-block
        let pageW = max(0.004, w - boardThickness * 2.05)
        let pageH = max(0.02, h - 0.0044)
        let pageD = d - 0.0045
        let pageMesh = MeshResource.generateBox(size: [pageW, pageH, pageD])
        let pageEntity = ModelEntity(mesh: pageMesh, materials: [BookcasePBRTextures.pageBlockMaterial()])
        pageEntity.position = SIMD3(0, pageH / 2 + 0.0018, -0.0018)
        root.addChild(pageEntity)

        // 4. Tiny woven cloth headband tucked right behind the top of the spine crown
        let headbandMesh = MeshResource.generateBox(size: [pageW * 0.94, 0.0024, 0.0038], cornerRadius: 0.0008)
        var headMat = PhysicallyBasedMaterial()
        headMat.baseColor = .init(tint: palette.headband)
        headMat.roughness = .init(floatLiteral: 0.90)
        let headband = ModelEntity(mesh: headbandMesh, materials: [headMat])
        headband.position = SIMD3(0, h - 0.0028, d / 2 - 0.0024)
        root.addChild(headband)

        // 5. Hit-testing collision box covering the full book volume
        let shape = ShapeResource.generateBox(size: [w, h, d + crownBulge])
            .offsetBy(translation: SIMD3(0, h / 2, crownBulge / 2))
        root.components.set(CollisionComponent(shapes: [shape]))

        return root
    }

    /// Renders a live 2D `UIImage` preview of a book's spine for the customization sheet.
    static func previewSpineImage(
        for book: Book,
        appearance: BookSpineAppearance,
        sampledCoverColor: UIColor?,
        progress: Double
    ) -> UIImage {
        let resolvedBinding = resolveBinding(for: book, custom: appearance.binding)
        let resolvedFont = resolveFontPreset(for: book, custom: appearance.font)
        let palette = resolvePalette(
            for: book,
            binding: resolvedBinding,
            colorPreset: appearance.color,
            sampled: sampledCoverColor
        )
        let wPt = CGFloat(BookSpineMetrics.width(for: book, appearance: appearance))
        let hPt = CGFloat(BookSpineMetrics.height(for: book, appearance: appearance))
        return renderSpineUIImage(
            title: book.title,
            binding: resolvedBinding,
            fontPreset: resolvedFont,
            palette: palette,
            widthPt: wPt,
            heightPt: hPt,
            progress: progress,
            scale: 3
        )
    }

    /// Swatch preview color for the customization sheet's color circles.
    static func swatchColor(for preset: BookSpineColorPreset) -> UIColor {
        switch preset {
        case .automatic:    return UIColor(red: 0.72, green: 0.67, blue: 0.60, alpha: 1)
        case .warmIvory:    return UIColor(red: 0.92, green: 0.89, blue: 0.83, alpha: 1)
        case .rawLinen:     return UIColor(red: 0.84, green: 0.79, blue: 0.71, alpha: 1)
        case .mossSage:     return UIColor(red: 0.42, green: 0.49, blue: 0.41, alpha: 1)
        case .slateIndigo:  return UIColor(red: 0.21, green: 0.30, blue: 0.38, alpha: 1)
        case .warmOchre:    return UIColor(red: 0.68, green: 0.50, blue: 0.30, alpha: 1)
        case .terracotta:   return UIColor(red: 0.58, green: 0.31, blue: 0.24, alpha: 1)
        case .dustyBurgundy:return UIColor(red: 0.44, green: 0.22, blue: 0.24, alpha: 1)
        case .charcoalUmber:return UIColor(red: 0.27, green: 0.25, blue: 0.23, alpha: 1)
        }
    }

    /// Resolves a `UIFont` for any `BookSpineFontPreset` (used for both spine rendering and UI previews).
    static func resolvedUIFont(preset: BookSpineFontPreset, size: CGFloat, isCJK: Bool) -> UIFont {
        if !isCJK {
            switch preset {
            case .wenkai, .songti, .automatic:
                return UIFont(name: "Georgia", size: size) ?? UIFont.systemFont(ofSize: size, weight: .regular)
            case .pingfang, .rounded:
                return UIFont.systemFont(ofSize: size, weight: .regular)
            }
        }
        switch preset {
        case .wenkai, .automatic:
            return UIFont(name: "LXGWWenKaiLite-Regular", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: .regular)
        case .songti:
            return UIFont(name: "STSongti-SC-Regular", size: size)
                ?? UIFont(name: "HiraMinProN-W3", size: size)
                ?? UIFont(name: "LXGWWenKaiLite-Regular", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: .regular)
        case .pingfang:
            return UIFont(name: "PingFangSC-Regular", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: .regular)
        case .rounded:
            return UIFont(name: "HiraMaruProN-W4", size: size)
                ?? UIFont(name: "LXGWWenKaiLite-Regular", size: size)
                ?? UIFont.systemFont(ofSize: size, weight: .light)
        }
    }

    // MARK: - 3D Draped Silk Ribbon Bookmark (100% Gravity-Obeying, Right Margin)

    static func makeDrapedSilkRibbonEntity(
        bookWidth w: Float,
        bookHeight h: Float,
        plankFrontZ: Float,
        plankThickness: Float,
        dark: Bool
    ) -> ModelEntity? {
        let zFront = bookDepthMeters / 2 + 0.0044
        let zLip = plankFrontZ + 0.0030
        let ribbonWidth: Float = 0.0030
        let rightEdgeX = max(0.010, w * 0.40)

        let controlPoints: [SIMD3<Float>] = [
            SIMD3(rightEdgeX - 0.0022, h - 0.0026, bookDepthMeters / 2 - 0.006),
            SIMD3(rightEdgeX - 0.0006, h + 0.0016, zFront - 0.0014),
            SIMD3(rightEdgeX + 0.0002, h - 0.015,  zFront + 0.0005),
            SIMD3(rightEdgeX + 0.0004, h * 0.48,   zFront + 0.0008),
            SIMD3(rightEdgeX + 0.0008, 0.014,      zFront + 0.0020),
            SIMD3(rightEdgeX + 0.0036, 0.0018,     zLip - 0.0025),
            SIMD3(rightEdgeX + 0.0056, -0.0050,    zLip + 0.0014),
            SIMD3(rightEdgeX + 0.0074, -plankThickness - 0.011, zLip + 0.0006),
            SIMD3(rightEdgeX + 0.0066, -plankThickness - 0.022, zLip - 0.0010),
        ]

        var path: [SIMD3<Float>] = []
        let subdivisions = 4
        for i in 0..<(controlPoints.count - 1) {
            let p0 = controlPoints[max(0, i - 1)]
            let p1 = controlPoints[i]
            let p2 = controlPoints[i + 1]
            let p3 = controlPoints[min(controlPoints.count - 1, i + 2)]
            for s in 0..<subdivisions {
                let t = Float(s) / Float(subdivisions)
                path.append(catmullRom(p0, p1, p2, p3, t: t))
            }
        }
        path.append(controlPoints.last!)

        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        let halfW = ribbonWidth / 2
        for i in 0..<path.count {
            let p = path[i]
            let tangent: SIMD3<Float>
            if i == 0 {
                tangent = simd_normalize(path[1] - path[0])
            } else if i == path.count - 1 {
                tangent = simd_normalize(path[i] - path[i - 1])
            } else {
                tangent = simd_normalize(path[i + 1] - path[i - 1])
            }
            let right = SIMD3<Float>(1, 0, 0)
            let normal = simd_normalize(simd_cross(right, tangent))

            let vCoord = Float(i) / Float(max(1, path.count - 1))
            positions.append(p - right * halfW)
            positions.append(p + right * halfW)
            normals.append(normal)
            normals.append(normal)
            uvs.append(SIMD2(0, vCoord))
            uvs.append(SIMD2(1, vCoord))

            if i > 0 {
                let base = UInt32((i - 1) * 2)
                indices.append(contentsOf: [base, base + 1, base + 3, base, base + 3, base + 2])
            }
        }

        let tipBase = UInt32(positions.count - 2)
        let lastP = path.last!
        let notchP = lastP + SIMD3<Float>(0, 0.0034, 0)
        positions.append(notchP)
        normals.append(SIMD3(0, 0, 1))
        uvs.append(SIMD2(0.5, 1.0))
        let tipLeft = lastP + SIMD3<Float>(-halfW, -0.0038, 0)
        let tipRight = lastP + SIMD3<Float>(halfW, -0.0038, 0)
        positions.append(tipLeft)
        positions.append(tipRight)
        normals.append(SIMD3(0, 0, 1))
        normals.append(SIMD3(0, 0, 1))
        uvs.append(SIMD2(0, 1.0))
        uvs.append(SIMD2(1, 1.0))
        let notchIdx = tipBase + 2
        let leftTipIdx = tipBase + 3
        let rightTipIdx = tipBase + 4
        indices.append(contentsOf: [tipBase, leftTipIdx, notchIdx, tipBase + 1, notchIdx, rightTipIdx])

        var desc = MeshDescriptor(name: "silk-ribbon")
        desc.positions = MeshBuffer(positions)
        desc.normals = MeshBuffer(normals)
        desc.textureCoordinates = MeshBuffer(uvs)
        desc.primitives = .triangles(indices)

        guard let mesh = try? MeshResource.generate(from: [desc]) else { return nil }
        var mat = BookcasePBRTextures.silkRibbonMaterial(dark: dark)
        mat.faceCulling = .none
        return ModelEntity(mesh: mesh, materials: [mat])
    }

    // MARK: - 3D Antique Brushed Bronze L-Shaped Bookend & Contact Shadow

    static func makeBrassBookendEntity() -> Entity {
        let root = Entity()
        let brass = BookcasePBRTextures.brassBookendMaterial()

        let plateThickness: Float = 0.0032
        let depth: Float = 0.092
        let uprightH: Float = 0.088
        let footW: Float = 0.030

        let uprightMesh = MeshResource.generateBox(size: [plateThickness, uprightH, depth], cornerRadius: 0.0010)
        let upright = ModelEntity(mesh: uprightMesh, materials: [brass])
        upright.position = SIMD3(plateThickness / 2, uprightH / 2, 0)
        root.addChild(upright)

        let footMesh = MeshResource.generateBox(size: [footW, plateThickness, depth], cornerRadius: 0.0010)
        let foot = ModelEntity(mesh: footMesh, materials: [brass])
        foot.position = SIMD3(footW / 2, plateThickness / 2, 0)
        root.addChild(foot)

        let shadow = makeFloorContactShadowEntity(width: footW + 0.012, depth: depth + 0.018)
        shadow.position = SIMD3(footW / 2, 0.0004, 0.004)
        root.addChild(shadow)

        return root
    }

    static func makeFloorContactShadowEntity(width: Float, depth: Float) -> ModelEntity {
        let mesh = MeshResource.generatePlane(width: width, depth: depth)
        return ModelEntity(mesh: mesh, materials: [BookcasePBRTextures.bookContactShadowMaterial()])
    }

    // MARK: - Custom Curved Spine Mesh

    private static func makeCurvedSpineMesh(
        width w: Float,
        height h: Float,
        depth d: Float,
        crownBulge: Float
    ) -> MeshResource? {
        let segs = 8
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        for i in 0...segs {
            let u = Float(i) / Float(segs)
            let x = (u - 0.5) * w
            let z = d / 2 + sin(u * .pi) * crownBulge

            let dzdu = cos(u * .pi) * .pi * crownBulge
            let tangent = simd_normalize(SIMD3<Float>(w, 0, dzdu))
            let normal = simd_normalize(simd_cross(tangent, SIMD3<Float>(0, 1, 0)))

            positions.append(SIMD3(x, 0, z))
            positions.append(SIMD3(x, h, z))
            normals.append(normal)
            normals.append(normal)
            uvs.append(SIMD2(u, 0))
            uvs.append(SIMD2(u, 1))

            if i > 0 {
                let prev = UInt32((i - 1) * 2)
                let curr = UInt32(i * 2)
                indices.append(contentsOf: [prev, curr, curr + 1, prev, curr + 1, prev + 1])
            }
        }

        var desc = MeshDescriptor(name: "curved-book-spine")
        desc.positions = MeshBuffer(positions)
        desc.normals = MeshBuffer(normals)
        desc.textureCoordinates = MeshBuffer(uvs)
        desc.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [desc])
    }

    // MARK: - Curated Default Configuration & Color Palette Resolution

    private static func resolveBinding(for book: Book, custom: BookSpineBindingStyle) -> BookSpineBindingStyle {
        if custom != .automatic { return custom }
        let bucket = Int(book.id.rawValue.uuid.3) % 10
        switch bucket {
        case 0, 1:    return .linenPaper
        case 2, 3:    return .slimObi
        case 4, 5:    return .clothRaisedBands
        case 6, 7:    return .topAccentBand
        case 8:       return .classicFrame
        default:      return .warmSand
        }
    }

    private static func resolveFontPreset(for book: Book, custom: BookSpineFontPreset) -> BookSpineFontPreset {
        if custom != .automatic { return custom }
        // Curated literary mix: ~50% LXGW WenKai (warm handcrafted), ~30% Songti (classic editorial), ~20% PingFang
        let bucket = Int(book.id.rawValue.uuid.5) % 10
        switch bucket {
        case 0, 1, 2, 3, 4: return .wenkai
        case 5, 6, 7:       return .songti
        default:            return .pingfang
        }
    }

    private struct SpinePalette {
        let base: UIColor
        let board: UIColor
        let ink: UIColor
        let accent: UIColor
        let obiBackground: UIColor?
        let headband: UIColor
    }

    /// Rich, harmonious heritage library palette (~30% airy light paper breathers +
    /// ~70% muted sage, slate indigo, warm ochre, terracotta, burgundy, and charcoal umber),
    /// honoring sampled EPUB cover hues and explicit user overrides.
    private static func resolvePalette(
        for book: Book,
        binding: BookSpineBindingStyle,
        colorPreset: BookSpineColorPreset,
        sampled: UIColor?
    ) -> SpinePalette {
        let seed0 = Int(book.id.rawValue.uuid.0)
        let seed6 = Int(book.id.rawValue.uuid.6)

        let sumiInk = UIColor(red: 0.14, green: 0.13, blue: 0.12, alpha: 0.93)
        let creamInk = UIColor(red: 0.94, green: 0.91, blue: 0.85, alpha: 0.94)
        let goldInk = UIColor(red: 0.89, green: 0.81, blue: 0.63, alpha: 0.94)

        let heritageOrder: [BookSpineColorPreset] = [
            .warmIvory,     // ~14%
            .mossSage,      // ~14%
            .slateIndigo,   // ~14%
            .warmOchre,     // ~14%
            .rawLinen,      // ~14%
            .terracotta,    // ~14%
            .charcoalUmber, // ~8%
            .dustyBurgundy, // ~8%
        ]

        let baseColor: UIColor
        if colorPreset != .automatic {
            baseColor = swatchColor(for: colorPreset)
        } else {
            // 30% chance to use calm sampled EPUB cover hue if available & vibrant enough,
            // otherwise cycle cleanly across the curated 8-tone heritage library palette!
            if let sampled, seed6 % 3 == 0, let harmonized = harmonizeCoverColor(sampled) {
                baseColor = harmonized
            } else {
                let picked = heritageOrder[seed0 % heritageOrder.count]
                baseColor = swatchColor(for: picked)
            }
        }

        let isDarkBase = relativeLuminance(baseColor) < 0.34
        let accentPreset = heritageOrder[(seed0 + 3) % heritageOrder.count]
        let accentColor = swatchColor(for: accentPreset)
        let contrastBandColor: UIColor = {
            if isDarkBase {
                return swatchColor(for: .warmIvory)
            } else {
                let darkAccents: [BookSpineColorPreset] = [.terracotta, .slateIndigo, .mossSage, .dustyBurgundy, .charcoalUmber]
                return swatchColor(for: darkAccents[(seed0 + seed6) % darkAccents.count])
            }
        }()

        let ink: UIColor = {
            if !isDarkBase { return sumiInk }
            return (binding == .classicFrame || binding == .clothRaisedBands) ? goldInk : creamInk
        }()

        return SpinePalette(
            base: baseColor,
            board: darken(baseColor, by: 0.08),
            ink: ink,
            accent: isDarkBase ? goldInk : contrastBandColor,
            obiBackground: binding == .slimObi ? contrastBandColor : nil,
            headband: isDarkBase ? creamInk : accentColor
        )
    }

    private static func harmonizeCoverColor(_ color: UIColor) -> UIColor? {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return nil }
        // Skip near-white/washed covers so we don't duplicate ivory
        guard s > 0.14 else { return nil }
        return UIColor(
            hue: h,
            saturation: min(0.46, max(0.20, s * 0.78)),
            brightness: min(0.56, max(0.24, b * 0.85)),
            alpha: 1
        )
    }

    private static func darken(_ color: UIColor, by amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return color }
        return UIColor(red: max(0, r - amount), green: max(0, g - amount), blue: max(0, b - amount), alpha: a)
    }

    private static func relativeLuminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return PaletteRGB(red: Double(r), green: Double(g), blue: Double(b)).relativeLuminance
    }

    // MARK: - Spine Texture Baking & Adaptive Full-Title Typography

    private static func cachedSpineTexture(
        for book: Book,
        binding: BookSpineBindingStyle,
        fontPreset: BookSpineFontPreset,
        palette: SpinePalette,
        widthPt: CGFloat,
        heightPt: CGFloat,
        progress: Double,
        dark: Bool
    ) -> TextureResource? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        palette.base.getRed(&r, green: &g, blue: &b, alpha: &a)
        let colorTag = "\(Int(r * 255))-\(Int(g * 255))-\(Int(b * 255))"
        let progTag = Int((progress * 20).rounded())
        let key = "\(book.id.rawValue.uuidString)-\(binding.rawValue)-\(fontPreset.rawValue)-\(Int(widthPt))x\(Int(heightPt))-\(colorTag)-\(progTag)-\(dark ? 1 : 0)-\(book.title.hashValue)" as NSString
        if let hit = spineTextureCache.object(forKey: key) {
            return hit
        }

        let image = renderSpineUIImage(
            title: book.title,
            binding: binding,
            fontPreset: fontPreset,
            palette: palette,
            widthPt: widthPt,
            heightPt: heightPt,
            progress: progress,
            scale: 5
        )
        guard let cgImage = image.cgImage,
              let tex = try? TextureResource(image: cgImage, options: .init(semantic: .color))
        else { return nil }
        spineTextureCache.setObject(tex, forKey: key)
        return tex
    }

    private static func renderSpineUIImage(
        title: String,
        binding: BookSpineBindingStyle,
        fontPreset: BookSpineFontPreset,
        palette: SpinePalette,
        widthPt: CGFloat,
        heightPt: CGFloat,
        progress: Double,
        scale: CGFloat
    ) -> UIImage {
        let size = CGSize(width: max(26, widthPt), height: max(120, heightPt))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true

        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let cg = renderer.cgContext
            let rect = CGRect(origin: .zero, size: size)

            // 1. Base material fill
            palette.base.setFill()
            cg.fill(rect)

            // 2. Refined editorial binding decorations (all leave 74–84% full title room!)
            switch binding {
            case .topAccentBand:
                palette.accent.setFill()
                cg.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.11))
                cg.setFillColor(UIColor.black.withAlphaComponent(0.14).cgColor)
                cg.fill(CGRect(x: 0, y: size.height * 0.11, width: size.width, height: 0.75))

            case .slimObi:
                // Delicate lower Obi band (only 12% tall at 0.81..0.93 — NEVER chokes the book title!)
                if let obiBg = palette.obiBackground {
                    let obiY = size.height * 0.81
                    let obiH = size.height * 0.12
                    obiBg.setFill()
                    cg.fill(CGRect(x: 0, y: obiY, width: size.width, height: obiH))
                    cg.setFillColor(UIColor.white.withAlphaComponent(0.24).cgColor)
                    cg.fill(CGRect(x: 0, y: obiY, width: size.width, height: 0.75))
                    cg.setFillColor(UIColor.black.withAlphaComponent(0.22).cgColor)
                    cg.fill(CGRect(x: 0, y: obiY + obiH, width: size.width, height: 0.9))
                }

            case .clothRaisedBands:
                for frac in [CGFloat(0.06), 0.10, 0.90, 0.94] {
                    let y = size.height * frac
                    cg.setFillColor(UIColor.white.withAlphaComponent(0.14).cgColor)
                    cg.fill(CGRect(x: 0, y: y, width: size.width, height: 1.0))
                    cg.setFillColor(UIColor.black.withAlphaComponent(0.28).cgColor)
                    cg.fill(CGRect(x: 0, y: y + 1.0, width: size.width, height: 1.4))
                }

            case .classicFrame:
                cg.setStrokeColor(palette.accent.withAlphaComponent(0.46).cgColor)
                cg.setLineWidth(0.75)
                cg.stroke(CGRect(x: 4.5, y: 10, width: size.width - 9, height: size.height - 22))

            case .linenPaper, .automatic:
                cg.setFillColor(palette.accent.withAlphaComponent(0.55).cgColor)
                cg.fill(CGRect(x: size.width * 0.34, y: size.height - 13, width: size.width * 0.32, height: 1.4))

            case .warmSand:
                cg.setFillColor(palette.ink.withAlphaComponent(0.20).cgColor)
                cg.fill(CGRect(x: 4.5, y: 10, width: size.width - 9, height: 0.6))
                cg.fill(CGRect(x: 4.5, y: size.height - 12, width: size.width - 9, height: 0.6))
            }

            // 3. Real photographed woven linen bookcloth texture multiplied into every spine
            if let linen = BookcasePBRTextures.linenGrainImage() {
                cg.saveGState()
                cg.setBlendMode(.multiply)
                cg.setAlpha(0.76)
                linen.draw(in: CGRect(x: 0, y: 0, width: max(size.width, 72), height: max(size.height, 220)))
                cg.restoreGState()
            } else {
                cg.saveGState()
                cg.setAlpha(0.32)
                BookPaperGrain.tile.drawAsPattern(in: rect)
                cg.restoreGState()
            }

            // 4. Baked soft side crevice occlusion + French hinge grooves
            let edgeColors: [CGColor] = [
                UIColor.black.withAlphaComponent(0.30).cgColor,
                UIColor.black.withAlphaComponent(0.06).cgColor,
                UIColor.clear.cgColor,
                UIColor.clear.cgColor,
                UIColor.black.withAlphaComponent(0.06).cgColor,
                UIColor.black.withAlphaComponent(0.32).cgColor,
            ]
            let edgeLocs: [CGFloat] = [0.0, 0.08, 0.16, 0.84, 0.92, 1.0]
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: edgeColors as CFArray, locations: edgeLocs) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: 0), options: [])
            }
            cg.setFillColor(UIColor.black.withAlphaComponent(0.11).cgColor)
            cg.fill(CGRect(x: 2.2, y: 0, width: 0.6, height: size.height))
            cg.fill(CGRect(x: size.width - 2.8, y: 0, width: 0.6, height: size.height))

            // 5. Generous, uniform full-height title zone (preserves full title including parentheses!)
            let textTop: CGFloat = switch binding {
            case .topAccentBand: size.height * 0.14
            case .clothRaisedBands: size.height * 0.13
            default: 14
            }
            let textBottom: CGFloat = switch binding {
            case .slimObi: size.height * 0.78
            case .clothRaisedBands: size.height * 0.87
            default: size.height - 18
            }
            let textRect = CGRect(
                x: 3.5,
                y: textTop,
                width: max(1, size.width - 7),
                height: max(20, textBottom - textTop)
            )
            drawSpineTitle(
                title,
                in: textRect,
                spineWidth: size.width,
                fontPreset: fontPreset,
                inkColor: palette.ink,
                cg: cg
            )

            // 6. Quiet reading progress hairline near foot
            if progress > 0 {
                let trackW = max(10, size.width - 11)
                let clamped = min(1, max(0.08, progress))
                let trackY = size.height - 6.5
                cg.setFillColor(palette.ink.withAlphaComponent(0.18).cgColor)
                cg.fill(CGRect(x: (size.width - trackW) / 2, y: trackY, width: trackW, height: 1.6))
                cg.setFillColor(palette.ink.withAlphaComponent(0.68).cgColor)
                cg.fill(CGRect(x: (size.width - trackW) / 2, y: trackY, width: trackW * clamped, height: 1.6))
            }
        }
    }

    /// Adaptive vertical CJK typography: short titles breathe generously (~13.8pt),
    /// longer titles gracefully step down to ~9.8pt so full titles (including parenthetical
    /// edition names) remain completely legible instead of prematurely clipping at 5 chars.
    private static func drawSpineTitle(
        _ title: String,
        in rect: CGRect,
        spineWidth: CGFloat,
        fontPreset: BookSpineFontPreset,
        inkColor: UIColor,
        cg: CGContext
    ) {
        switch BookSpineTextOrientation.orientation(for: title) {
        case .verticalUpright:
            let display = BookSpineTextOrientation.verticalDisplayTitle(for: title)
            let tokens = tokenizeVertical(display)
            guard !tokens.isEmpty else { return }

            let idealSize: CGFloat = spineWidth >= 35 ? 13.8 : 12.6
            let minSize: CGFloat = 9.6
            var chosenSize = idealSize
            var chosenGap: CGFloat = 2.0

            // Smoothly step down font size & spacing until the full title fits cleanly
            while chosenSize > minSize {
                let step = chosenSize + chosenGap
                if CGFloat(tokens.count) * step <= rect.height {
                    break
                }
                chosenSize -= 0.6
                chosenGap = max(1.0, chosenGap - 0.15)
            }
            chosenSize = max(minSize, chosenSize)
            let step = chosenSize + chosenGap

            let font = resolvedUIFont(preset: fontPreset, size: chosenSize, isCJK: true)
            let compactFont = resolvedUIFont(preset: fontPreset, size: max(8.5, chosenSize - 1.8), isCJK: true)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: inkColor]
            let compactAttrs: [NSAttributedString.Key: Any] = [.font: compactFont, .foregroundColor: inkColor]

            let maxSlots = max(1, Int(floor(rect.height / step)))
            let clipped = tokens.count > maxSlots
            let count = clipped ? max(1, maxSlots - 1) : tokens.count

            var y = rect.minY
            for idx in 0..<count {
                let token = tokens[idx]
                let a = token.count > 1 ? compactAttrs : attrs
                let ns = token as NSString
                let sz = ns.size(withAttributes: a)
                ns.draw(at: CGPoint(x: rect.midX - sz.width / 2, y: y + (step - sz.height) / 2), withAttributes: a)
                y += step
            }
            if clipped {
                let dots = "⋮" as NSString
                let sz = dots.size(withAttributes: attrs)
                dots.draw(at: CGPoint(x: rect.midX - sz.width / 2, y: y + (step - sz.height) / 2), withAttributes: attrs)
            }

        case .rotatedClockwise:
            let font = resolvedUIFont(preset: fontPreset, size: 11.8, isCJK: false)
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: inkColor,
                .kern: 0.25,
                .paragraphStyle: style,
            ]
            let ns = title.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
            let lineH = ("Ag" as NSString).size(withAttributes: attrs).height
            cg.saveGState()
            cg.translateBy(x: rect.midX, y: rect.minY)
            cg.rotate(by: .pi / 2)
            ns.draw(
                with: CGRect(x: 0, y: -lineH / 2, width: rect.height, height: lineH),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: attrs,
                context: nil
            )
            cg.restoreGState()
        }
    }

    private static func tokenizeVertical(_ text: String) -> [String] {
        var out: [String] = []
        var buf = ""
        func flush() {
            guard !buf.isEmpty else { return }
            if buf.count <= 3 { out.append(buf) }
            else { for c in buf { out.append(String(c)) } }
            buf.removeAll(keepingCapacity: true)
        }
        for c in text {
            if c.isWhitespace { flush(); continue }
            if c.isASCII && (c.isLetter || c.isNumber) { buf.append(c) }
            else { flush(); out.append(String(c)) }
        }
        flush()
        return out
    }

    private static func catmullRom(
        _ p0: SIMD3<Float>,
        _ p1: SIMD3<Float>,
        _ p2: SIMD3<Float>,
        _ p3: SIMD3<Float>,
        t: Float
    ) -> SIMD3<Float> {
        let t2 = t * t
        let t3 = t2 * t
        let c0: SIMD3<Float> = p1 * 2
        let c1: SIMD3<Float> = (p2 - p0) * t
        let c2a: SIMD3<Float> = p0 * 2 - p1 * 5
        let c2b: SIMD3<Float> = p2 * 4 - p3
        let c2: SIMD3<Float> = (c2a + c2b) * t2
        let c3a: SIMD3<Float> = p1 * 3 - p0
        let c3b: SIMD3<Float> = p3 - p2 * 3
        let c3: SIMD3<Float> = (c3a + c3b) * t3
        let sum: SIMD3<Float> = c0 + c1 + c2 + c3
        return sum * 0.5
    }
}

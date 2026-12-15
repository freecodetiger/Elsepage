import AppInfrastructure
import CoreGraphics
import Foundation
import LibraryCore
import RealityKit
import UIKit

/// Authentic East-Asian publishing archetypes giving the bookcase natural editorial
/// diversity (~50% airy cream/linen paper spines paired with matte cloth hardcovers,
/// Japanese-style obi bands, raised spine bands, and two-tone art editions).
enum BookBindingArchetype: Int, CaseIterable {
    case ivoryArchival      // Warm ivory/cream archival paper + crisp sumi vertical title
    case linenObi           // Airy stone/ivory/sage linen + contrasting lower paper Obi waistband
    case clothRaisedBands   // Deep matte bookcloth + 4 subtle embossed raised spine bands
    case twoToneEditorial   // Colored upper cap + warm archival paper lower body
    case classicHardcover   // Deep matte hardcover + delicate publisher frame
    case warmSandPaper      // Soft warm sand/oatmeal paper paperback

    static func archetype(for book: Book) -> BookBindingArchetype {
        // Weighted deterministic distribution (~68% luminous ivory/linen/sand/sage archival
        // editions that pop vividly against deep mahogany + ~32% muted heritage cloth)
        let bucket = Int(book.id.rawValue.uuid.3) % 10
        switch bucket {
        case 0, 1, 2, 3: return .ivoryArchival
        case 4, 5:       return .linenObi
        case 6:          return .warmSandPaper
        case 7:          return .twoToneEditorial
        case 8:          return .clothRaisedBands
        default:         return .classicHardcover
        }
    }
}

/// Builds physically accurate 3D RealityKit meshes & cached PBR spine textures for
/// hardcover/paperback books, draped silk ribbon bookmarks, and brushed brass bookends.
@MainActor
enum BookSpine3DAssets {
    /// Physical scale: 1 UI point == 1 millimeter (`0.001 m`).
    /// Keeps RealityKit shadow biases, camera clip planes, and light falloff in true SI meters.
    static let ptToMeters: Float = 0.001
    static let bookDepthMeters: Float = 0.142

    private static let spineTextureCache: NSCache<NSString, TextureResource> = {
        let c = NSCache<NSString, TextureResource>()
        c.countLimit = 140
        return c
    }()

    // MARK: - 3D Hardcover Book Entity

    static func makeBookEntity(
        book: Book,
        widthMeters w: Float,
        heightMeters h: Float,
        sampledCoverColor: UIColor?,
        progress: Double,
        dark: Bool
    ) -> Entity {
        let d = bookDepthMeters
        let archetype = BookBindingArchetype.archetype(for: book)
        let palette = resolvePalette(for: book, archetype: archetype, sampled: sampledCoverColor, dark: dark)

        let root = Entity()
        root.name = "book:\(book.id.rawValue.uuidString)"

        // 1. Curved cylindrical front spine face with baked @3x CJK typography + paper/cloth normal
        let crownBulge = min(0.0042, w * 0.13)
        if let spineMesh = makeCurvedSpineMesh(width: w, height: h, depth: d, crownBulge: crownBulge) {
            var spineMat = PhysicallyBasedMaterial()
            if let tex = cachedSpineTexture(
                for: book,
                archetype: archetype,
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
            let isCloth = (archetype == .clothRaisedBands || archetype == .classicHardcover)
            if let microNormal = isCloth ? BookcasePBRTextures.clothNormalTexture() : BookcasePBRTextures.paperNormalTexture() {
                spineMat.normal = .init(texture: .init(microNormal))
            }
            spineMat.roughness = .init(floatLiteral: isCloth ? 0.90 : 0.95)
            spineMat.specular = .init(floatLiteral: 0.04)
            spineMat.metallic = .init(floatLiteral: 0.0)

            let spineEntity = ModelEntity(mesh: spineMesh, materials: [spineMat])
            root.addChild(spineEntity)
        }

        // 2. Hardcover left & right board overhangs + back cover (gives real 3D board rims at top!)
        let boardThickness: Float = 0.0022
        var boardMat = PhysicallyBasedMaterial()
        boardMat.baseColor = .init(tint: palette.board)
        if let microNormal = BookcasePBRTextures.clothNormalTexture() {
            boardMat.normal = .init(texture: .init(microNormal))
        }
        boardMat.roughness = .init(floatLiteral: 0.86)
        boardMat.metallic = .init(floatLiteral: 0.0)

        let sideBoardMesh = MeshResource.generateBox(size: [boardThickness, h, d], cornerRadius: 0.0005)
        let leftBoard = ModelEntity(mesh: sideBoardMesh, materials: [boardMat])
        leftBoard.position = SIMD3(-w / 2 + boardThickness / 2, h / 2, 0)
        root.addChild(leftBoard)

        let rightBoard = ModelEntity(mesh: sideBoardMesh, materials: [boardMat])
        rightBoard.position = SIMD3(w / 2 - boardThickness / 2, h / 2, 0)
        root.addChild(rightBoard)

        // 3. Recessed warm cream paper page-block (clearly visible when viewing lower shelves!)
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
        headMat.roughness = .init(floatLiteral: 0.88)
        let headband = ModelEntity(mesh: headbandMesh, materials: [headMat])
        headband.position = SIMD3(0, h - 0.0028, d / 2 - 0.0024)
        root.addChild(headband)

        // 5. Hit-testing collision box covering the full book volume
        let shape = ShapeResource.generateBox(size: [w, h, d + crownBulge])
            .offsetBy(translation: SIMD3(0, h / 2, crownBulge / 2))
        root.components.set(CollisionComponent(shapes: [shape]))

        return root
    }

    // MARK: - 3D Draped Silk Ribbon Bookmark (100% Gravity-Obeying)

    static func makeDrapedSilkRibbonEntity(
        bookWidth w: Float,
        bookHeight h: Float,
        plankFrontZ: Float,
        plankThickness: Float,
        dark: Bool
    ) -> ModelEntity? {
        let zFront = bookDepthMeters / 2 + 0.0044
        let zLip = plankFrontZ + 0.0030
        let ribbonWidth: Float = 0.0031
        // Route along the right edge margin (completely clear of the centered vertical title,
        // matching 北极星图 1 《悉达多》 where the silk ribbon emerges from the right page seam).
        let rightEdgeX = max(0.011, w * 0.40)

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

        // Subdivide with smooth Catmull-Rom / linear interpolation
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

        // Add subtle swallowtail notched tip at the bottom
        let tipBase = UInt32(positions.count - 2)
        let lastP = path.last!
        let notchP = lastP + SIMD3<Float>(0, 0.0038, 0)
        positions.append(notchP)
        normals.append(SIMD3(0, 0, 1))
        uvs.append(SIMD2(0.5, 1.0))
        let tipLeft = lastP + SIMD3<Float>(-halfW, -0.0042, 0)
        let tipRight = lastP + SIMD3<Float>(halfW, -0.0042, 0)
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

    // MARK: - 3D Brushed Brass L-Shaped Bookend

    static func makeBrassBookendEntity() -> Entity {
        let root = Entity()
        let brass = BookcasePBRTextures.brassBookendMaterial()

        let plateThickness: Float = 0.0032
        let depth: Float = 0.092
        let uprightH: Float = 0.088
        let footW: Float = 0.030

        let uprightMesh = MeshResource.generateBox(size: [plateThickness, uprightH, depth], cornerRadius: 0.0008)
        let upright = ModelEntity(mesh: uprightMesh, materials: [brass])
        upright.position = SIMD3(plateThickness / 2, uprightH / 2, 0)
        root.addChild(upright)

        let footMesh = MeshResource.generateBox(size: [footW, plateThickness, depth], cornerRadius: 0.0008)
        let foot = ModelEntity(mesh: footMesh, materials: [brass])
        foot.position = SIMD3(footW / 2, plateThickness / 2, 0)
        root.addChild(foot)

        // Grounding soft shadow right beneath the bronze bookend foot
        let shadow = makeFloorContactShadowEntity(width: footW + 0.012, depth: depth + 0.018)
        shadow.position = SIMD3(footW / 2, 0.0004, 0.004)
        root.addChild(shadow)

        return root
    }

    /// Creates a velvety feathered floor contact shadow lying flat on the shelf floor (`+Y`).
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

            // Analytical cylindrical derivative along U for buttery smooth light wrap
            let dzdu = cos(u * .pi) * .pi * crownBulge
            let tangent = simd_normalize(SIMD3<Float>(w, 0, dzdu))
            let normal = simd_normalize(simd_cross(tangent, SIMD3<Float>(0, 1, 0)))

            // Bottom vertex (v = 0) & top vertex (v = 1)
            positions.append(SIMD3(x, 0, z))
            positions.append(SIMD3(x, h, z))
            normals.append(normal)
            normals.append(normal)
            uvs.append(SIMD2(u, 0))
            uvs.append(SIMD2(u, 1))

            if i > 0 {
                let prev = UInt32((i - 1) * 2)
                let curr = UInt32(i * 2)
                // CCW viewed from +Z: (prevBot, currBot, currTop) and (prevBot, currTop, prevTop)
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

    // MARK: - Spine Palette & High-DPI CoreGraphics Texture Baking

    private struct SpinePalette {
        let base: UIColor
        let board: UIColor
        let ink: UIColor
        let accent: UIColor
        let obiBackground: UIColor?
        let obiInk: UIColor?
        let headband: UIColor
    }

    private static func resolvePalette(
        for book: Book,
        archetype: BookBindingArchetype,
        sampled: UIColor?,
        dark: Bool
    ) -> SpinePalette {
        let seedByte = Int(book.id.rawValue.uuid.0)
        let clothSwatches: [UIColor] = [
            UIColor(red: 0.17, green: 0.25, blue: 0.30, alpha: 1), // Deep indigo slate
            UIColor(red: 0.56, green: 0.27, blue: 0.22, alpha: 1), // Warm terracotta brick
            UIColor(red: 0.24, green: 0.32, blue: 0.27, alpha: 1), // Muted pine sage
            UIColor(red: 0.42, green: 0.31, blue: 0.23, alpha: 1), // Warm walnut umber
            UIColor(red: 0.26, green: 0.24, blue: 0.36, alpha: 1), // Muted plum navy
            UIColor(red: 0.22, green: 0.23, blue: 0.25, alpha: 1), // Archival charcoal
        ]
        let ivorySwatches: [UIColor] = [
            UIColor(red: 0.92, green: 0.90, blue: 0.85, alpha: 1), // Warm archival ivory
            UIColor(red: 0.89, green: 0.86, blue: 0.80, alpha: 1), // Natural unbleached linen
            UIColor(red: 0.94, green: 0.92, blue: 0.89, alpha: 1), // Soft Japanese washi paper
            UIColor(red: 0.84, green: 0.81, blue: 0.75, alpha: 1), // Warm stone parchment
        ]
        let sageStoneSwatches: [UIColor] = [
            UIColor(red: 0.52, green: 0.59, blue: 0.51, alpha: 1), // Muted celadon sage (matching reference)
            UIColor(red: 0.78, green: 0.65, blue: 0.45, alpha: 1), // Warm ochre linen
            UIColor(red: 0.83, green: 0.79, blue: 0.72, alpha: 1), // Warm oatmeal cloth
        ]

        let sumiInk = UIColor(red: 0.14, green: 0.135, blue: 0.125, alpha: 0.92)
        let creamInk = UIColor(red: 0.93, green: 0.90, blue: 0.84, alpha: 0.92)
        let goldInk = UIColor(red: 0.88, green: 0.80, blue: 0.63, alpha: 0.92)

        let deepCloth = sampled.map { calmClothColor($0) } ?? clothSwatches[seedByte % clothSwatches.count]
        let ivory = ivorySwatches[seedByte % ivorySwatches.count]
        let obiColor = clothSwatches[(seedByte + 2) % clothSwatches.count]

        switch archetype {
        case .ivoryArchival:
            return SpinePalette(
                base: ivory,
                board: darken(ivory, by: 0.08),
                ink: sumiInk,
                accent: deepCloth,
                obiBackground: nil,
                obiInk: nil,
                headband: deepCloth
            )
        case .linenObi:
            let base = (seedByte % 2 == 0) ? sageStoneSwatches[seedByte % sageStoneSwatches.count] : ivory
            let isBaseDark = relativeLuminance(base) < 0.36
            let obiBg = (seedByte % 2 == 0) ? ivory : obiColor
            let obiInk = relativeLuminance(obiBg) < 0.36 ? creamInk : sumiInk
            return SpinePalette(
                base: base,
                board: darken(base, by: 0.09),
                ink: isBaseDark ? creamInk : sumiInk,
                accent: obiColor,
                obiBackground: obiBg,
                obiInk: obiInk,
                headband: obiColor
            )
        case .clothRaisedBands:
            return SpinePalette(
                base: deepCloth,
                board: darken(deepCloth, by: 0.10),
                ink: creamInk,
                accent: goldInk,
                obiBackground: nil,
                obiInk: nil,
                headband: ivory
            )
        case .twoToneEditorial:
            return SpinePalette(
                base: ivory,
                board: darken(deepCloth, by: 0.06),
                ink: sumiInk,
                accent: deepCloth,
                obiBackground: nil,
                obiInk: nil,
                headband: deepCloth
            )
        case .classicHardcover:
            return SpinePalette(
                base: deepCloth,
                board: darken(deepCloth, by: 0.12),
                ink: goldInk,
                accent: goldInk,
                obiBackground: nil,
                obiInk: nil,
                headband: goldInk
            )
        case .warmSandPaper:
            let sand = sageStoneSwatches[(seedByte + 1) % sageStoneSwatches.count]
            return SpinePalette(
                base: sand,
                board: darken(sand, by: 0.08),
                ink: sumiInk,
                accent: deepCloth,
                obiBackground: nil,
                obiInk: nil,
                headband: deepCloth
            )
        }
    }

    private static func calmClothColor(_ color: UIColor) -> UIColor {
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return color }
        return UIColor(
            hue: h,
            saturation: min(0.46, max(0.16, s * 0.85)),
            brightness: min(0.42, max(0.20, b * 0.78)),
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

    private static func cachedSpineTexture(
        for book: Book,
        archetype: BookBindingArchetype,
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
        let key = "\(book.id.rawValue.uuidString)-\(archetype.rawValue)-\(Int(widthPt))x\(Int(heightPt))-\(colorTag)-\(progTag)-\(dark ? 1 : 0)-\(book.title.hashValue)" as NSString
        if let hit = spineTextureCache.object(forKey: key) {
            return hit
        }

        let size = CGSize(width: max(28, widthPt), height: max(120, heightPt))
        let format = UIGraphicsImageRendererFormat()
        // Oversampled @5x baking keeps fine Chinese strokes razor-sharp on curved 3D meshes
        format.scale = 5
        format.opaque = true

        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let cg = renderer.cgContext
            let rect = CGRect(origin: .zero, size: size)

            // 1. Base material fill
            palette.base.setFill()
            cg.fill(rect)

            // 2. Archetype editorial structure
            switch archetype {
            case .twoToneEditorial:
                palette.accent.setFill()
                cg.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.22))
                cg.setFillColor(UIColor.black.withAlphaComponent(0.12).cgColor)
                cg.fill(CGRect(x: 0, y: size.height * 0.22, width: size.width, height: 0.75))

            case .linenObi:
                if let obiBg = palette.obiBackground {
                    let obiY = size.height * 0.65
                    let obiH = size.height * 0.25
                    obiBg.setFill()
                    cg.fill(CGRect(x: 0, y: obiY, width: size.width, height: obiH))
                    // Subtle paper thickness catchlight & shadow on Obi band edges
                    cg.setFillColor(UIColor.white.withAlphaComponent(0.28).cgColor)
                    cg.fill(CGRect(x: 0, y: obiY, width: size.width, height: 0.75))
                    cg.setFillColor(UIColor.black.withAlphaComponent(0.22).cgColor)
                    cg.fill(CGRect(x: 0, y: obiY + obiH, width: size.width, height: 1.0))
                }

            case .clothRaisedBands:
                for frac in [CGFloat(0.09), 0.15, 0.85, 0.91] {
                    let y = size.height * frac
                    cg.setFillColor(UIColor.white.withAlphaComponent(0.14).cgColor)
                    cg.fill(CGRect(x: 0, y: y, width: size.width, height: 1.1))
                    cg.setFillColor(UIColor.black.withAlphaComponent(0.28).cgColor)
                    cg.fill(CGRect(x: 0, y: y + 1.1, width: size.width, height: 1.5))
                }

            case .classicHardcover:
                cg.setStrokeColor(palette.accent.withAlphaComponent(0.45).cgColor)
                cg.setLineWidth(0.75)
                cg.stroke(CGRect(x: 5, y: 12, width: size.width - 10, height: size.height - 26))

            case .ivoryArchival:
                cg.setFillColor(palette.accent.withAlphaComponent(0.55).cgColor)
                cg.fill(CGRect(x: size.width * 0.34, y: size.height - 16, width: size.width * 0.32, height: 1.5))

            case .warmSandPaper:
                cg.setFillColor(palette.ink.withAlphaComponent(0.18).cgColor)
                cg.fill(CGRect(x: 5, y: 12, width: size.width - 10, height: 0.6))
                cg.fill(CGRect(x: 5, y: size.height - 14, width: size.width - 10, height: 0.6))
            }

            // 3. Real photographed woven linen bookcloth texture multiplied into the spine
            //    (eliminates flat digital beige/color-block feel!)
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

            // 4. Baked side crevice occlusion + subtle French hinge grooves (0pt tight contact realism!)
            let edgeColors: [CGColor] = [
                UIColor.black.withAlphaComponent(0.32).cgColor,
                UIColor.black.withAlphaComponent(0.06).cgColor,
                UIColor.clear.cgColor,
                UIColor.clear.cgColor,
                UIColor.black.withAlphaComponent(0.06).cgColor,
                UIColor.black.withAlphaComponent(0.34).cgColor,
            ]
            let edgeLocs: [CGFloat] = [0.0, 0.08, 0.16, 0.84, 0.92, 1.0]
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: edgeColors as CFArray, locations: edgeLocs) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: 0), options: [])
            }
            cg.setFillColor(UIColor.black.withAlphaComponent(0.12).cgColor)
            cg.fill(CGRect(x: 2.5, y: 0, width: 0.65, height: size.height))
            cg.fill(CGRect(x: size.width - 3.15, y: 0, width: 0.65, height: size.height))

            // 5. Crisp vertical CJK or clockwise Latin title
            let textTop: CGFloat = switch archetype {
            case .twoToneEditorial: size.height * 0.27
            case .clothRaisedBands: size.height * 0.20
            default: 17
            }
            let textBottom: CGFloat = switch archetype {
            case .linenObi: size.height * 0.61
            case .clothRaisedBands: size.height * 0.81
            default: size.height - 22
            }
            let textRect = CGRect(
                x: 4,
                y: textTop,
                width: max(1, size.width - 8),
                height: max(16, textBottom - textTop)
            )
            drawSpineTitle(book.title, in: textRect, spineWidth: size.width, inkColor: palette.ink, cg: cg)

            // 6. Quiet reading progress hairline near foot (only if started)
            if progress > 0 {
                let trackW = max(10, size.width - 12)
                let clamped = min(1, max(0.08, progress))
                let trackY = size.height - 7
                cg.setFillColor(palette.ink.withAlphaComponent(0.18).cgColor)
                cg.fill(CGRect(x: (size.width - trackW) / 2, y: trackY, width: trackW, height: 1.8))
                cg.setFillColor(palette.ink.withAlphaComponent(0.68).cgColor)
                cg.fill(CGRect(x: (size.width - trackW) / 2, y: trackY, width: trackW * clamped, height: 1.8))
            }
        }

        guard let cgImage = image.cgImage,
              let tex = try? TextureResource(image: cgImage, options: .init(semantic: .color))
        else { return nil }
        spineTextureCache.setObject(tex, forKey: key)
        return tex
    }

    private static func drawSpineTitle(
        _ title: String,
        in rect: CGRect,
        spineWidth: CGFloat,
        inkColor: UIColor,
        cg: CGContext
    ) {
        switch BookSpineTextOrientation.orientation(for: title) {
        case .verticalUpright:
            let display = BookSpineTextOrientation.verticalDisplayTitle(for: title)
            let tokens = tokenizeVertical(display)
            guard !tokens.isEmpty else { return }

            let fontSize: CGFloat = spineWidth >= 36 ? 13.6 : 12.4
            let opticalWeight = UIFont.Weight(rawValue: 0.06)
            let font = UIFont.systemFont(ofSize: fontSize, weight: opticalWeight)
            let compactFont = UIFont.systemFont(ofSize: max(9.6, fontSize - 2.0), weight: opticalWeight)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: inkColor]
            let compactAttrs: [NSAttributedString.Key: Any] = [.font: compactFont, .foregroundColor: inkColor]

            let step = fontSize + 2.0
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
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12, weight: .regular),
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

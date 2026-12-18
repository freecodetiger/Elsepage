import AppInfrastructure
import CoreGraphics
import CoreText
import Foundation
import LibraryCore
import Metal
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

    /// Per-book mip chains are much larger than the thin spine textures.
    private static let printCache: NSCache<NSString, TextureResource> = {
        let cache = NSCache<NSString, TextureResource>()
        cache.countLimit = 3
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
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
        automaticColorPreset: BookSpineColorPreset,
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
            automaticPreset: automaticColorPreset
        )

        let root = Entity()
        root.name = "book:\(book.id.rawValue.uuidString)"

        // 1. Curved cylindrical front spine face with baked @5x editorial CJK typography + linen normal
        let crownBulge = min(0.0016, w * 0.045)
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
                var sampler = MaterialParameters.Texture.Sampler()
                sampler.modify {
                    $0.minFilter = .linear
                    $0.magFilter = .linear
                    $0.mipFilter = .linear
                    $0.maxAnisotropy = 8
                }
                spineMat.baseColor = .init(tint: .white, texture: .init(tex, sampler: sampler))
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
        leftBoard.name = "frontBoard"
        root.addChild(leftBoard)

        let rightBoard = ModelEntity(mesh: sideBoardMesh, materials: [boardMat])
        rightBoard.position = SIMD3(w / 2 - boardThickness / 2, h / 2, 0)
        root.addChild(rightBoard)

        // 3. Recessed warm cream paper page-block
        let pageW = max(0.004, w - boardThickness * 2.05)
        let pageH = max(0.02, h - 0.0044)
        let pageD = d - 0.0045
        let pageMesh = MeshResource.generateBox(size: [pageW, pageH, pageD], cornerRadius: 0.00065)
        let pageEntity = ModelEntity(mesh: pageMesh, materials: [BookcasePBRTextures.pageBlockMaterial()])
        pageEntity.position = SIMD3(0, pageH / 2 + 0.0018, -0.0018)
        pageEntity.name = "paper"
        root.addChild(pageEntity)

        // 4. Tiny woven cloth headband tucked right behind the top of the spine crown
        let headbandMesh = MeshResource.generateBox(size: [pageW * 0.94, 0.0024, 0.0038], cornerRadius: 0.0008)
        var headMat = PhysicallyBasedMaterial()
        headMat.baseColor = .init(tint: palette.headband)
        headMat.roughness = .init(floatLiteral: 0.90)
        let headband = ModelEntity(mesh: headbandMesh, materials: [headMat])
        headband.position = SIMD3(0, h - 0.0028, d / 2 - 0.0024)
        root.addChild(headband)

        let tailband = ModelEntity(mesh: headbandMesh, materials: [headMat])
        tailband.position = SIMD3(0, 0.002, d / 2 - 0.0024)
        root.addChild(tailband)

        // 5. Hit-testing collision box covering the full book volume
        let shape = ShapeResource.generateBox(size: [w, h, d + crownBulge])
            .offsetBy(translation: SIMD3(0, h / 2, crownBulge / 2))
        root.components.set(CollisionComponent(shapes: [shape]))

        return root
    }

    /// Local +Z is the spine. Viewed from -X, a reader sees +Z on their
    /// right. Both thumbnail and print use the same board and UV convention.
    static func preparePickup(
        entity: Entity, book: Book, model: LibraryModel, width: Float, height: Float
    ) async {
        guard !Task.isCancelled, width > 0, height > 0 else { return }
        let key = "\(book.id.rawValue):\(height):\(book.title):\(book.author ?? "")" as NSString
        let style = resolveBinding(for: book, custom: model.appearance(for: book.id).binding)
        let cloth = style == .clothRaisedBands || style == .classicFrame
        let details = Entity()
        details.name = "pickupDetails"
        entity.findEntity(named: details.name)?.removeFromParent()
        entity.addChild(details)

        func display(_ texture: TextureResource) {
            guard !Task.isCancelled, details.parent === entity else { return }
            let aspect = Float(texture.width) / Float(max(1, texture.height))
            guard let mesh = makePrintMesh(width: width, height: height, aspect: aspect) else { return }
            var sampler = MaterialParameters.Texture.Sampler()
            sampler.modify {
                $0.minFilter = .linear
                $0.magFilter = .linear
                $0.mipFilter = .linear
                $0.maxAnisotropy = 8
                $0.sAddressMode = .clampToEdge
                $0.tAddressMode = .clampToEdge
            }
            var material = PhysicallyBasedMaterial()
            material.baseColor = .init(tint: .white, texture: .init(texture, sampler: sampler))
            material.roughness = .init(floatLiteral: cloth ? 0.84 : 0.54)
            material.specular = .init(floatLiteral: cloth ? 0.08 : 0.22)
            if cloth, let normal = BookcasePBRTextures.clothNormalTexture() {
                material.normal = .init(texture: .init(normal))
            }
            details.children.first?.removeFromParent()
            details.addChild(ModelEntity(mesh: mesh, materials: [material]))
        }

        if let cached = printCache.object(forKey: key) {
            display(cached)
            return
        }

        let options = TextureResource.CreateOptions(semantic: .color, mipmapsMode: .allocateAndGenerateAll)
        async let artwork = model.pickupArtwork(for: book)
        let thumbnail = model.cover(for: book)
        if let thumbnail, thumbnail.imageOrientation == .up, let image = thumbnail.cgImage,
           let preview = try? await TextureResource(image: image, options: options) {
            display(preview)
        }
        let original = await artwork
        guard !Task.isCancelled, details.parent === entity, model.booksByID[book.id] != nil else { return }
        guard let printImage = await PickupPrint.image(
            artwork: original ?? thumbnail, title: book.title, author: book.author,
            seed: ElsepageBookCoverMetrics.seed(for: book.id.rawValue),
            aspect: CGFloat(bookDepthMeters / height)
        ), !Task.isCancelled,
        let texture = try? await TextureResource(image: printImage, options: options),
        !Task.isCancelled, details.parent === entity else { return }
        // RGBA8 plus the full mip pyramid. Retry transient or missing artwork
        // next time instead of pinning a low-resolution substitute.
        if original != nil {
            printCache.setObject(texture, forKey: key, cost: texture.width * texture.height * 16 / 3)
        }
        display(texture)
    }

    /// A pressed hinge in the jacket catches the moving key light. Keep the
    /// image inside the board without stretching or cutting off title glyphs.
    /// Clamped sampling carries the print's edge colour through the bleed.
    private static func makePrintMesh(width: Float, height: Float, aspect: Float) -> MeshResource? {
        let inset: Float = 0.0009
        let span = bookDepthMeters - 2 * inset
        let faceHeight = height - 2 * inset
        let ratio = span / faceHeight
        let uScale = max(1, ratio / max(0.01, aspect))
        let vScale = max(1, aspect / ratio)
        // Distance from the right edge, surface relief, in millimetres.
        let profile: [(Float, Float)] = [
            (span * 1000, 0.08), (span * 1000 - 1, 0.36), (9, 0.36),
            (7, 0.36), (6, 0.19), (5.5, 0.08), (5, 0.08), (4.5, 0.19),
            (3.5, 0.36), (1, 0.36), (0, 0.08)
        ]
        let strip = profile.map { SIMD3<Float>(-width / 2 - $0.1 * 0.001, 0, span / 2 - $0.0 * 0.001) }
        var vertices: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var coordinates: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for (index, point) in strip.enumerated() {
            let tangent = strip[min(index + 1, strip.count - 1)] - strip[max(index - 1, 0)]
            let normal = simd_normalize(simd_cross(tangent, SIMD3<Float>(0, 1, 0)))
            for v: Float in [0, 1] {
                vertices.append(point + SIMD3(0, inset + v * faceHeight, 0))
                normals.append(normal)
                coordinates.append(SIMD2(0.5 + point.z / span * uScale, 0.5 + (v - 0.5) * vScale))
            }
            if index > 0 {
                let i = UInt32(index * 2)
                indices.append(contentsOf: [i - 2, i, i + 1, i - 2, i + 1, i - 1])
            }
        }
        var mesh = MeshDescriptor(name: "right-bound-jacket")
        mesh.positions = MeshBuffer(vertices)
        mesh.normals = MeshBuffer(normals)
        mesh.textureCoordinates = MeshBuffer(coordinates)
        mesh.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [mesh])
    }

    /// Renders a live 2D `UIImage` preview of a book's spine for the customization sheet.
    static func previewSpineImage(
        for book: Book,
        appearance: BookSpineAppearance,
        automaticColorPreset: BookSpineColorPreset,
        progress: Double
    ) -> UIImage {
        let resolvedBinding = resolveBinding(for: book, custom: appearance.binding)
        let resolvedFont = resolveFontPreset(for: book, custom: appearance.font)
        let palette = resolvePalette(
            for: book,
            binding: resolvedBinding,
            colorPreset: appearance.color,
            automaticPreset: automaticColorPreset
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

    /// Authoritative swatch preview color directly from `BookSpineSwatchSpec` (single source of truth).
    static func swatchColor(for preset: BookSpineColorPreset) -> UIColor {
        uiColor(BookSpineSwatchSpec.spec(for: preset).base)
    }

    private static func uiColor(_ rgb: BookSpineRGB, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: alpha)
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

    @MainActor
    final class WovenRibbon {
        struct Vertex {
            var point: SIMD3<Float>
            var normal: SIMD3<Float>
            var uv: SIMD2<Float>
        }
        let entity: ModelEntity
        private let mesh: LowLevelMesh
        private var path: ShelfRibbon
        private var lastPin: SIMD3<Float>?
        private let columns = 9
        private var lastCount = 0
        private var lastPoints: [SIMD3<Float>] = []

        init(width: Float, height: Float, depth: Float, lip: Float, progress: Double, dark: Bool) throws {
            path = ShelfRibbon(width: width, height: height, depth: depth, lip: lip, progress: progress)
            var descriptor = LowLevelMesh.Descriptor()
            descriptor.vertexCapacity = 60 * columns
            descriptor.vertexAttributes = [
                .init(semantic: .position, format: .float3, offset: 0),
                .init(semantic: .normal, format: .float3, offset: 16),
                .init(semantic: .uv0, format: .float2, offset: 32)
            ]
            descriptor.vertexLayouts = [.init(bufferIndex: 0, bufferStride: MemoryLayout<Vertex>.stride)]
            descriptor.indexType = .uint32
            descriptor.indexCapacity = 59 * (columns - 1) * 6
            mesh = try LowLevelMesh(descriptor: descriptor)
            var material = BookcasePBRTextures.silkRibbonMaterial(dark: dark)
            material.faceCulling = .none
            entity = ModelEntity(mesh: try MeshResource(from: mesh), materials: [material])
            mesh.withUnsafeMutableIndices { raw in
                let buffer = raw.bindMemory(to: UInt32.self)
                var cursor = 0
                for row in 1..<60 {
                    for col in 1..<columns {
                        let d = UInt32(row * columns + col)
                        let b = d - UInt32(columns)
                        for i in [b - 1, d - 1, d, b - 1, d, b] {
                            buffer[cursor] = i
                            cursor += 1
                        }
                    }
                }
            }
            draw()
        }

        func update(transform: Transform, slide: Float, dt: Float) {
            entity.transform = transform
            let pin = transform.translation + transform.rotation.act(path.points[24] * transform.scale)
            let speed = dt > 0 ? (pin - (lastPin ?? pin)) / dt : .zero
            lastPin = pin
            path.update(rotation: transform.rotation, speed: speed, slide: slide, dt: dt)
            draw()
        }

        private func draw() {
            let points = path.points
            guard points != lastPoints else { return }
            lastPoints = points
            mesh.withUnsafeMutableBytes(bufferIndex: 0) { raw in
                let vertices = raw.bindMemory(to: Vertex.self)
                var arc: Float = 0
                for i in points.indices {
                    if i > 0 { arc += simd_distance(points[i], points[i - 1]) }
                    let delta = points[min(points.count - 1, i + 1)] - points[max(0, i - 1)]
                    let tangent = simd_length(delta) > 0.00001 ? simd_normalize(delta) : SIMD3<Float>(0,-1,0)
                    let turn = min(1, max(0, Float(i - 20) / 4))
                    let angle = Float.pi / 2 * (1 - turn) + 0.85 * min(1, max(0, -points[i].y / 0.022)) * turn
                    let axis = SIMD3<Float>(cos(angle), 0, sin(angle))
                    let normal = simd_normalize(simd_cross(tangent, axis))
                    let side = simd_cross(normal, tangent)
                    for j in 0..<columns {
                        let u = Float(j) / Float(columns - 1)
                        let x = u * 2 - 1
                        let hem: Float = abs(x) == 0.75 ? 0.00012 : 0
                        let crown = 0.00028 * (1 - x * x) + hem
                        var pos = points[i] + side * (x * 0.0026) + normal * crown
                        if i == points.count - 1 { pos += tangent * (abs(x) * 0.0025) }
                        let n = simd_normalize(normal + side * (x * 0.23))
                        vertices[i * columns + j] = Vertex(point: pos, normal: n, uv: [u, arc / 0.012])
                    }
                }
            }
            let count = (points.count - 1) * (columns - 1) * 6
            if lastCount != count {
                lastCount = count
                let box = BoundingBox(min: [-0.35,-0.35,-0.35], max: [0.35,0.35,0.35])
                mesh.parts.replaceAll([.init(indexOffset: 0, indexCount: count, topology: .triangle, materialIndex: 0, bounds: box)])
            }
        }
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
        let isLightSurface: Bool
    }

    /// Resolves every book into one of our 12 calibrated heritage swatches (honoring explicit
    /// user overrides first, then real cover-derived color classification) with guaranteed
    /// WCAG AAA (>= 7.2:1) title ink contrast across all bindings.
    private static func resolvePalette(
        for book: Book,
        binding: BookSpineBindingStyle,
        colorPreset: BookSpineColorPreset,
        automaticPreset: BookSpineColorPreset
    ) -> SpinePalette {
        let seed0 = Int(book.id.rawValue.uuid.0)
        let seed6 = Int(book.id.rawValue.uuid.6)

        let resolvedPreset: BookSpineColorPreset = {
            if colorPreset != .automatic { return colorPreset }
            if automaticPreset != .automatic { return automaticPreset }
            return BookSpineColorClassifier.fallbackPreset(for: book.id)
        }()

        let spec = BookSpineSwatchSpec.spec(for: resolvedPreset)
        let baseColor = uiColor(spec.base)
        let inkColor = uiColor(spec.resolvedInk(for: binding), alpha: 0.96)
        let creamAccent = uiColor(BookSpineSwatchSpec.creamInk)
        let goldAccent = uiColor(BookSpineSwatchSpec.antiqueGoldInk)

        let deepBandAccents: [BookSpineColorPreset] = [
            .terracotta, .slateIndigo, .dustyBurgundy, .mossSage, .celadonTeal, .charcoalUmber,
        ]
        let lightBandAccents: [BookSpineColorPreset] = [
            .warmIvory, .rawLinen,
        ]

        let contrastBandColor: UIColor = {
            if spec.isLightSurface {
                return swatchColor(for: deepBandAccents[(seed0 + seed6) % deepBandAccents.count])
            } else {
                return swatchColor(for: lightBandAccents[(seed0 + seed6) % lightBandAccents.count])
            }
        }()

        // Frame & decorative hairlines stay crisp and harmonious with the resolved ink.
        let decorativeAccent: UIColor = {
            if spec.isLightSurface {
                return binding == .classicFrame ? inkColor : contrastBandColor
            } else {
                return spec.goldInk != nil ? goldAccent : creamAccent
            }
        }()

        return SpinePalette(
            base: baseColor,
            board: darken(baseColor, by: spec.isLightSurface ? 0.08 : 0.05),
            ink: inkColor,
            accent: decorativeAccent,
            obiBackground: binding == .slimObi ? contrastBandColor : nil,
            headband: spec.isLightSurface ? contrastBandColor : creamAccent,
            isLightSurface: spec.isLightSurface
        )
    }

    private static func darken(_ color: UIColor, by amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return color }
        return UIColor(red: max(0, r - amount), green: max(0, g - amount), blue: max(0, b - amount), alpha: a)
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

            // 3. Real photographed woven linen bookcloth texture multiplied into every spine.
            //    CRITICAL: Must use `draw(in:blendMode:alpha:)` — plain `UIImage.draw(in:)`
            //    resets CGContext to `.normal` / `alpha = 1.0` and wipes out the entire spine!
            if let linen = BookcasePBRTextures.linenGrainImage() {
                linen.draw(
                    in: CGRect(x: 0, y: 0, width: max(size.width, 72), height: max(size.height, 220)),
                    blendMode: .multiply,
                    alpha: palette.isLightSurface ? 0.72 : 0.65
                )
            } else {
                cg.saveGState()
                cg.setAlpha(0.28)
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
            // Delicate letterpress ink reinforcement for thin calligraphic strokes (WenKai & Songti)
            // so vertical titles remain razor-sharp over 3D woven linen texture without blurring.
            let usesLetterpressReinforce = (fontPreset == .wenkai || fontPreset == .songti || fontPreset == .automatic)
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: inkColor]
            var compactAttrs: [NSAttributedString.Key: Any] = [.font: compactFont, .foregroundColor: inkColor]
            if usesLetterpressReinforce {
                attrs[.strokeColor] = inkColor
                attrs[.strokeWidth] = NSNumber(value: -1.3)
                compactAttrs[.strokeColor] = inkColor
                compactAttrs[.strokeWidth] = NSNumber(value: -1.1)
            }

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
}

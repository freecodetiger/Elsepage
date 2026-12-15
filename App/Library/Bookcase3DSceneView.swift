import LibraryCore
import RealityKit
import SwiftUI
import UIKit

/// RealityKit PBR 3D multi-tier wooden library bookcase hosted in a non-AR `ARView`
/// with a transparent native `UIScrollView` synchronized 1:1 to the 3D camera height.
/// Delivers true single-point perspective (top shelves seen slightly from below,
/// bottom shelves revealing cream page-block tops & sunlit oak floors), real PBR oak/walnut
/// normals & roughness, baked shelf-cavity AO, gravity-obeying draped silk ribbon bookmark,
/// brushed brass bookends, and real 3D empty slots during optical depth-of-field pull-out.
struct Bookcase3DSceneView: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Bindable var model: LibraryModel
    /// Explicit observed snapshots passed from `LibraryView.body` so SwiftUI always
    /// invokes `updateUIView` immediately whenever cover colors, custom spine styles,
    /// layout rows, highlights, or reading progress change.
    let layoutSnapshot: BookcaseLayout
    let coverColorsSnapshot: [BookID: BookSpineColorPreset]
    let appearancesSnapshot: [BookID: BookSpineAppearance]
    let progressSnapshot: [BookID: Double]
    let highlightToken: UUID?
    let focusedBookID: BookID?
    let viewportSize: CGSize
    let onSelectBook: (Book, CGRect) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelectBook: onSelectBook)
    }

    func makeUIView(context: Context) -> Bookcase3DHostView {
        let host = Bookcase3DHostView()
        context.coordinator.attach(to: host)
        return host
    }

    func updateUIView(_ host: Bookcase3DHostView, context: Context) {
        context.coordinator.onSelectBook = onSelectBook
        context.coordinator.reduceMotion = reduceMotion
        context.coordinator.sync(
            model: model,
            focusedBookID: focusedBookID,
            viewportSize: viewportSize,
            dark: colorScheme == .dark
        )
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onSelectBook: (Book, CGRect) -> Void
        var reduceMotion: Bool = false

        private weak var host: Bookcase3DHostView?
        private var rootAnchor = AnchorEntity(world: .zero)
        private var bookcaseEntity = Entity()
        private var cameraEntity = PerspectiveCamera()
        private var sunLightEntity = DirectionalLight()
        private var fillLightEntity = DirectionalLight()
        private var lampSpotEntity = SpotLight()

        private var bookEntities: [BookID: Entity] = [:]
        private var bookShadowEntities: [BookID: Entity] = [:]
        private var bookBoundsLocal: [BookID: (width: Float, height: Float)] = [:]
        private var ribbonEntity: Entity?
        private var highlightMarkerEntity: Entity?

        private var currentBooksByID: [BookID: Book] = [:]
        private var currentLayout: BookcaseLayout = BookcaseLayout()
        private var lastBuiltSignature: BuildSignature?
        private var lastAppliedDark: Bool?
        private var lastHighlightToken: UUID?
        private var hasPerformedInitialScroll = false
        private var highlightClearTask: Task<Void, Never>?
        private var iblLoadTask: Task<Void, Never>?
        private var systemFontVersion: Int = 0
        private var lastSyncedModel: LibraryModel?
        private var lastSyncedViewport: CGSize = .zero
        private var lastSyncedFocusedID: BookID?

        // Physical bookcase dimensions in SI meters (1 pt == 1 mm)
        private let compartmentHeight: Float = 0.212
        private let plankThickness: Float = 0.015
        private let sideStileWidth: Float = 0.016
        private let cabinetDepth: Float = 0.192
        private let plankFrontZ: Float = 0.096
        private let bookInsetFromFrontLip: Float = 0.020
        private let topCrownHeight: Float = 0.082
        private let verticalFOVDegrees: Float = 45.0

        private var tierStep: Float { compartmentHeight + plankThickness }
        private var innerWidthMeters: Float = 0.354
        private var totalCabinetWidth: Float { innerWidthMeters + sideStileWidth * 2 }
        private var cameraDistanceFromFront: Float = 0.98
        private var ptsPerMeter: CGFloat = 1000
        private var initialCameraY: Float = -0.34
        private var displayedTierCount: Int = 3

        private struct BuildSignature: Equatable {
            let rows: [[BookID]]
            let bookStamps: [String]
            let lastReadID: BookID?
            let highlightedID: BookID?
            let dark: Bool
            let usableWidthBucket: Int
            let fontVersion: Int
        }

        init(onSelectBook: @escaping (Book, CGRect) -> Void) {
            self.onSelectBook = onSelectBook
        }

        func attach(to host: Bookcase3DHostView) {
            self.host = host
            host.scrollView.delegate = self

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.cancelsTouchesInView = false
            host.scrollView.addGestureRecognizer(tap)

            setupScene(in: host.arView)
            BookSpine3DAssets.prefetchOptionalSystemFontsIfNeeded { [weak self] in
                guard let self, let model = self.lastSyncedModel else { return }
                self.systemFontVersion += 1
                self.sync(
                    model: model,
                    focusedBookID: self.lastSyncedFocusedID,
                    viewportSize: self.lastSyncedViewport,
                    dark: self.lastAppliedDark ?? false
                )
            }
        }

        private func setupScene(in arView: ARView) {
            arView.contentScaleFactor = UIScreen.main.scale
            arView.renderOptions.insert(.disableMotionBlur)
            arView.renderOptions.insert(.disableAREnvironmentLighting)
            arView.renderOptions.insert(.disableDepthOfField)
            arView.renderOptions.insert(.disableGroundingShadows)

            cameraEntity.camera = PerspectiveCameraComponent(
                near: 0.05,
                far: 8.0,
                fieldOfViewInDegrees: verticalFOVDegrees,
                fieldOfViewOrientation: .vertical
            )
            rootAnchor.addChild(cameraEntity)
            rootAnchor.addChild(bookcaseEntity)

            // Main warm afternoon sunlight / study lamp casting crisp soft shadows into shelf cavities
            sunLightEntity.shadow = DirectionalLightComponent.Shadow(
                shadowProjection: .automatic(maximumDistance: 2.6),
                depthBias: 0.0014
            )
            rootAnchor.addChild(sunLightEntity)

            // Soft fill directional light (no shadow) keeping crevices velvety and readable
            fillLightEntity.shadow = nil
            rootAnchor.addChild(fillLightEntity)

            // Warm directional study lamp / diagonal afternoon sunbeam pool
            lampSpotEntity.shadow = nil
            rootAnchor.addChild(lampSpotEntity)

            arView.scene.addAnchor(rootAnchor)
        }

        func sync(
            model: LibraryModel,
            focusedBookID: BookID?,
            viewportSize: CGSize,
            dark: Bool
        ) {
            guard let host, viewportSize.width > 10, viewportSize.height > 10 else { return }

            let usablePt = BookSpineMetrics.usableRowWidth(forViewportWidth: Double(viewportSize.width))
            model.reconcileBookcaseLayout(usableWidth: usablePt)

            let lookup = model.booksByID
            currentBooksByID = lookup
            currentLayout = model.bookcaseLayout
            lastSyncedModel = model
            lastSyncedViewport = viewportSize
            lastSyncedFocusedID = focusedBookID

            // 1. Update lighting & backdrop if color scheme changed
            if lastAppliedDark != dark {
                lastAppliedDark = dark
                applyAtmosphere(in: host.arView, dark: dark)
            }

            // 2. Compute exact perspective camera distance so left/right wooden stiles
            //    frame the screen edges cleanly (matching 北极星图 1).
            innerWidthMeters = Float(usablePt) * BookSpine3DAssets.ptToMeters + 0.012
            updateCameraFraming(viewportSize: viewportSize)

            // 3. Rebuild 3D geometry only when books, layout, covers, highlight, or theme changed
            let stamps: [String] = model.bookcaseLayout.rows.flatMap { row in
                row.compactMap { id -> String? in
                    guard let b = lookup[id] else { return nil }
                    let prog = Int(((model.progress(for: b) ?? 0) * 20).rounded())
                    let autoColor = model.automaticColorPreset(for: b).rawValue
                    let app = model.appearance(for: id)
                    let appTag = "\(app.shape.rawValue)-\(app.binding.rawValue)-\(app.color.rawValue)-\(app.font.rawValue)"
                    return "\(id.description)-\(b.title.hashValue)-\(prog)-\(autoColor)-\(appTag)"
                }
            }
            let signature = BuildSignature(
                rows: model.bookcaseLayout.rows,
                bookStamps: stamps,
                lastReadID: model.lastReadBook?.id,
                highlightedID: model.highlightedBook?.bookID,
                dark: dark,
                usableWidthBucket: Int(usablePt.rounded()),
                fontVersion: systemFontVersion
            )

            if signature != lastBuiltSignature {
                lastBuiltSignature = signature
                rebuildBookcaseGeometry(
                    model: model,
                    usablePt: usablePt,
                    dark: dark
                )
                updateScrollContentSize(viewportSize: viewportSize)
                performInitialScrollIfNeeded(model: model, viewportSize: viewportSize)
            } else {
                updateScrollContentSize(viewportSize: viewportSize)
            }

            // 4. Instant O(1) toggle for extracted book + its floor contact shadow (leaves real 3D empty slot!)
            for (id, entity) in bookEntities {
                let visible = (id != focusedBookID)
                if entity.isEnabled != visible {
                    entity.isEnabled = visible
                }
                if let shadow = bookShadowEntities[id], shadow.isEnabled != visible {
                    shadow.isEnabled = visible
                }
            }
            if let ribbonEntity {
                ribbonEntity.isEnabled = (model.lastReadBook?.id != focusedBookID)
            }

            // 5. Handle search-locate or new-import scroll + highlight auto-dismiss
            if let highlight = model.highlightedBook, highlight.token != lastHighlightToken {
                lastHighlightToken = highlight.token
                scrollToBook(highlight.bookID, viewportSize: viewportSize, animated: !reduceMotion)
                scheduleHighlightDismiss(model: model, token: highlight.token)
            }

            // Trigger lazy cover color sampling for visible books
            for book in model.books {
                if model.cover(for: book) == nil {
                    Task { @MainActor in
                        await model.loadCover(for: book)
                    }
                }
            }
        }

        // MARK: - Lighting & Atmosphere

        private func applyAtmosphere(in arView: ARView, dark: Bool) {
            // Deep mahogany backdrop matching the cabinet timber seamlessly
            arView.environment.background = .color(
                dark
                    ? UIColor(red: 0.08, green: 0.04, blue: 0.03, alpha: 1)
                    : UIColor(red: 0.13, green: 0.06, blue: 0.04, alpha: 1)
            )

            if dark {
                // Evening 2600K Warm Reading Lamp on Smoked Oxblood Mahogany
                sunLightEntity.light.color = UIColor(red: 1.0, green: 0.84, blue: 0.62, alpha: 1)
                sunLightEntity.light.intensity = 1800
                sunLightEntity.orientation = simd_quatf(angle: -.pi * 0.17, axis: [1, 0, 0])
                    * simd_quatf(angle: -.pi * 0.14, axis: [0, 1, 0])

                fillLightEntity.light.color = UIColor(red: 0.96, green: 0.86, blue: 0.74, alpha: 1)
                fillLightEntity.light.intensity = 340
                fillLightEntity.orientation = simd_quatf(angle: .pi * 0.06, axis: [1, 0, 0])
                    * simd_quatf(angle: .pi * 0.16, axis: [0, 1, 0])

                lampSpotEntity.light.color = UIColor(red: 1.0, green: 0.82, blue: 0.56, alpha: 1)
                lampSpotEntity.light.intensity = 2200
                lampSpotEntity.light.innerAngleInDegrees = 30
                lampSpotEntity.light.outerAngleInDegrees = 68
                lampSpotEntity.light.attenuationRadius = 2.8
                lampSpotEntity.orientation = simd_quatf(angle: -.pi * 0.16, axis: [1, 0, 0])
                    * simd_quatf(angle: -.pi * 0.10, axis: [0, 1, 0])
            } else {
                // Classic Private Study 2800K Warm Library Lighting on Open-Pore Matte Mahogany
                // Restrained specular avoids any plastic sheen while lighting archival spines vividly
                sunLightEntity.light.color = UIColor(red: 1.0, green: 0.92, blue: 0.80, alpha: 1)
                sunLightEntity.light.intensity = 2500
                sunLightEntity.orientation = simd_quatf(angle: -.pi * 0.15, axis: [1, 0, 0])
                    * simd_quatf(angle: .pi * 0.16, axis: [0, 1, 0])

                fillLightEntity.light.color = UIColor(red: 0.98, green: 0.92, blue: 0.84, alpha: 1)
                fillLightEntity.light.intensity = 580
                fillLightEntity.orientation = simd_quatf(angle: .pi * 0.05, axis: [1, 0, 0])
                    * simd_quatf(angle: -.pi * 0.16, axis: [0, 1, 0])

                lampSpotEntity.light.color = UIColor(red: 1.0, green: 0.90, blue: 0.75, alpha: 1)
                lampSpotEntity.light.intensity = 1500
                lampSpotEntity.light.innerAngleInDegrees = 36
                lampSpotEntity.light.outerAngleInDegrees = 74
                lampSpotEntity.light.attenuationRadius = 3.2
                lampSpotEntity.orientation = simd_quatf(angle: -.pi * 0.14, axis: [1, 0, 0])
                    * simd_quatf(angle: .pi * 0.14, axis: [0, 1, 0])
            }

            iblLoadTask?.cancel()
            iblLoadTask = Task { @MainActor [weak arView] in
                guard let arView else { return }
                if let env = await BookcasePBRTextures.studyIBL(dark: dark) {
                    guard !Task.isCancelled else { return }
                    arView.environment.lighting.resource = env
                    arView.environment.lighting.intensityExponent = dark ? 0.55 : 0.78
                }
            }
        }

        // MARK: - Camera Framing & 1:1 Native Scroll Sync

        private func updateCameraFraming(viewportSize: CGSize) {
            let aspect = Float(viewportSize.height / max(1, viewportSize.width))
            let halfVFOV = (verticalFOVDegrees * .pi / 180) * 0.5
            let tanHalfV = tan(halfVFOV)
            let tanHalfH = tanHalfV / aspect

            // Fit the full cabinet width (including left/right stiles) cleanly across the screen width
            let halfCabinetW = totalCabinetWidth * 0.5
            cameraDistanceFromFront = halfCabinetW / max(0.05, tanHalfH)

            let visibleHeightMeters = 2.0 * cameraDistanceFromFront * tanHalfV
            ptsPerMeter = viewportSize.height / CGFloat(visibleHeightMeters)

            // Position initial camera Y so the top cabinet crown sits right behind the top safe area
            initialCameraY = -(visibleHeightMeters * 0.5)
            cameraEntity.position.x = 0
            cameraEntity.position.z = plankFrontZ + cameraDistanceFromFront
            syncCameraToScrollOffset()
        }

        private func updateScrollContentSize(viewportSize: CGSize) {
            guard let host else { return }
            let cabinetTotalMeters = topCrownHeight + Float(displayedTierCount) * tierStep + 0.11
            let contentHeightPt = max(
                viewportSize.height + 1,
                CGFloat(cabinetTotalMeters) * ptsPerMeter
            )
            if abs(host.scrollView.contentSize.height - contentHeightPt) > 1 ||
               abs(host.scrollView.contentSize.width - viewportSize.width) > 1 {
                host.scrollView.contentSize = CGSize(width: viewportSize.width, height: contentHeightPt)
            }
            syncCameraToScrollOffset()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            syncCameraToScrollOffset()
        }

        private func syncCameraToScrollOffset() {
            guard let host else { return }
            let offsetY = host.scrollView.contentOffset.y
            let scrollMeters = Float(offsetY / max(1, ptsPerMeter))
            let camY = initialCameraY - scrollMeters
            cameraEntity.position.y = camY
            // Keep directional sun & warm study lamp cone tracking the visible shelves
            sunLightEntity.position = SIMD3(-0.24, camY + 0.34, plankFrontZ + 0.85)
            let isDark = lastAppliedDark ?? false
            lampSpotEntity.position = isDark
                ? SIMD3(0.20, camY + 0.42, plankFrontZ + 0.72)
                : SIMD3(-0.32, camY + 0.30, plankFrontZ + 0.78)
        }

        // MARK: - 3D Bookcase Geometry Construction

        private func rebuildBookcaseGeometry(
            model: LibraryModel,
            usablePt: Double,
            dark: Bool
        ) {
            bookcaseEntity.children.removeAll()
            bookEntities.removeAll()
            bookShadowEntities.removeAll()
            bookBoundsLocal.removeAll()
            ribbonEntity = nil
            highlightMarkerEntity = nil

            let wood = BookcasePBRTextures.woodMaterials(dark: dark)
            let rows = model.bookcaseLayout.rows
            let lookup = model.booksByID
            let lastReadID = model.lastReadBook?.id
            let highlightedID = model.highlightedBook?.bookID

            // Always render at least 3 full wooden tiers so the screen is a complete study bookcase
            displayedTierCount = max(3, rows.count)
            let totalStileHeight = topCrownHeight + Float(displayedTierCount) * tierStep + 0.16
            let backZ = plankFrontZ - cabinetDepth
            let tileM = BookcasePBRTextures.woodTileMeters

            // 1. Top Cabinet Crown Rail (front + shadowed underside)
            let crownSize = SIMD3<Float>(totalCabinetWidth, topCrownHeight, cabinetDepth)
            let crownMesh = makeMetricUVBoxMesh(size: crownSize, tileMeters: tileM)
                ?? MeshResource.generateBox(size: crownSize)
            let crown = ModelEntity(mesh: crownMesh, materials: [wood.plankFront])
            crown.position = SIMD3(0, -topCrownHeight / 2, plankFrontZ - cabinetDepth / 2)
            bookcaseEntity.addChild(crown)

            let undersidePlaneMesh = MeshResource.generatePlane(width: innerWidthMeters + 0.004, depth: cabinetDepth)
            let crownUnderside = ModelEntity(mesh: undersidePlaneMesh, materials: [wood.plankUnderside])
            crownUnderside.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
            crownUnderside.position = SIMD3(0, -topCrownHeight - 0.0004, plankFrontZ - cabinetDepth / 2)
            bookcaseEntity.addChild(crownUnderside)

            // 2. Left & Right Single Continuous Seamless Vertical-Grain Mahogany Side Stiles
            //    Built with soft chamfered inner-front edges (`2mm` bevel) so cabinet edges feel hand-rubbed, never razor-sharp.
            let stileSize = SIMD3<Float>(sideStileWidth, totalStileHeight, cabinetDepth + 0.004)
            let leftStileMesh = makeBeveledStileMesh(size: stileSize, tileMeters: tileM, bevelInnerRight: true)
                ?? makeMetricUVBoxMesh(size: stileSize, tileMeters: tileM)
                ?? MeshResource.generateBox(size: stileSize)
            let rightStileMesh = makeBeveledStileMesh(size: stileSize, tileMeters: tileM, bevelInnerRight: false)
                ?? makeMetricUVBoxMesh(size: stileSize, tileMeters: tileM)
                ?? MeshResource.generateBox(size: stileSize)

            let leftStile = ModelEntity(mesh: leftStileMesh, materials: [wood.sideStileFront])
            leftStile.position = SIMD3(
                -(innerWidthMeters / 2 + sideStileWidth / 2),
                -totalStileHeight / 2,
                plankFrontZ - cabinetDepth / 2 + 0.002
            )
            bookcaseEntity.addChild(leftStile)

            let rightStile = ModelEntity(mesh: rightStileMesh, materials: [wood.sideStileFront])
            rightStile.position = SIMD3(
                innerWidthMeters / 2 + sideStileWidth / 2,
                -totalStileHeight / 2,
                plankFrontZ - cabinetDepth / 2 + 0.002
            )
            bookcaseEntity.addChild(rightStile)

            // 3. Per-tier Recessed Wood Cavity + Soft-Beveled Plank + 0pt Tightly Packed 3D Books
            let backboardMesh = MeshResource.generatePlane(width: innerWidthMeters + 0.004, height: compartmentHeight + 0.004)
            let innerSideWallMesh = MeshResource.generatePlane(width: cabinetDepth + 0.002, height: compartmentHeight + 0.004)
            let shelfFloorMesh = MeshResource.generatePlane(width: innerWidthMeters + 0.004, depth: cabinetDepth - 0.0020)
            let plankSize = SIMD3<Float>(innerWidthMeters + 0.004, plankThickness, cabinetDepth)
            let plankMesh = makeBeveledFrontPlankMesh(size: plankSize, tileMeters: tileM, bevel: 0.0020)
                ?? makeMetricUVBoxMesh(size: plankSize, tileMeters: tileM)
                ?? MeshResource.generateBox(size: plankSize)
            let bookCenterZ = plankFrontZ - bookInsetFromFrontLip - BookSpine3DAssets.bookDepthMeters / 2

            for rowIdx in 0..<displayedTierCount {
                let tierTopY = -topCrownHeight - Float(rowIdx) * tierStep
                let floorTopY = tierTopY - compartmentHeight
                let plankCenterY = floorTopY - plankThickness / 2
                let midY = tierTopY - compartmentHeight / 2

                // Recessed vertical real-mahogany backboard (identical grain scale to side walls!)
                let backboard = ModelEntity(mesh: backboardMesh, materials: [wood.backboard])
                backboard.position = SIMD3(0, midY, backZ + 0.002)
                bookcaseEntity.addChild(backboard)

                // Dedicated recessed left & right inner side wall liners (UnlitMaterial with calibrated
                // warm mahogany + baked depth AO) extending right up to the front stile chamfer —
                // 100% immune to grazing-angle Fresnel milky grey washout!
                let leftInnerWall = ModelEntity(mesh: innerSideWallMesh, materials: [wood.innerSideWallLeft])
                leftInnerWall.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
                leftInnerWall.position = SIMD3(-innerWidthMeters / 2 + 0.0005, midY, plankFrontZ - cabinetDepth / 2 + 0.001)
                bookcaseEntity.addChild(leftInnerWall)

                let rightInnerWall = ModelEntity(mesh: innerSideWallMesh, materials: [wood.innerSideWallRight])
                rightInnerWall.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 1, 0])
                rightInnerWall.position = SIMD3(innerWidthMeters / 2 - 0.0005, midY, plankFrontZ - cabinetDepth / 2 + 0.001)
                bookcaseEntity.addChild(rightInnerWall)

                // Solid mahogany plank core + depth-shaded shelf floor top + deeply shadowed underside
                let plank = ModelEntity(mesh: plankMesh, materials: [wood.plankFront])
                plank.position = SIMD3(0, plankCenterY, plankFrontZ - cabinetDepth / 2)
                bookcaseEntity.addChild(plank)

                let floorTop = ModelEntity(mesh: shelfFloorMesh, materials: [wood.shelfFloor])
                floorTop.position = SIMD3(0, floorTopY + 0.0002, plankFrontZ - cabinetDepth / 2 - 0.0012)
                bookcaseEntity.addChild(floorTop)

                let plankBottom = ModelEntity(mesh: undersidePlaneMesh, materials: [wood.plankUnderside])
                plankBottom.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
                plankBottom.position = SIMD3(0, floorTopY - plankThickness - 0.0003, plankFrontZ - cabinetDepth / 2 - 0.0012)
                bookcaseEntity.addChild(plankBottom)

                guard rows.indices.contains(rowIdx) else { continue }
                let rowBooks = rows[rowIdx].compactMap { lookup[$0] }
                guard !rowBooks.isEmpty else { continue }

                // Narrow-screen safety scale clamp honoring each book's custom shape width
                let rawWidthPt = rowBooks.reduce(0.0) { $0 + BookSpineMetrics.width(for: $1, appearance: model.appearance(for: $1.id)) }
                let maxBookSpanMeters = innerWidthMeters - 0.008
                let rawSpanMeters = Float(rawWidthPt) * BookSpine3DAssets.ptToMeters
                let fitScale: Float = rawSpanMeters > maxBookSpanMeters && rawSpanMeters > 0
                    ? (maxBookSpanMeters / rawSpanMeters)
                    : 1.0

                // Pack books 0mm tightly from left inner wall rightward, resting 100% FLUSH on floorTopY
                // with authentic ±2.8mm micro Z-axis depth stagger (zero laser-flat CG alignment!)
                var cursorX = -innerWidthMeters / 2 + 0.004
                for book in rowBooks {
                    let appearance = model.appearance(for: book.id)
                    let w = Float(BookSpineMetrics.width(for: book, appearance: appearance)) * BookSpine3DAssets.ptToMeters * fitScale
                    let h = Float(BookSpineMetrics.height(for: book, appearance: appearance)) * BookSpine3DAssets.ptToMeters
                    let zUnit = Float(book.id.rawValue.uuid.4) / 255.0 - 0.5
                    let zStagger = zUnit * 0.0056 // ±2.8 mm natural organic depth stagger
                    let thisBookZ = bookCenterZ + zStagger

                    let entity = BookSpine3DAssets.makeBookEntity(
                        book: book,
                        appearance: appearance,
                        widthMeters: w,
                        heightMeters: h,
                        automaticColorPreset: model.automaticColorPreset(for: book),
                        progress: model.progress(for: book) ?? 0,
                        dark: dark
                    )
                    let centerX = cursorX + w / 2
                    entity.position = SIMD3(centerX, floorTopY + 0.0003, thisBookZ)
                    bookcaseEntity.addChild(entity)
                    bookEntities[book.id] = entity
                    bookBoundsLocal[book.id] = (w, h)

                    // Velvety soft floor contact shadow grounding every single book firmly on the mahogany plank
                    let floorShadow = BookSpine3DAssets.makeFloorContactShadowEntity(
                        width: w + 0.010,
                        depth: BookSpine3DAssets.bookDepthMeters + 0.022
                    )
                    floorShadow.position = SIMD3(centerX, floorTopY + 0.0005, thisBookZ + 0.005)
                    bookcaseEntity.addChild(floorShadow)
                    bookShadowEntities[book.id] = floorShadow

                    // Last-read book: draped 3D silk ribbon bookmark along right edge margin (zero title overlap!)
                    if book.id == lastReadID,
                       let ribbon = BookSpine3DAssets.makeDrapedSilkRibbonEntity(
                           bookWidth: w,
                           bookHeight: h,
                           plankFrontZ: plankFrontZ - thisBookZ,
                           plankThickness: plankThickness,
                           dark: dark
                       ) {
                        ribbon.position = SIMD3(centerX, floorTopY + 0.0003, thisBookZ)
                        bookcaseEntity.addChild(ribbon)
                        ribbonEntity = ribbon
                    }

                    // Search-located / newly imported indicator arrow perched right above top crown
                    if book.id == highlightedID {
                        let marker = makeHighlightArrowEntity(dark: dark)
                        marker.position = SIMD3(centerX, floorTopY + h + 0.011, plankFrontZ - 0.014)
                        bookcaseEntity.addChild(marker)
                        highlightMarkerEntity = marker
                    }

                    cursorX += w + 0.0003
                }

                // Antique dark brushed-bronze L-shaped bookend on partially filled shelves
                let remainingMeters = (innerWidthMeters / 2 - 0.004) - cursorX
                if remainingMeters >= 0.026 {
                    let bookend = BookSpine3DAssets.makeBrassBookendEntity()
                    bookend.position = SIMD3(cursorX + 0.0006, floorTopY + 0.0003, bookCenterZ + 0.004)
                    bookcaseEntity.addChild(bookend)
                }
            }

            // Subtle lower skirting backboard below last shelf so bottom scroll rubber-band looks finished
            let skirtH: Float = 0.16
            let skirtMesh = MeshResource.generatePlane(width: innerWidthMeters + 0.004, height: skirtH)
            let skirt = ModelEntity(mesh: skirtMesh, materials: [wood.backboard])
            let bottomPlankY = -topCrownHeight - Float(displayedTierCount) * tierStep
            skirt.position = SIMD3(0, bottomPlankY - skirtH / 2, backZ + 0.002)
            bookcaseEntity.addChild(skirt)
        }

        /// Builds a crisp 6-face box mesh whose UVs are mapped directly in physical SI meters
        /// (`1 UV unit == tileMeters`), guaranteeing identical wood grain density on narrow
        /// 16mm stiles, deep 192mm side walls, and wide 366mm horizontal planks.
        private func makeMetricUVBoxMesh(size: SIMD3<Float>, tileMeters: Float) -> MeshResource? {
            let hx = size.x * 0.5
            let hy = size.y * 0.5
            let hz = size.z * 0.5
            let invTile = 1.0 / max(0.01, tileMeters)
            let uX = size.x * invTile
            let uY = size.y * invTile
            let uZ = size.z * invTile

            var positions: [SIMD3<Float>] = []
            var normals: [SIMD3<Float>] = []
            var uvs: [SIMD2<Float>] = []
            var indices: [UInt32] = []

            func addQuad(
                _ p0: SIMD3<Float>, _ p1: SIMD3<Float>, _ p2: SIMD3<Float>, _ p3: SIMD3<Float>,
                normal: SIMD3<Float>,
                uvWidth: Float, uvHeight: Float
            ) {
                let base = UInt32(positions.count)
                positions.append(contentsOf: [p0, p1, p2, p3])
                normals.append(contentsOf: [normal, normal, normal, normal])
                uvs.append(contentsOf: [
                    SIMD2(0, 0),
                    SIMD2(uvWidth, 0),
                    SIMD2(uvWidth, uvHeight),
                    SIMD2(0, uvHeight),
                ])
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }

            // +Z Front
            addQuad(
                SIMD3(-hx, -hy, hz), SIMD3(hx, -hy, hz), SIMD3(hx, hy, hz), SIMD3(-hx, hy, hz),
                normal: SIMD3(0, 0, 1), uvWidth: uX, uvHeight: uY
            )
            // -Z Back
            addQuad(
                SIMD3(hx, -hy, -hz), SIMD3(-hx, -hy, -hz), SIMD3(-hx, hy, -hz), SIMD3(hx, hy, -hz),
                normal: SIMD3(0, 0, -1), uvWidth: uX, uvHeight: uY
            )
            // +X Right (inner side of left stile)
            addQuad(
                SIMD3(hx, -hy, hz), SIMD3(hx, -hy, -hz), SIMD3(hx, hy, -hz), SIMD3(hx, hy, hz),
                normal: SIMD3(1, 0, 0), uvWidth: uZ, uvHeight: uY
            )
            // -X Left (inner side of right stile)
            addQuad(
                SIMD3(-hx, -hy, -hz), SIMD3(-hx, -hy, hz), SIMD3(-hx, hy, hz), SIMD3(-hx, hy, -hz),
                normal: SIMD3(-1, 0, 0), uvWidth: uZ, uvHeight: uY
            )
            // +Y Top (horizontal shelf floor — grain runs along X)
            addQuad(
                SIMD3(-hx, hy, hz), SIMD3(hx, hy, hz), SIMD3(hx, hy, -hz), SIMD3(-hx, hy, -hz),
                normal: SIMD3(0, 1, 0), uvWidth: uX, uvHeight: uZ
            )
            // -Y Bottom (shelf underside — grain runs along X)
            addQuad(
                SIMD3(-hx, -hy, -hz), SIMD3(hx, -hy, -hz), SIMD3(hx, -hy, hz), SIMD3(-hx, -hy, hz),
                normal: SIMD3(0, -1, 0), uvWidth: uX, uvHeight: uZ
            )

            var desc = MeshDescriptor(name: "metric-uv-box")
            desc.positions = MeshBuffer(positions)
            desc.normals = MeshBuffer(normals)
            desc.textureCoordinates = MeshBuffer(uvs)
            desc.primitives = .triangles(indices)
            return try? MeshResource.generate(from: [desc])
        }

        /// Horizontal shelf plank with softly chamfered top-front & bottom-front wood bevels
        /// (`~2mm`) so light rolls gently across the front plank lip instead of hard 90° CG edges.
        private func makeBeveledFrontPlankMesh(size: SIMD3<Float>, tileMeters: Float, bevel: Float) -> MeshResource? {
            let hx = size.x * 0.5
            let hy = size.y * 0.5
            let hz = size.z * 0.5
            let b = min(bevel, hy * 0.38)
            let invTile = 1.0 / max(0.01, tileMeters)
            let uX = size.x * invTile

            // Cross-section in YZ plane (clockwise when viewed from +X so +X extrusion has CCW faces)
            let profile: [(y: Float, z: Float, ny: Float, nz: Float)] = [
                (-hy,     -hz,     0,      -1),
                (-hy,      hz - b, 0,      -1),
                (-hy,      hz - b, -0.707,  0.707),
                (-hy + b,  hz,     -0.707,  0.707),
                (-hy + b,  hz,      0,      1),
                ( hy - b,  hz,      0,      1),
                ( hy - b,  hz,      0.707,  0.707),
                ( hy,      hz - b,  0.707,  0.707),
                ( hy,      hz - b,  0,      1),
                ( hy,     -hz,      0,      1),
            ]
            // Use discrete faceted segments along profile with smooth interpolated normals on bevels
            var positions: [SIMD3<Float>] = []
            var normals: [SIMD3<Float>] = []
            var uvs: [SIMD2<Float>] = []
            var indices: [UInt32] = []

            let segPairs: [(Int, Int, SIMD3<Float>)] = [
                (4, 5, SIMD3(0, 0, 1)),                       // Front flat lip
                (6, 7, simd_normalize(SIMD3(0, 0.72, 0.70))), // Top-front soft chamfer
                (2, 3, simd_normalize(SIMD3(0, -0.72, 0.70))),// Bottom-front soft chamfer
                (8, 9, SIMD3(0, 1, 0)),                       // Top face
                (0, 1, SIMD3(0, -1, 0)),                      // Bottom face
            ]
            var vCursor: Float = 0
            for (i0, i1, n) in segPairs {
                let pA = profile[i0]
                let pB = profile[i1]
                let segLen = hypot(pB.y - pA.y, pB.z - pA.z) * invTile
                let base = UInt32(positions.count)
                positions.append(contentsOf: [
                    SIMD3(-hx, pA.y, pA.z),
                    SIMD3( hx, pA.y, pA.z),
                    SIMD3( hx, pB.y, pB.z),
                    SIMD3(-hx, pB.y, pB.z),
                ])
                normals.append(contentsOf: [n, n, n, n])
                uvs.append(contentsOf: [
                    SIMD2(0, vCursor),
                    SIMD2(uX, vCursor),
                    SIMD2(uX, vCursor + segLen),
                    SIMD2(0, vCursor + segLen),
                ])
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
                vCursor += segLen
            }

            var desc = MeshDescriptor(name: "beveled-plank")
            desc.positions = MeshBuffer(positions)
            desc.normals = MeshBuffer(normals)
            desc.textureCoordinates = MeshBuffer(uvs)
            desc.primitives = .triangles(indices)
            return try? MeshResource.generate(from: [desc])
        }

        /// Upright mahogany side stile with a soft 2mm chamfer on its inner front corner
        /// so the frame-to-cavity transition catches warm light smoothly with zero jagged edge.
        private func makeBeveledStileMesh(size: SIMD3<Float>, tileMeters: Float, bevelInnerRight: Bool) -> MeshResource? {
            let hx = size.x * 0.5
            let hy = size.y * 0.5
            let hz = size.z * 0.5
            let b = min(Float(0.0022), hx * 0.35)
            let invTile = 1.0 / max(0.01, tileMeters)
            let uY = size.y * invTile

            var positions: [SIMD3<Float>] = []
            var normals: [SIMD3<Float>] = []
            var uvs: [SIMD2<Float>] = []
            var indices: [UInt32] = []

            func addVerticalQuad(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, normal: SIMD3<Float>) {
                let w = hypot(x1 - x0, z1 - z0) * invTile
                let base = UInt32(positions.count)
                positions.append(contentsOf: [
                    SIMD3(x0, -hy, z0),
                    SIMD3(x1, -hy, z1),
                    SIMD3(x1,  hy, z1),
                    SIMD3(x0,  hy, z0),
                ])
                normals.append(contentsOf: [normal, normal, normal, normal])
                uvs.append(contentsOf: [
                    SIMD2(0, 0),
                    SIMD2(w, 0),
                    SIMD2(w, uY),
                    SIMD2(0, uY),
                ])
                indices.append(contentsOf: [base, base + 1, base + 2, base, base + 2, base + 3])
            }

            if bevelInnerRight {
                // Left cabinet stile: chamfer the (+hx, +hz) inner-front corner
                addVerticalQuad(-hx, hz, hx - b, hz, normal: SIMD3(0, 0, 1))
                addVerticalQuad(hx - b, hz, hx, hz - b, normal: simd_normalize(SIMD3(0.7, 0, 0.7)))
                addVerticalQuad(hx, hz - b, hx, -hz, normal: SIMD3(1, 0, 0))
                addVerticalQuad(-hx, -hz, -hx, hz, normal: SIMD3(-1, 0, 0))
            } else {
                // Right cabinet stile: chamfer the (-hx, +hz) inner-front corner
                addVerticalQuad(-hx + b, hz, hx, hz, normal: SIMD3(0, 0, 1))
                addVerticalQuad(-hx, hz - b, -hx + b, hz, normal: simd_normalize(SIMD3(-0.7, 0, 0.7)))
                addVerticalQuad(-hx, -hz, -hx, hz - b, normal: SIMD3(-1, 0, 0))
                addVerticalQuad(hx, hz, hx, -hz, normal: SIMD3(1, 0, 0))
            }

            var desc = MeshDescriptor(name: "beveled-stile")
            desc.positions = MeshBuffer(positions)
            desc.normals = MeshBuffer(normals)
            desc.textureCoordinates = MeshBuffer(uvs)
            desc.primitives = .triangles(indices)
            return try? MeshResource.generate(from: [desc])
        }

        private func makeHighlightArrowEntity(dark: Bool) -> ModelEntity {
            let mesh = MeshResource.generateCone(height: 0.011, radius: 0.006)
            var mat = UnlitMaterial()
            mat.color = .init(tint: dark
                ? UIColor(red: 0.94, green: 0.87, blue: 0.74, alpha: 1)
                : UIColor(red: 0.14, green: 0.29, blue: 0.35, alpha: 1)
            )
            let cone = ModelEntity(mesh: mesh, materials: [mat])
            // Point downward toward the book top crown
            cone.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
            return cone
        }

        // MARK: - Raycast Tap Selection & Screen Projection

        @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let host else { return }
            let point = recognizer.location(in: host.arView)
            guard let hitEntity = host.arView.entity(at: point) else { return }

            guard let bookID = resolveBookID(from: hitEntity),
                  let book = currentBooksByID[bookID]
            else { return }

            let projectedRect = projectBookRect(bookID: bookID, in: host.arView, fallbackCenter: point)
            onSelectBook(book, projectedRect)
        }

        private func resolveBookID(from entity: Entity) -> BookID? {
            var cursor: Entity? = entity
            while let node = cursor {
                if node.name.hasPrefix("book:") {
                    let raw = String(node.name.dropFirst("book:".count))
                    if let uuid = UUID(uuidString: raw) {
                        return BookID(rawValue: uuid)
                    }
                }
                cursor = node.parent
            }
            return nil
        }

        private func projectBookRect(bookID: BookID, in arView: ARView, fallbackCenter: CGPoint) -> CGRect {
            guard let entity = bookEntities[bookID],
                  let dims = bookBoundsLocal[bookID]
            else {
                return CGRect(x: fallbackCenter.x - 20, y: fallbackCenter.y - 90, width: 40, height: 180)
            }
            let pos = entity.position(relativeTo: nil)
            let frontZ = pos.z + BookSpine3DAssets.bookDepthMeters / 2
            let topLeft = arView.project(SIMD3(pos.x - dims.width / 2, pos.y + dims.height, frontZ))
            let bottomRight = arView.project(SIMD3(pos.x + dims.width / 2, pos.y, frontZ))
            if let tl = topLeft, let br = bottomRight {
                return CGRect(
                    x: min(tl.x, br.x),
                    y: min(tl.y, br.y),
                    width: max(24, abs(br.x - tl.x)),
                    height: max(80, abs(br.y - tl.y))
                )
            }
            return CGRect(x: fallbackCenter.x - 20, y: fallbackCenter.y - 90, width: 40, height: 180)
        }

        // MARK: - Programmatic Scrolling (Initial Last-Read & Search/Import Locate)

        private func performInitialScrollIfNeeded(model: LibraryModel, viewportSize: CGSize) {
            guard !hasPerformedInitialScroll, !model.bookcaseLayout.rows.isEmpty else { return }
            hasPerformedInitialScroll = true

            if let highlight = model.highlightedBook {
                lastHighlightToken = highlight.token
                scrollToBook(highlight.bookID, viewportSize: viewportSize, animated: false)
                scheduleHighlightDismiss(model: model, token: highlight.token)
                return
            }

            if let lastRead = model.lastReadBook,
               let row = model.rowIndex(for: lastRead.id),
               row >= 2 {
                scrollToRow(row, viewportSize: viewportSize, animated: false)
            }
        }

        private func scrollToBook(_ bookID: BookID, viewportSize: CGSize, animated: Bool) {
            guard let row = currentLayout.rowIndex(of: bookID) else { return }
            scrollToRow(row, viewportSize: viewportSize, animated: animated)
            if let title = currentBooksByID[bookID]?.title {
                UIAccessibility.post(
                    notification: .announcement,
                    argument: "已定位到第 \(row + 1) 层的《\(title)》"
                )
            }
        }

        private func scrollToRow(_ rowIndex: Int, viewportSize: CGSize, animated: Bool) {
            guard let host else { return }
            let rowCenterY = -topCrownHeight - (Float(rowIndex) + 0.5) * tierStep
            let desiredScrollMeters = initialCameraY - rowCenterY
            let maxOffset = max(0, host.scrollView.contentSize.height - viewportSize.height)
            let targetOffsetY = min(maxOffset, max(0, CGFloat(desiredScrollMeters) * ptsPerMeter))
            host.scrollView.setContentOffset(CGPoint(x: 0, y: targetOffsetY), animated: animated)
        }

        private func scheduleHighlightDismiss(model: LibraryModel, token: UUID) {
            highlightClearTask?.cancel()
            highlightClearTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(4.5))
                guard !Task.isCancelled, model.highlightedBook?.token == token else { return }
                model.clearHighlight()
            }
        }
    }
}

/// Container hosting the non-AR `ARView` underneath a transparent native `UIScrollView`
/// so vertical scrolling enjoys 100% native iOS inertia and rubber-banding synced 1:1 to 3D.
final class Bookcase3DHostView: UIView {
    let arView: ARView
    let scrollView: UIScrollView

    override init(frame: CGRect) {
        arView = ARView(frame: frame, cameraMode: .nonAR, automaticallyConfigureSession: false)
        scrollView = UIScrollView(frame: frame)
        super.init(frame: frame)

        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(arView)

        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.backgroundColor = .clear
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

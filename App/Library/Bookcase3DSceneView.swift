import CoreMotion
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
    let pickupInput: PickupInput
    /// True while a full-screen reader covers the shelf (including the `.overlay`
    /// spread transition), so the occluded `ARView`, display link, motion updates,
    /// and GPU depth-blur post-process stop competing with reader scrolling.
    let isPaused: Bool
    let viewportSize: CGSize
    let onSelectBook: (Book) -> Void
    let onDragStateChange: (Bool, String?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelectBook: onSelectBook, onDragStateChange: onDragStateChange)
    }

    func makeUIView(context: Context) -> Bookcase3DHostView {
        Perf.shared.event("bookcase.makeUIView")
        let host = Bookcase3DHostView()
        context.coordinator.attach(to: host)
        return host
    }

    func updateUIView(_ host: Bookcase3DHostView, context: Context) {
        context.coordinator.onSelectBook = onSelectBook
        context.coordinator.onDragStateChange = onDragStateChange
        context.coordinator.reduceMotion = reduceMotion
        context.coordinator.pickupInput = pickupInput
        context.coordinator.sync(
            model: model,
            focusedBookID: focusedBookID,
            viewportSize: viewportSize,
            dark: colorScheme == .dark,
            paused: isPaused
        )
    }

    static func dismantleUIView(_ uiView: Bookcase3DHostView, coordinator: Coordinator) {
        Perf.shared.event("bookcase.dismantle")
        coordinator.teardown()
    }

    // MARK: - Coordinator

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onSelectBook: (Book) -> Void
        var onDragStateChange: (Bool, String?) -> Void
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
        private var rowRightCursorX: [Int: Float] = [:]
        private var rowBookendEntities: [Int: Entity] = [:]
        private var ribbonEntity: Entity?
        private var braid: BookSpine3DAssets.WovenRibbon?
        private var highlightMarkerEntity: Entity?
        private var highlightBobTask: Task<Void, Never>?

        // Step 2: 3D long-press cross-row drag state
        private struct ActiveDrag {
            let bookID: BookID
            let book: Book
            let sourceRow: Int
            let widthMeters: Float
            let heightMeters: Float
            let originalPosition: SIMD3<Float>
            let grabOffsetY: Float
        }
        private var activeDrag: ActiveDrag?
        private var ghostSlotEntity: Entity?
        private var blockedStripEntity: Entity?
        private var extraDragTierEntity: Entity?
        private var autoScrollDisplayLink: CADisplayLink?
        private var latestDragTouchPoint: CGPoint = .zero
        private var lastEvaluatedTargetRow: Int?
        private var lastFullWarningRow: Int?
        private var lastMovedBookendRow: Int?
        private var recentlyDroppedBookID: BookID?
        private var lastUsableWidthPt: Double = 342
        private var effectiveDragTierCount: Int = 3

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

        init(
            onSelectBook: @escaping (Book) -> Void,
            onDragStateChange: @escaping (Bool, String?) -> Void
        ) {
            self.onSelectBook = onSelectBook
            self.onDragStateChange = onDragStateChange
        }

        // A camera-relative target is recomputed on layout changes, never from a screenshot.
        var pickupInput = PickupInput()
        private let portraitFill = DirectionalLight()
        private let depthFocus = PickupDepthFocus()
        private var pickupLink: CADisplayLink?
        private var scrollPacingLink: CADisplayLink?
        private var scrollPacingIdleTicks = 0
        private var scrollPacingLastY: CGFloat = 0
        private var detailTask: Task<Void, Never>?
        private var heldID: BookID?
        private var slot = SIMD3<Float>.zero
        private var lastProbe: CFTimeInterval = 0
        private var pickupClock = ShelfPickupClock()
        private var phase: Float { pickupClock.phase }
        private var hand = SIMD3<Float>.zero
        private var handVelocity = SIMD3<Float>.zero
        private var lastTick: CFTimeInterval = 0
        private var paused = false
        private weak var cachedHeldEntity: Entity?
        private weak var paperEntity: Entity?
        private weak var turnedPaperEntity: Entity?
        private weak var pickupDetailsEntity: Entity?
        private weak var frontBoardEntity: Entity?
        private let motion = CMMotionManager()
        private var neutralGravity: CMAcceleration?

        private func clearHeldEntityCache() {
            cachedHeldEntity = nil
            paperEntity = nil
            turnedPaperEntity = nil
            pickupDetailsEntity = nil
            frontBoardEntity = nil
        }

        private func endPickup() {
            pickupLink?.invalidate()
            pickupLink = nil
            detailTask?.cancel()
            detailTask = nil
            motion.stopDeviceMotionUpdates()
            neutralGravity = nil
            depthFocus.update(amount: 0, splitDistance: 0)
            if let id = heldID, let entity = bookEntities[id] {
                entity.components.remove(OpacityComponent.self)
                entity.transform = Transform(translation: slot)
                if let paper = paperEntity ?? entity.findEntity(named: "paper") {
                    paper.scale.x = 1
                    paper.position.x = 0
                }
                (turnedPaperEntity ?? entity.findEntity(named: "turnedPaper"))?.removeFromParent()
                (pickupDetailsEntity ?? entity.findEntity(named: "pickupDetails"))?.removeFromParent()
                if let shadow = bookShadowEntities[id] {
                    shadow.isEnabled = true
                    shadow.position.z = slot.z + 0.005
                    shadow.scale.z = 1
                }
                if currentRibbonID == id {
                    ribbonEntity?.components.remove(OpacityComponent.self)
                    braid?.update(transform: Transform(translation: slot), slide: 0, dt: 0)
                }
            }
            clearHeldEntityCache()
            cameraEntity.position.z = plankFrontZ + cameraDistanceFromFront
            portraitFill.isEnabled = false
            heldID = nil
            lastProbe = 0
            pickupClock = ShelfPickupClock()
            hand = .zero
            handVelocity = .zero
            lastTick = 0
        }

        private func setPaused(_ paused: Bool) {
            guard self.paused != paused else { return }
            self.paused = paused
            host?.setPaused(paused)
            if paused {
                stopScrollPacingLink()
                pickupLink?.invalidate()
                pickupLink = nil
                motion.stopDeviceMotionUpdates()
                neutralGravity = nil
                depthFocus.update(amount: 0, splitDistance: 0)
                portraitFill.isEnabled = false
                lastTick = 0
                lastProbe = 0
            }
        }

        private func startPickupLinkIfNeeded() {
            guard pickupLink == nil else { return }
            host?.scrollView.setContentOffset(host?.scrollView.contentOffset ?? .zero, animated: false)
            let link = CADisplayLink(target: self, selector: #selector(tickPickup(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            pickupLink = link
        }

        private var currentRibbonID: BookID?

        private func syncPickup(_ id: BookID?, model: LibraryModel, rebuilt: Bool) {
            guard let id else { return }
            guard let entity = bookEntities[id], let size = bookBoundsLocal[id],
                  let book = currentBooksByID[id] else {
                endPickup()
                let callback = pickupInput.onReturned
                pickupInput.onReturned = nil
                Task { @MainActor in callback?() }
                return
            }
            if cachedHeldEntity !== entity {
                clearHeldEntityCache()
                cachedHeldEntity = entity
            }
            if heldID == nil || rebuilt {
                heldID = id
                entity.stopAllAnimations()
                slot = entity.position
                if entity.findEntity(named: "pickupDetails") == nil {
                    detailTask?.cancel()
                    detailTask = Task {
                        await BookSpine3DAssets.preparePickup(entity: entity, book: book, model: model,
                                                              width: size.width, height: size.height)
                    }
                }
            }
            if !paused {
                startPickupLinkIfNeeded()
            }
            if rebuilt || lastTick == 0 { renderPickup() }
        }

        @objc private func tickPickup(_ link: CADisplayLink) {
            guard !paused, heldID != nil else { return }
            guard host?.window != nil, UIApplication.shared.applicationState == .active else {
                if motion.isDeviceMotionActive { motion.stopDeviceMotionUpdates() }
                neutralGravity = nil
                lastTick = 0
                return
            }
            let dt = Float(min(0.04, max(0, lastTick == 0 ? link.duration : link.targetTimestamp - lastTick)))
            lastTick = link.targetTimestamp
            let returning = pickupInput.returning
            #if DEBUG
            if returning || phase < 1 {
                if lastProbe > 0 && link.timestamp - lastProbe > 0.025 {
                    print("shelf slow display interval", returning ? "return" : "pickup", (link.timestamp - lastProbe) * 1000)
                }
                lastProbe = link.timestamp
            } else { lastProbe = 0 }
            #endif
            pickupClock.advance(seconds: dt, returning: returning, reduced: reduceMotion)
            if returning && phase == 0 {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.58)
                pickupInput.hitsBook = nil
                let callback = pickupInput.onReturned
                pickupInput.onReturned = nil
                endPickup()
                callback?()
                return
            }
            var desired = SIMD3<Float>.zero
            if !returning && !reduceMotion {
                desired = [Float(pickupInput.tilt.width), Float(pickupInput.tilt.height), Float(pickupInput.pull)]
                if phase >= 0.6 && motion.isDeviceMotionAvailable && !motion.isDeviceMotionActive {
                    motion.deviceMotionUpdateInterval = 1.0 / 60
                    motion.startDeviceMotionUpdates()
                }
                if let g = motion.deviceMotion?.gravity {
                    if let ref = neutralGravity {
                        let orientation = host?.window?.windowScene?.interfaceOrientation
                        let dx = g.x - ref.x
                        let dy = g.y - ref.y
                        let lateral = orientation == .landscapeLeft ? -dy : (orientation == .landscapeRight ? dy : dx)
                        desired.x = Float(tanh(lateral * 2.9)) * 0.94
                        desired.y = Float(tanh((g.z - ref.z) * 3.1)) * 0.96
                    } else { neutralGravity = g }
                }
            } else if motion.isDeviceMotionActive {
                motion.stopDeviceMotionUpdates()
                neutralGravity = nil
            }
            // Closed-form critically damped response, independent of the display refresh rate.
            let omega: Float = returning ? 32 : 24
            let deviation = hand - desired
            let b = handVelocity + deviation * omega
            let decay = exp(-omega * dt)
            hand = desired + (deviation + b * dt) * decay
            handVelocity = (handVelocity - b * (omega * dt)) * decay
            renderPickup(dt: dt)
        }

        private func renderPickup(dt: Float = 0) {
            guard let id = heldID, let entity = bookEntities[id], let size = bookBoundsLocal[id] else { return }
            let screen = lastSyncedViewport
            if pickupInput.hitsBook == nil {
                pickupInput.hitsBook = { [weak self, weak entity] point in
                    guard let self, let entity else { return false }
                    let screen = self.lastSyncedViewport
                    let focal = Float(screen.height) / (2 * tan(self.verticalFOVDegrees * .pi / 360))
                    let ray = SIMD3<Float>(Float(point.x - screen.width / 2), Float(screen.height / 2 - point.y), -focal)
                    let local = entity.transform.matrix.inverse
                    let a = local * SIMD4<Float>(self.cameraEntity.position, 1)
                    let b = local * SIMD4<Float>(ray, 0)
                    let half = SIMD3<Float>(size.width, size.height, BookSpine3DAssets.bookDepthMeters) / 2
                    var near: Float = 0
                    var far = Float.infinity
                    for k in 0..<3 {
                        let x = a[k] - (k == 1 ? half.y : 0)
                        if abs(b[k]) < 0.00001 {
                            if abs(x) > half[k] { return false }
                            continue
                        }
                        let lo = (-half[k] - x) / b[k]
                        let hi = (half[k] - x) / b[k]
                        near = max(near, min(lo, hi))
                        far = min(far, max(lo, hi))
                    }
                    return near <= far
                }
            }
            let frame = pickupInput.frame
            let focal = Float(screen.height) / (2 * tan(verticalFOVDegrees * .pi / 360))
            let distance = max(0.20, size.height * focal / Float(frame.isEmpty ? screen.height * 0.45 : frame.height)
                               + size.width * 0.5)
            let baseZ = plankFrontZ + cameraDistanceFromFront
            let targetZ = max(plankFrontZ + 0.18, baseZ - distance)
            let dx = frame.isEmpty ? 0 : Float(frame.midX - screen.width / 2)
            let dy = frame.isEmpty ? 0 : Float(screen.height / 2 - frame.midY)
            let target = SIMD3(dx * distance / focal, cameraEntity.position.y + dy * distance / focal, targetZ)
            let path = ShelfPickupMotion(slot: slot, height: size.height, depth: BookSpine3DAssets.bookDepthMeters,
                                         lip: plankFrontZ, target: target)
            // Reduced motion fades through a hidden pose change instead of speeding up a full spin.
            let sample = reduceMotion ? (phase < 0.5 ? Float(0) : 1) : phase
            let opacity = reduceMotion ? max(0, abs(phase - 0.5) * 2.5 - 0.25) : 1
            if opacity < 1 {
                entity.components.set(OpacityComponent(opacity: opacity))
                if currentRibbonID == id { ribbonEntity?.components.set(OpacityComponent(opacity: opacity)) }
            } else if entity.components.has(OpacityComponent.self) {
                entity.components.remove(OpacityComponent.self)
                if currentRibbonID == id { ribbonEntity?.components.remove(OpacityComponent.self) }
            }
            let pose = path.pose(at: sample, tilt: [hand.x, hand.y], pull: hand.z, reduced: reduceMotion)
            // Keep the cabinet projection fixed. In tight layouts fit only the held
            // book to its requested frame by scaling about the optical centre.
            let extraDistance = max(0, targetZ + distance - baseZ) * pose.focus
            let range = max(0.001, baseZ - pose.origin.z)
            let scale = range / (range + extraDistance)
            let origin = cameraEntity.position + (pose.origin - cameraEntity.position) * scale
            entity.transform = Transform(scale: SIMD3(repeating: scale), rotation: pose.rotation, translation: origin)
            let time = pickupInput.opening
            var ribbonTransform = entity.transform
            if cachedHeldEntity !== entity {
                clearHeldEntityCache()
                cachedHeldEntity = entity
            }
            if time > 0 || turnedPaperEntity != nil {
                func ease(_ x: Float) -> Float {
                    let u = min(1, max(0, x))
                    return u * u * (3 - 2 * u)
                }
                let turn = ease(time / 0.61)
                let zoom = ease((time - 0.61) / 0.39)
                let d = path.depth
                let w = size.width - 0.00451
                let read = min(0.99, max(0.01, pickupInput.fraction))
                let pivot = SIMD3<Float>((read - 0.5) * w, 0, d / 2)
                let rotation = simd_quatf(angle: turn * .pi, axis: [0,1,0])
                let hinge = Transform(rotation: rotation, translation: pivot - rotation.act(pivot))
                if let paper = paperEntity ?? entity.findEntity(named: "paper") {
                    paperEntity = paper
                    let moving = turnedPaperEntity ?? entity.findEntity(named: "turnedPaper") ?? paper.clone(recursive: false)
                    if moving.parent == nil {
                        moving.name = "turnedPaper"
                        entity.addChild(moving)
                    }
                    turnedPaperEntity = moving
                    paper.scale.x = time == 0 ? 1 : 1 - read
                    paper.position.x = time == 0 ? 0 : w * read / 2
                    moving.scale.x = read
                    moving.orientation = rotation
                    let center = SIMD3<Float>(-w * (1 - read) / 2, paper.position.y, paper.position.z)
                    moving.position = hinge.translation + rotation.act(center)
                    if time == 0 {
                        moving.removeFromParent()
                        turnedPaperEntity = nil
                    }
                }
                if pickupDetailsEntity == nil || pickupDetailsEntity?.parent !== entity {
                    pickupDetailsEntity = entity.findEntity(named: "pickupDetails")
                }
                pickupDetailsEntity?.transform = hinge
                if let board = frontBoardEntity ?? entity.findEntity(named: "frontBoard") {
                    frontBoardEntity = board
                    board.orientation = rotation
                    board.position = hinge.translation + rotation.act([-size.width / 2 + 0.0011, size.height / 2, 0])
                }
                let fit = min(Float(screen.width) * 0.91 / (2 * d), Float(screen.height) * 0.78 / size.height)
                let fill = max(Float(screen.width) / d, Float(screen.height) / size.height) * 1.09
                let magnification = (fit + (fill - fit) * zoom) * range / focal
                let factor = scale + (magnification - scale) * turn
                let facing = simd_slerp(pose.rotation, simd_quatf(angle: .pi / 2, axis: [0,1,0]), turn)
                let center = SIMD3<Float>(pivot.x, size.height / 2, d / 2 * (1 - zoom))
                let aligned = cameraEntity.position - SIMD3<Float>(0,0,range) - facing.act(center * factor)
                entity.transform = Transform(scale: SIMD3(repeating: factor), rotation: facing,
                                             translation: origin + (aligned - origin) * turn)
                ribbonTransform = Transform(matrix: entity.transform.matrix * hinge.matrix)
            }
            if let shadow = bookShadowEntities[id] {
                let slide = max(0, pose.origin.z - slot.z)
                let remaining = max(0, 1 - slide / (plankFrontZ - slot.z + path.depth / 2))
                shadow.isEnabled = sample < 0.36 && remaining > 0.01
                if shadow.isEnabled {
                    shadow.scale.z = remaining
                    shadow.position.z = slot.z + 0.005 + slide / 2
                }
            }
            if currentRibbonID == id, dt > 0 || lastTick == 0 {
                braid?.update(transform: ribbonTransform, slide: max(0, pose.origin.z - slot.z),
                              dt: reduceMotion ? 0 : dt)
            }
            // Split the depth buffer behind the farthest rotated corner, including the dangling ribbon.
            let basis = simd_float3x3(pose.rotation)
            let rearOffset = -abs(basis.columns.0.z) * (size.width / 2 + 0.01)
                + min(-0.04 * basis.columns.1.z, size.height * basis.columns.1.z)
                - abs(basis.columns.2.z) * (path.depth / 2 + 0.028)
            let rearZ = origin.z + rearOffset * scale
            let split = cameraEntity.position.z - (plankFrontZ + max(plankFrontZ + 0.006, rearZ)) * 0.5
            let focus = reduceMotion ? (sample == 0 ? 0 : opacity) : pose.focus
            portraitFill.isEnabled = focus > 0
            portraitFill.light.intensity = focus * (lastAppliedDark == true ? 540 : 340)
            depthFocus.update(amount: focus, splitDistance: split)
        }

        func teardown() {
            endPickup()
            stopScrollPacingLink()
            Perf.shared.event("bookcase.teardown")
            stopAutoScroll()
            highlightBobTask?.cancel()
            highlightClearTask?.cancel()
            iblLoadTask?.cancel()
        }

        func attach(to host: Bookcase3DHostView) {
            Perf.shared.event("bookcase.attach")
            self.host = host
            host.scrollView.delegate = self

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            tap.cancelsTouchesInView = false
            host.scrollView.addGestureRecognizer(tap)

            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
            longPress.minimumPressDuration = 0.28
            longPress.allowableMovement = 14
            longPress.cancelsTouchesInView = false
            host.scrollView.addGestureRecognizer(longPress)

            setupScene(in: host.arView)
            depthFocus.install(on: host.arView)
            BookSpine3DAssets.prefetchOptionalSystemFontsIfNeeded { [weak self] in
                guard let self, let model = self.lastSyncedModel else { return }
                self.systemFontVersion += 1
                self.sync(
                    model: model,
                    focusedBookID: self.lastSyncedFocusedID,
                    viewportSize: self.lastSyncedViewport,
                    dark: self.lastAppliedDark ?? false,
                    paused: self.paused
                )
            }
        }

        private func setupScene(in arView: ARView) {
            Perf.shared.event("bookcase.setupScene")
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
            portraitFill.isEnabled = false
            portraitFill.shadow = nil
            portraitFill.light.color = UIColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
            portraitFill.orientation = simd_quatf(angle: -0.12, axis: [1, 0, 0])
                * simd_quatf(angle: -0.33, axis: [0, 1, 0])
            rootAnchor.addChild(portraitFill)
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
            dark: Bool,
            paused: Bool = false
        ) {
            guard let host, viewportSize.width > 10, viewportSize.height > 10 else { return }
            // Never tear down the 3D scene while a book is actively held in the user's hand.
            if activeDrag != nil { return }

            if heldID != focusedBookID, heldID != nil { endPickup() }
            setPaused(paused)
            if paused {
                lastSyncedModel = model
                lastSyncedViewport = viewportSize
                lastSyncedFocusedID = focusedBookID
                return
            }

            let syncInterval = Perf.shared.begin(.shelfFocusSync)
            Perf.shared.noteFrameBurstSync()
            defer { Perf.shared.end(syncInterval) }

            let usablePt = BookSpineMetrics.usableRowWidth(forViewportWidth: Double(viewportSize.width))
            lastUsableWidthPt = usablePt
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
                    let prog = Int(((model.progress(for: b) ?? 0) * 100).rounded())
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

            let rebuilt = signature != lastBuiltSignature
            if rebuilt {
                lastBuiltSignature = signature
                Perf.shared.event("bookcase.rebuild")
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

            syncPickup(focusedBookID, model: model, rebuilt: rebuilt)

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

        private func updateScrollContentSize(viewportSize: CGSize, extraTiers: Int = 0) {
            guard let host else { return }
            let cabinetTotalMeters = topCrownHeight + Float(displayedTierCount + extraTiers) * tierStep + 0.11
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

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            startScrollPacingLink(for: scrollView)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            startScrollPacingLink(for: scrollView)
            syncCameraToScrollOffset()
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate && !scrollView.isDecelerating {
                stopScrollPacingLink()
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            stopScrollPacingLink()
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            stopScrollPacingLink()
        }

        /// Keeps UIKit's ProMotion scroll/rebound spring in steady 120Hz stepping
        /// while the bookcase moves, so RealityKit's 60Hz `ARView` samples smooth
        /// 16.7ms monotonic intervals instead of an alternating 10/23ms (1:3) sawtooth.
        private func startScrollPacingLink(for scrollView: UIScrollView) {
            guard !paused, scrollPacingLink == nil else {
                scrollPacingIdleTicks = 0
                return
            }
            scrollPacingIdleTicks = 0
            scrollPacingLastY = scrollView.contentOffset.y
            let link = CADisplayLink(target: self, selector: #selector(handleScrollPacingTick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            scrollPacingLink = link
        }

        private func stopScrollPacingLink() {
            scrollPacingLink?.invalidate()
            scrollPacingLink = nil
            scrollPacingIdleTicks = 0
        }

        @objc private func handleScrollPacingTick(_ link: CADisplayLink) {
            guard !paused, let scroll = host?.scrollView else {
                stopScrollPacingLink()
                return
            }
            let y = scroll.contentOffset.y
            if abs(y - scrollPacingLastY) < 0.01 && !scroll.isDragging && !scroll.isDecelerating {
                scrollPacingIdleTicks += 1
                if scrollPacingIdleTicks >= 3 { stopScrollPacingLink() }
            } else {
                scrollPacingIdleTicks = 0
                scrollPacingLastY = y
            }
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
            // A progress, appearance or layout refresh may arrive while the book is held.
            // Keep its transform owner and the in-flight print upload across scene rebuilds.
            let retained = heldID.flatMap { bookEntities[$0] }
            let oldSize = heldID.flatMap { bookBoundsLocal[$0] }
            clearHeldEntityCache()
            bookcaseEntity.children.removeAll()
            bookEntities.removeAll()
            bookShadowEntities.removeAll()
            bookBoundsLocal.removeAll()
            rowRightCursorX.removeAll()
            rowBookendEntities.removeAll()
            currentRibbonID = nil
            ribbonEntity = nil
            braid = nil
            highlightMarkerEntity = nil
            highlightBobTask?.cancel()
            highlightBobTask = nil
            ghostSlotEntity = nil
            blockedStripEntity = nil
            extraDragTierEntity = nil

            let wood = BookcasePBRTextures.woodMaterials(dark: dark)
            let rows = model.bookcaseLayout.rows
            let lookup = model.booksByID
            let lastReadID = model.lastReadBook?.id
            let highlightedID = model.highlightedBook?.bookID

            // Always render at least 3 full wooden tiers so the screen is a complete study bookcase
            displayedTierCount = max(3, rows.count)
            let totalStileHeight = topCrownHeight + Float(displayedTierCount + 4) * tierStep
            let backZ = plankFrontZ - cabinetDepth
            let tileM = BookcasePBRTextures.woodTileMeters

            let undersidePlaneMesh = MeshResource.generatePlane(width: innerWidthMeters + 0.004, depth: cabinetDepth)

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
                2 * tierStep - topCrownHeight - totalStileHeight / 2,
                plankFrontZ - cabinetDepth / 2 + 0.002
            )
            bookcaseEntity.addChild(leftStile)

            let rightStile = ModelEntity(mesh: rightStileMesh, materials: [wood.sideStileFront])
            rightStile.position = SIMD3(
                innerWidthMeters / 2 + sideStileWidth / 2,
                2 * tierStep - topCrownHeight - totalStileHeight / 2,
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

            // The extra cavities cover the wider frustum at the rear wall.
            // Only real rows participate in layout, picking and scroll extent.
            for rowIdx in -2..<(displayedTierCount + 2) {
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
                guard rowIdx >= 0 && rowIdx < displayedTierCount else { continue }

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

                    var entity = BookSpine3DAssets.makeBookEntity(
                        book: book,
                        appearance: appearance,
                        widthMeters: w,
                        heightMeters: h,
                        automaticColorPreset: model.automaticColorPreset(for: book),
                        progress: model.progress(for: book) ?? 0,
                        dark: dark
                    )
                    if book.id == heldID, let retained {
                        let sameSize = oldSize?.width == w && oldSize?.height == h
                        for child in Array(retained.children) where !sameSize || child.name != "pickupDetails" {
                            child.removeFromParent()
                        }
                        for child in Array(entity.children) { retained.addChild(child) }
                        if let collision = entity.components[CollisionComponent.self] {
                            retained.components.set(collision)
                        }
                        entity = retained
                    }
                    let centerX = cursorX + w / 2
                    let targetPosition = SIMD3(centerX, floorTopY + 0.0003, thisBookZ)
                    if book.id == recentlyDroppedBookID, !reduceMotion {
                        recentlyDroppedBookID = nil
                        entity.position = SIMD3(centerX, floorTopY + 0.004, thisBookZ + 0.036)
                        bookcaseEntity.addChild(entity)
                        let settled = Transform(scale: .one, rotation: simd_quatf(angle: 0, axis: [0, 1, 0]), translation: targetPosition)
                        entity.move(to: settled, relativeTo: bookcaseEntity, duration: 0.24, timingFunction: .easeOut)
                    } else {
                        if book.id == recentlyDroppedBookID { recentlyDroppedBookID = nil }
                        entity.position = targetPosition
                        bookcaseEntity.addChild(entity)
                    }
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

                    if book.id == lastReadID,
                       let ribbon = try? BookSpine3DAssets.WovenRibbon(
                        width: w, height: h, depth: BookSpine3DAssets.bookDepthMeters,
                        lip: plankFrontZ - thisBookZ, progress: model.progress(for: book) ?? 0, dark: dark
                       ) {
                        ribbon.entity.position = targetPosition
                        bookcaseEntity.addChild(ribbon.entity)
                        currentRibbonID = book.id
                        ribbonEntity = ribbon.entity
                        braid = ribbon
                    }

                    // Search-located / newly imported warm ivory-gold indicator arrow perched above top crown
                    if book.id == highlightedID {
                        let marker = makeHighlightArrowEntity()
                        let basePos = SIMD3(centerX, floorTopY + h + 0.012, plankFrontZ - 0.014)
                        marker.position = basePos
                        bookcaseEntity.addChild(marker)
                        highlightMarkerEntity = marker
                        startHighlightBobAnimation(marker: marker, basePosition: basePos)
                    }

                    cursorX += w + 0.0003
                }

                rowRightCursorX[rowIdx] = cursorX

                // Antique dark brushed-bronze L-shaped bookend on partially filled shelves
                let remainingMeters = (innerWidthMeters / 2 - 0.004) - cursorX
                if remainingMeters >= 0.026 {
                    let bookend = BookSpine3DAssets.makeBrassBookendEntity()
                    bookend.position = SIMD3(cursorX + 0.0006, floorTopY + 0.0003, bookCenterZ + 0.004)
                    bookcaseEntity.addChild(bookend)
                    rowBookendEntities[rowIdx] = bookend
                }
            }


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

        /// High-contrast warm ivory-gold 3D downward indicator marker visible against deep mahogany.
        private func makeHighlightArrowEntity() -> Entity {
            let group = Entity()
            let coneMesh = MeshResource.generateCone(height: 0.012, radius: 0.0068)
            var coneMat = UnlitMaterial(applyPostProcessToneMap: false)
            coneMat.color = .init(tint: UIColor(red: 0.96, green: 0.90, blue: 0.74, alpha: 1))
            let cone = ModelEntity(mesh: coneMesh, materials: [coneMat])
            cone.orientation = simd_quatf(angle: .pi, axis: [1, 0, 0])
            group.addChild(cone)

            // Subtle crisp stem perched right above the pointer cone so it reads as an architectural arrow
            let stemMesh = MeshResource.generateBox(size: [0.0032, 0.007, 0.0032], cornerRadius: 0.0008)
            let stem = ModelEntity(mesh: stemMesh, materials: [coneMat])
            stem.position = SIMD3(0, 0.0085, 0)
            group.addChild(stem)

            return group
        }

        private func startHighlightBobAnimation(marker: Entity, basePosition: SIMD3<Float>) {
            highlightBobTask?.cancel()
            guard !reduceMotion else { return }
            highlightBobTask = Task { @MainActor [weak marker] in
                var lifted = false
                while !Task.isCancelled, let marker {
                    lifted.toggle()
                    let yOffset: Float = lifted ? 0.0055 : 0.0
                    let target = Transform(
                        scale: .one,
                        rotation: simd_quatf(angle: 0, axis: [0, 1, 0]),
                        translation: SIMD3(basePosition.x, basePosition.y + yOffset, basePosition.z)
                    )
                    marker.move(to: target, relativeTo: marker.parent, duration: 0.62, timingFunction: .easeInOut)
                    try? await Task.sleep(for: .milliseconds(640))
                }
            }
        }

        // MARK: - Step 2: 3D Long-Press Cross-Row Drag, Ghost Slot & Edge Auto-Scroll

        @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard let host else { return }
            let point = recognizer.location(in: host.arView)

            switch recognizer.state {
            case .began:
                beginBookDrag(at: point, in: host)
            case .changed:
                guard activeDrag != nil else { return }
                latestDragTouchPoint = point
                updateDraggedBookTransform()
                evaluateDragTarget()
            case .ended:
                finishBookDrag(commit: true)
            case .cancelled, .failed:
                finishBookDrag(commit: false)
            default:
                break
            }
        }

        private func beginBookDrag(at point: CGPoint, in host: Bookcase3DHostView) {
            guard activeDrag == nil,
                  let model = lastSyncedModel,
                  let hitEntity = host.arView.entity(at: point),
                  let bookID = resolveBookID(from: hitEntity),
                  let book = currentBooksByID[bookID],
                  let sourceRow = currentLayout.rowIndex(of: bookID),
                  let entity = bookEntities[bookID],
                  let dims = bookBoundsLocal[bookID]
            else { return }

            model.clearHighlight()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            host.scrollView.isScrollEnabled = false

            // Hide floor shadow & ribbon while the book is lifted into the air
            bookShadowEntities[bookID]?.isEnabled = false
            if model.lastReadBook?.id == bookID {
                ribbonEntity?.isEnabled = false
            }

            let dragZ = plankFrontZ + 0.048
            let worldTouch = unprojectToPlane(point: point, planeZ: dragZ, in: host.arView)
            let origPos = entity.position
            let grabOffsetY: Float
            if let worldTouch {
                grabOffsetY = max(-dims.height * 0.85, min(-dims.height * 0.15, origPos.y - worldTouch.y))
            } else {
                grabOffsetY = -dims.height * 0.5
            }

            activeDrag = ActiveDrag(
                bookID: bookID,
                book: book,
                sourceRow: sourceRow,
                widthMeters: dims.width,
                heightMeters: dims.height,
                originalPosition: origPos,
                grabOffsetY: grabOffsetY
            )
            latestDragTouchPoint = point
            lastEvaluatedTargetRow = sourceRow
            lastFullWarningRow = nil
            lastMovedBookendRow = nil

            // Rule A2: If all visible tiers are already occupied, smoothly append one empty
            // wooden compartment at the bottom so the user can always open a brand-new tier.
            let needsExtraTier = currentLayout.rows.count >= displayedTierCount
            effectiveDragTierCount = displayedTierCount + (needsExtraTier ? 1 : 0)
            if needsExtraTier {
                appendTemporaryDragBottomTier(tierIndex: displayedTierCount, dark: lastAppliedDark ?? false)
                updateScrollContentSize(viewportSize: lastSyncedViewport, extraTiers: 1)
            }

            // Smooth physical lift forward + subtle hand-held tilt
            let liftedPos: SIMD3<Float>
            if let worldTouch {
                liftedPos = SIMD3(worldTouch.x, worldTouch.y + grabOffsetY, dragZ)
            } else {
                liftedPos = SIMD3(origPos.x, origPos.y + 0.008, dragZ)
            }
            let liftRotation = reduceMotion
                ? simd_quatf(angle: 0, axis: [0, 1, 0])
                : simd_quatf(angle: 0.06, axis: [0, 0, 1]) * simd_quatf(angle: -0.08, axis: [1, 0, 0])
            let liftTransform = Transform(
                scale: SIMD3(repeating: reduceMotion ? 1.0 : 1.04),
                rotation: liftRotation,
                translation: liftedPos
            )
            entity.move(to: liftTransform, relativeTo: bookcaseEntity, duration: reduceMotion ? 0.08 : 0.16, timingFunction: .easeOut)

            onDragStateChange(true, nil)
            startAutoScroll()
        }

        private func updateDraggedBookTransform() {
            guard let drag = activeDrag,
                  let host,
                  let entity = bookEntities[drag.bookID]
            else { return }
            let dragZ = plankFrontZ + 0.048
            guard let worldTouch = unprojectToPlane(point: latestDragTouchPoint, planeZ: dragZ, in: host.arView) else { return }
            let clampedX = min(innerWidthMeters * 0.54, max(-innerWidthMeters * 0.54, worldTouch.x))
            entity.stopAllAnimations()
            entity.scale = SIMD3(repeating: reduceMotion ? 1.0 : 1.04)
            entity.orientation = reduceMotion
                ? simd_quatf(angle: 0, axis: [0, 1, 0])
                : simd_quatf(angle: 0.06, axis: [0, 0, 1]) * simd_quatf(angle: -0.08, axis: [1, 0, 0])
            entity.position = SIMD3(clampedX, worldTouch.y + drag.grabOffsetY, dragZ)
        }

        private func evaluateDragTarget() {
            guard let drag = activeDrag,
                  let model = lastSyncedModel,
                  let entity = bookEntities[drag.bookID]
            else { return }

            let bookCenterY = entity.position.y + drag.heightMeters * 0.5
            let targetRow = BookcaseDragMath.targetRowIndex(
                worldY: bookCenterY,
                topCrownHeight: topCrownHeight,
                tierStep: tierStep,
                occupiedRowCount: currentLayout.rows.count,
                displayedTierCount: effectiveDragTierCount
            )

            let isNoOpBottomNewRow = targetRow == currentLayout.rows.count
                && drag.sourceRow == currentLayout.rows.count - 1
                && currentLayout.rows[drag.sourceRow].count == 1

            if targetRow == drag.sourceRow || isNoOpBottomNewRow {
                if lastEvaluatedTargetRow != targetRow {
                    lastEvaluatedTargetRow = targetRow
                    lastFullWarningRow = nil
                    clearDragIndicators()
                    onDragStateChange(true, nil)
                }
                return
            }

            let canFit = targetRow == currentLayout.rows.count
                || currentLayout.canFit(
                    drag.book,
                    inRow: targetRow,
                    booksByID: currentBooksByID,
                    usableRowWidth: lastUsableWidthPt,
                    appearances: model.spineAppearances
                )

            guard targetRow != lastEvaluatedTargetRow else { return }
            lastEvaluatedTargetRow = targetRow

            if canFit {
                lastFullWarningRow = nil
                UISelectionFeedbackGenerator().selectionChanged()
                onDragStateChange(true, nil)
                showGhostSlot(inRow: targetRow, width: drag.widthMeters, height: drag.heightMeters)
            } else {
                clearDragIndicators()
                if lastFullWarningRow != targetRow {
                    lastFullWarningRow = targetRow
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
                showBlockedRowHighlight(inRow: targetRow)
                onDragStateChange(true, "第 \(targetRow + 1) 层放不下")
            }
        }

        private func finishBookDrag(commit: Bool) {
            stopAutoScroll()
            guard let drag = activeDrag else { return }
            activeDrag = nil

            host?.scrollView.isScrollEnabled = true
            let finalTargetRow = lastEvaluatedTargetRow
            lastEvaluatedTargetRow = nil
            lastFullWarningRow = nil

            clearDragIndicators()
            removeTemporaryDragBottomTier()
            onDragStateChange(false, nil)

            let model = lastSyncedModel
            let isNoOpBottomNewRow = finalTargetRow == currentLayout.rows.count
                && drag.sourceRow == currentLayout.rows.count - 1
                && currentLayout.rows[drag.sourceRow].count == 1

            if commit,
               let targetRow = finalTargetRow,
               targetRow != drag.sourceRow,
               !isNoOpBottomNewRow,
               let model {
                let result = model.moveBook(drag.bookID, toRow: targetRow, usableWidth: lastUsableWidthPt)
                if case .moved = result {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    recentlyDroppedBookID = drag.bookID
                    // Immediately sync so the new physical shelf position renders without waiting for next SwiftUI pass.
                    sync(
                        model: model,
                        focusedBookID: lastSyncedFocusedID,
                        viewportSize: lastSyncedViewport,
                        dark: lastAppliedDark ?? false
                    )
                    return
                }
            }

            // Bounce smoothly back into its original shelf slot
            if let entity = bookEntities[drag.bookID] {
                let home = Transform(
                    scale: .one,
                    rotation: simd_quatf(angle: 0, axis: [0, 1, 0]),
                    translation: drag.originalPosition
                )
                entity.move(to: home, relativeTo: bookcaseEntity, duration: reduceMotion ? 0.12 : 0.24, timingFunction: .easeOut)
            }
            bookShadowEntities[drag.bookID]?.isEnabled = true
            if model?.lastReadBook?.id == drag.bookID {
                ribbonEntity?.isEnabled = true
            }
            updateScrollContentSize(viewportSize: lastSyncedViewport)
        }

        private func showGhostSlot(inRow targetRow: Int, width w: Float, height h: Float) {
            clearDragIndicators()

            let slotStartX = rowRightCursorX[targetRow] ?? (-innerWidthMeters / 2 + 0.004)
            let centerX = min(innerWidthMeters / 2 - 0.004 - w / 2, slotStartX + w / 2)
            let tierTopY = -topCrownHeight - Float(targetRow) * tierStep
            let floorTopY = tierTopY - compartmentHeight
            let bookCenterZ = plankFrontZ - bookInsetFromFrontLip - BookSpine3DAssets.bookDepthMeters / 2

            // Gently slide that row's bookend out of the way so the ghost preview sits cleanly in its exact landing spot
            if let bookend = rowBookendEntities[targetRow] {
                bookend.isEnabled = false
                lastMovedBookendRow = targetRow
            }

            let ghost = Entity()
            let boxMesh = MeshResource.generateBox(size: [w, h, BookSpine3DAssets.bookDepthMeters], cornerRadius: 0.002)
            var fillMat = UnlitMaterial(applyPostProcessToneMap: false)
            fillMat.color = .init(tint: UIColor(red: 0.95, green: 0.86, blue: 0.66, alpha: 0.22))
            fillMat.blending = .transparent(opacity: .init(floatLiteral: 1.0))
            let body = ModelEntity(mesh: boxMesh, materials: [fillMat])
            body.position = SIMD3(0, h / 2, 0)
            ghost.addChild(body)

            // Crisp warm-gold front frame outline so the target slot reads unmistakably inside the mahogany alcove
            let frontZ = BookSpine3DAssets.bookDepthMeters / 2 + 0.002
            var rimMat = UnlitMaterial(applyPostProcessToneMap: false)
            rimMat.color = .init(tint: UIColor(red: 0.96, green: 0.89, blue: 0.72, alpha: 0.86))
            rimMat.blending = .transparent(opacity: .init(floatLiteral: 1.0))
            let borderT: Float = 0.0018
            let topEdge = ModelEntity(mesh: .generateBox(size: [w, borderT, borderT]), materials: [rimMat])
            topEdge.position = SIMD3(0, h - borderT / 2, frontZ)
            let botEdge = ModelEntity(mesh: .generateBox(size: [w, borderT, borderT]), materials: [rimMat])
            botEdge.position = SIMD3(0, borderT / 2, frontZ)
            let leftEdge = ModelEntity(mesh: .generateBox(size: [borderT, h, borderT]), materials: [rimMat])
            leftEdge.position = SIMD3(-w / 2 + borderT / 2, h / 2, frontZ)
            let rightEdge = ModelEntity(mesh: .generateBox(size: [borderT, h, borderT]), materials: [rimMat])
            rightEdge.position = SIMD3(w / 2 - borderT / 2, h / 2, frontZ)
            ghost.addChild(topEdge)
            ghost.addChild(botEdge)
            ghost.addChild(leftEdge)
            ghost.addChild(rightEdge)

            ghost.position = SIMD3(centerX, floorTopY + 0.0005, bookCenterZ)
            bookcaseEntity.addChild(ghost)
            ghostSlotEntity = ghost
        }

        private func showBlockedRowHighlight(inRow targetRow: Int) {
            let tierTopY = -topCrownHeight - Float(targetRow) * tierStep
            let floorTopY = tierTopY - compartmentHeight

            var stripMat = UnlitMaterial(applyPostProcessToneMap: false)
            stripMat.color = .init(tint: UIColor(red: 0.88, green: 0.44, blue: 0.34, alpha: 0.55))
            stripMat.blending = .transparent(opacity: .init(floatLiteral: 1.0))
            let strip = ModelEntity(
                mesh: .generateBox(size: [innerWidthMeters - 0.004, 0.0032, 0.003]),
                materials: [stripMat]
            )
            strip.position = SIMD3(0, floorTopY + 0.0022, plankFrontZ - 0.004)
            bookcaseEntity.addChild(strip)
            blockedStripEntity = strip
        }

        private func clearDragIndicators() {
            ghostSlotEntity?.removeFromParent()
            ghostSlotEntity = nil
            blockedStripEntity?.removeFromParent()
            blockedStripEntity = nil
            if let row = lastMovedBookendRow {
                rowBookendEntities[row]?.isEnabled = true
                lastMovedBookendRow = nil
            }
        }

        /// Appends one matching mahogany empty tier at the bottom when all existing visible
        /// tiers are already occupied during a drag gesture.
        private func appendTemporaryDragBottomTier(tierIndex: Int, dark: Bool) {
            removeTemporaryDragBottomTier()
            // The first decorative cavity already provides this drag target.
            if tierIndex == displayedTierCount {
                let marker = Entity()
                bookcaseEntity.addChild(marker)
                extraDragTierEntity = marker
                return
            }
            let wood = BookcasePBRTextures.woodMaterials(dark: dark)
            let tileM = BookcasePBRTextures.woodTileMeters
            let backZ = plankFrontZ - cabinetDepth
            let tierTopY = -topCrownHeight - Float(tierIndex) * tierStep
            let floorTopY = tierTopY - compartmentHeight
            let plankCenterY = floorTopY - plankThickness / 2
            let midY = tierTopY - compartmentHeight / 2

            let container = Entity()

            let backboard = ModelEntity(
                mesh: MeshResource.generatePlane(width: innerWidthMeters + 0.004, height: compartmentHeight + 0.004),
                materials: [wood.backboard]
            )
            backboard.position = SIMD3(0, midY, backZ + 0.002)
            container.addChild(backboard)

            let innerSideWallMesh = MeshResource.generatePlane(width: cabinetDepth + 0.002, height: compartmentHeight + 0.004)
            let leftWall = ModelEntity(mesh: innerSideWallMesh, materials: [wood.innerSideWallLeft])
            leftWall.orientation = simd_quatf(angle: .pi / 2, axis: [0, 1, 0])
            leftWall.position = SIMD3(-innerWidthMeters / 2 + 0.0005, midY, plankFrontZ - cabinetDepth / 2 + 0.001)
            container.addChild(leftWall)

            let rightWall = ModelEntity(mesh: innerSideWallMesh, materials: [wood.innerSideWallRight])
            rightWall.orientation = simd_quatf(angle: -.pi / 2, axis: [0, 1, 0])
            rightWall.position = SIMD3(innerWidthMeters / 2 - 0.0005, midY, plankFrontZ - cabinetDepth / 2 + 0.001)
            container.addChild(rightWall)

            // Side stile extensions so left/right mahogany frame continues seamlessly down the new tier
            let stileExtSize = SIMD3<Float>(sideStileWidth, tierStep + 0.02, cabinetDepth + 0.004)
            if let leftExtMesh = makeBeveledStileMesh(size: stileExtSize, tileMeters: tileM, bevelInnerRight: true) {
                let leftExt = ModelEntity(mesh: leftExtMesh, materials: [wood.sideStileFront])
                leftExt.position = SIMD3(-(innerWidthMeters / 2 + sideStileWidth / 2), midY - plankThickness / 2, plankFrontZ - cabinetDepth / 2 + 0.002)
                container.addChild(leftExt)
            }
            if let rightExtMesh = makeBeveledStileMesh(size: stileExtSize, tileMeters: tileM, bevelInnerRight: false) {
                let rightExt = ModelEntity(mesh: rightExtMesh, materials: [wood.sideStileFront])
                rightExt.position = SIMD3(innerWidthMeters / 2 + sideStileWidth / 2, midY - plankThickness / 2, plankFrontZ - cabinetDepth / 2 + 0.002)
                container.addChild(rightExt)
            }

            let plankSize = SIMD3<Float>(innerWidthMeters + 0.004, plankThickness, cabinetDepth)
            if let plankMesh = makeBeveledFrontPlankMesh(size: plankSize, tileMeters: tileM, bevel: 0.0020) {
                let plank = ModelEntity(mesh: plankMesh, materials: [wood.plankFront])
                plank.position = SIMD3(0, plankCenterY, plankFrontZ - cabinetDepth / 2)
                container.addChild(plank)
            }

            let floorTop = ModelEntity(
                mesh: MeshResource.generatePlane(width: innerWidthMeters + 0.004, depth: cabinetDepth - 0.0020),
                materials: [wood.shelfFloor]
            )
            floorTop.position = SIMD3(0, floorTopY + 0.0002, plankFrontZ - cabinetDepth / 2 - 0.0012)
            container.addChild(floorTop)

            bookcaseEntity.addChild(container)
            extraDragTierEntity = container
        }

        private func removeTemporaryDragBottomTier() {
            extraDragTierEntity?.removeFromParent()
            extraDragTierEntity = nil
        }

        private func unprojectToPlane(point: CGPoint, planeZ: Float, in arView: ARView) -> SIMD3<Float>? {
            guard let ray = arView.ray(through: point), abs(ray.direction.z) > 0.0001 else { return nil }
            let t = (planeZ - ray.origin.z) / ray.direction.z
            guard t > 0 else { return nil }
            return ray.origin + ray.direction * t
        }

        private func startAutoScroll() {
            stopAutoScroll()
            let link = CADisplayLink(target: self, selector: #selector(handleAutoScrollTick(_:)))
            link.add(to: .main, forMode: .common)
            autoScrollDisplayLink = link
        }

        private func stopAutoScroll() {
            autoScrollDisplayLink?.invalidate()
            autoScrollDisplayLink = nil
        }

        @objc private func handleAutoScrollTick(_ link: CADisplayLink) {
            guard activeDrag != nil, let host else {
                stopAutoScroll()
                return
            }
            let viewportH = Double(host.bounds.height)
            let velocity = BookcaseDragMath.edgeAutoScrollVelocity(
                touchY: Double(latestDragTouchPoint.y),
                viewportHeight: viewportH
            )
            guard abs(velocity) > 0.5 else { return }

            let dt = min(0.05, max(0.001, link.targetTimestamp - link.timestamp))
            let maxOffset = max(0, host.scrollView.contentSize.height - host.bounds.height)
            let nextY = min(maxOffset, max(0, host.scrollView.contentOffset.y + CGFloat(velocity * dt)))
            if abs(nextY - host.scrollView.contentOffset.y) > 0.1 {
                host.scrollView.contentOffset.y = nextY
                syncCameraToScrollOffset()
                updateDraggedBookTransform()
                evaluateDragTarget()
            }
        }

        // MARK: - Raycast Tap Selection & Screen Projection

        @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, activeDrag == nil, let host else { return }
            let point = recognizer.location(in: host.arView)
            let hitResult: Book? = Perf.shared.timed(.shelfTapRaycast) {
                guard let hitEntity = host.arView.entity(at: point),
                      let bookID = resolveBookID(from: hitEntity),
                      let book = currentBooksByID[bookID]
                else { return nil }
                return book
            }
            guard let book = hitResult else { return }
            Perf.shared.startFrameBurst(label: "shelf.focus.open", key: .shelfFocusOpenFrame, duration: 1.05)
            onSelectBook(book)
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
    private var isPaused = false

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

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        updateARViewAttachment()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateARViewAttachment()
    }

    private func updateARViewAttachment() {
        if window == nil || isPaused {
            // The SwiftUI TabView removes non-selected tab controllers from the
            // window and the spread reader overlays the shelf inside the same
            // window. RealityKit's ARView keeps its render loop running while it
            // stays in a superview, blocking the main thread and GPU during
            // reading. Detach it completely so the engine pauses; re-add the same
            // ARView (scene intact) on return instead of rebuilding it.
            if arView.superview != nil {
                Perf.shared.event(isPaused ? "bookcase.arview.pause" : "bookcase.host.detachWindow")
                arView.isHidden = true
                arView.removeFromSuperview()
                Perf.shared.event("bookcase.arview.detachSuperview")
            }
        } else {
            Perf.shared.event("bookcase.host.attachWindow")
            if arView.superview == nil {
                insertSubview(arView, at: 0)
                arView.frame = bounds
                arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                arView.isHidden = false
                Perf.shared.event("bookcase.arview.attachSuperview")
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

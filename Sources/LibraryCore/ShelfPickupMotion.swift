import simd

/// World coordinates in metres. The model origin is the bottom centre, +Z is the spine.
/// Sampling the same path backwards preserves the exact slot even after an interruption.
public struct ShelfPickupMotion {
    public let slot: SIMD3<Float>
    public let height, depth, lip: Float
    public let target: SIMD3<Float>

    public init(slot: SIMD3<Float>, height: Float, depth: Float, lip: Float, target: SIMD3<Float>) {
        self.slot = slot
        self.height = height
        self.depth = depth
        self.lip = lip
        self.target = target
    }

    public struct Pose {
        public let origin: SIMD3<Float>
        public let rotation: simd_quatf
        public let cameraRetreat: Float
        public let focus: Float
    }

    public func pose(at progress: Float, tilt: SIMD2<Float> = .zero, pull: Float = 0,
                     reduced: Bool = false) -> Pose {
        let t = min(1, max(0, progress))
        func ease(_ a: Float, _ b: Float) -> Float {
            let u = min(1, max(0, (t - a) / (b - a)))
            return u * u * (3 - 2 * u)
        }
        let extract = ease(0, 0.395)
        let travel = ease(0.34, 1)
        let centring = ease(0.34, 0.91)
        let turn = ease(0.36, 0.87)
        let wrist = reduced ? 0 : sin(Float.pi * ease(0.38, 0.94))
        let settle = reduced ? 0 : ease(0.76, 0.87) - ease(0.87, 1)
        let focus = ease(0.48, 0.91)
        let yaw = 1.3962634 * turn + 0.024 * settle + tilt.x * 0.435 * focus
        let pitch = -0.07 * turn + 0.072 * wrist + (tilt.y * 0.21 + pull * 0.13) * focus
        let roll = -0.022 * turn - 0.075 * wrist
        let rotation = simd_quatf(angle: roll, axis: [0, 0, 1])
            * simd_quatf(angle: pitch, axis: [1, 0, 0])
            * simd_quatf(angle: yaw, axis: [0, 1, 0])
        // Keep the camera following part of the extraction so outer books stay in view.
        let clearance = lip + depth / 2 + 0.024 - slot.z
        let retreat = clearance * extract * (1 - travel)
        let centre = SIMD3<Float>(0, height / 2, 0)
        var lifted = slot + centre
        lifted.z += clearance * extract
        lifted.y += 0.002 * extract
        var held = target
        held.y -= pull * height * 0.42
        held.z -= pull * 0.045
        // Rotate around a grip near the lower spine. Compensate at rest for exact framing.
        let grip = SIMD3<Float>(0, -height * 0.16, depth * 0.29)
        let arc = (grip - rotation.act(grip)) * (1 - travel)
        var position = lifted + (held - lifted) * SIMD3(centring, centring, travel) + arc
        position.y += wrist * 0.012
        return Pose(origin: position - rotation.act(centre), rotation: rotation,
                    cameraRetreat: retreat * (reduced ? 1 : 0.92), focus: focus)
    }
}

/// A reversal takes a short braking interval. Finishing depends on the actual
/// display clock, so a dropped frame cannot dismiss the overlay before landing.
public struct ShelfPickupClock {
    public private(set) var phase: Float = 0
    private var speed: Float = 1

    public init() {}

    public mutating func advance(seconds: Float, returning: Bool, reduced: Bool) {
        let dt = min(0.04, max(0, seconds))
        let old = speed
        if returning {
            speed = reduced || phase == 1 ? -1 : max(-1, speed - dt * 25)
        } else {
            speed = 1
        }
        let rate = reduced || phase == 1 ? speed : (speed + old) * 0.5
        phase = max(0, min(1, phase + rate * dt / (reduced ? 0.2 : 0.9)))
    }
}

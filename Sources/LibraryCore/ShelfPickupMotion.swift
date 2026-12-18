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
        let turn = ease(0.395, 0.92)
        let wrist = reduced ? 0 : sin(Float.pi * ease(0.38, 0.94))
        let settle = reduced ? 0 : ease(0.76, 0.87) - ease(0.87, 1)
        let focus = ease(0.48, 0.91)
        // Keep the printed spine in view even at the positive drag limit.
        let yaw = Float.pi / 180 * (66 * turn + 0.8 * settle + (tilt.x < 0 ? 19 : 5) * tilt.x * focus)
        let pitch = -0.07 * turn + 0.052 * wrist + (tilt.y * 0.21 + pull * 0.13) * focus
        let roll = -0.022 * turn - 0.042 * wrist
        let rotation = simd_quatf(angle: roll, axis: [0, 0, 1])
            * simd_quatf(angle: pitch, axis: [1, 0, 0])
            * simd_quatf(angle: yaw, axis: [0, 1, 0])
        let clearance = lip + depth / 2 + 0.024 - slot.z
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
        position.y += wrist * 0.008
        return Pose(origin: position - rotation.act(centre), rotation: rotation, focus: focus)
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


/// Centreline in book space. The top turn stays sewn in, while the exposed
/// braid responds to motion at progressively longer periods down its length.
public struct ShelfRibbon {
    public private(set) var points: [SIMD3<Float>] = []
    public let page: Float
    private let lip, exitZ: Float
    private var swing = Array(repeating: SIMD3<Float>.zero, count: 32)
    private var velocity = Array(repeating: SIMD3<Float>.zero, count: 32)
    private var previous = SIMD3<Float>.zero

    public init(width: Float, height: Float, depth: Float, lip: Float, progress: Double) {
        self.lip = lip
        exitZ = depth / 2 - 0.013
        page = (Float(min(0.99, max(0.01, progress))) - 0.5) * max(0, width - 0.00451)
        for i in 0...24 {
            points.append([page, height * (1 - Float(i) / 24) + 0.00045, exitZ])
        }
        update(rotation: simd_quatf(angle: 0, axis: [1,0,0]), speed: .zero, slide: 0, dt: 0)
    }

    public mutating func update(rotation: simd_quatf, speed: SIMD3<Float>, slide: Float, dt: Float) {
        let impulse = previous - speed
        previous = speed
        let length: Float = 0.059
        let run = max(0, lip + 0.0015 - exitZ - slide)
        let free = min(1, max(0, slide / 0.065))
        let down = SIMD3<Float>(0,-1,0)
        var p = points[24]
        points.removeLast(points.count - 25)
        for i in swing.indices {
            let fraction = Float(i + 1) / 32
            let radius = max(0.025, length * fraction)
            let omega = sqrt(9.81 / radius)
            if free == 0 || dt == 0 {
                swing[i] = .zero
                velocity[i] = .zero
            } else {
                velocity[i] += simd_clamp(impulse / radius, SIMD3(repeating: -3), SIMD3(repeating: 3))
                let steps = max(1, Int(ceil(dt * 120)))
                let step = dt / Float(steps)
                for _ in 0..<steps {
                    velocity[i] -= (swing[i] * (omega * omega) + velocity[i] * (1.35 * omega)) * step
                    swing[i] += velocity[i] * step
                }
            }
            var direction = rotation.inverse.act(down + SIMD3(swing[i].x,0,swing[i].z))
            direction = simd_normalize(down + (direction - down) * free)
            let start = length * Float(i) / 32
            let end = length * fraction
            let supported = max(0, min(end, run) - start)
            p.z += supported
            if supported > 0 && end > run { points.append(p) }
            p += direction * (end - start - supported)
            if simd_distance(points.last!, p) > 0.00001 { points.append(p) }
        }
    }
}

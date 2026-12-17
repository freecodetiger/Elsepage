import Testing
import simd
import LibraryCore

@Test func pickupClearsShelfBeforeTurningAndReturnsToSlot() {
    for x: Float in [-0.18, 0, 0.18] {
        for y: Float in [-0.8, -0.4, 0] {
            let start = SIMD3<Float>(x, y, 0.002)
            let path = ShelfPickupMotion(slot: start, height: 0.2, depth: 0.142,
                                         lip: 0.096, target: [0, -0.35, 0.48])
            let home = path.pose(at: 0)
            #expect(simd_distance(home.origin, start) < 0.000001)
            #expect(home.cameraRetreat == 0)
            var previous = home.origin
            for frame in 1...180 {
                let t = Float(frame) / 180
                let pose = path.pose(at: t)
                #expect(simd_distance(previous, pose.origin) < 0.02)
                previous = pose.origin
                if t <= 0.34 {
                    #expect(pose.origin.x == x)
                    #expect(pose.rotation.angle < 0.0001)
                } else {
                    for dx: Float in [-0.03, 0.03] {
                        for dy: Float in [0, 0.2] {
                            let corner = pose.origin + pose.rotation.act([dx, dy, -0.071])
                            #expect(corner.z > 0.096)
                        }
                    }
                }
            }
            let held = path.pose(at: 1)
            let spine = held.rotation.act([0, 0, 1])
            #expect(spine.x > 0.95 && spine.z > 0.1)
            #expect(held.rotation.act([-1, 0, 0]).z > 0.95)
            #expect(simd_distance(held.origin + held.rotation.act([0, 0.1, 0]), path.target) < 0.00001)
            #expect(held.cameraRetreat == 0)
        }
    }
}

@Test func pickupExtremeManipulationStaysOutsideShelfAndNearPlane() {
    // Most constrained framing, with the camera just 20 cm from the held centre.
    let path = ShelfPickupMotion(slot: [0.156, -0.21, 0.008], height: 0.2, depth: 0.142,
                                 lip: 0.096, target: [0, -0.13, 0.276])
    for tilt: SIMD2<Float> in [[-1.06, -1.12], [1.06, -1.12], [-1.06, 1.12], [1.06, 1.12]] {
        for pull: Float in [0, 1] {
            var minClearance = Float.infinity
            var minCameraDistance = Float.infinity
            for frame in stride(from: 120, through: 42, by: -1) {
                let pose = path.pose(at: Float(frame) / 120, tilt: tilt, pull: pull)
                for x: Float in [-0.03, 0.03] {
                    for y: Float in [0, 0.2] {
                        for z: Float in [-0.071, 0.075] {
                            let point = pose.origin + pose.rotation.act([x, y, z])
                            minClearance = min(minClearance, point.z - path.lip)
                            minCameraDistance = min(minCameraDistance, 0.476 + pose.cameraRetreat - point.z)
                        }
                    }
                }
            }
            #expect(minClearance > 0)
            #expect(minCameraDistance > 0.05)
        }
    }
}

@Test func interruptedPickupCanRetraceFromAnyFrame() {
    let path = ShelfPickupMotion(slot: [-0.16, -0.41, 0.004], height: 0.168, depth: 0.142,
                                 lip: 0.096, target: [0.03, -0.2, 0.54])
    for fps: Float in [30, 60, 120] {
        let dt = 1 / fps
        for interruption in [0.09, 0.31, 0.55, 0.83, 1.0] {
            var clock = ShelfPickupClock()
            for _ in 0..<Int(fps * Float(interruption)) {
                clock.advance(seconds: dt, returning: false, reduced: false)
            }
            let initial = clock.phase
            #expect(initial > 0)
            var maxPhase = initial
            for _ in 0..<Int(fps * 1.1) {
                clock.advance(seconds: dt, returning: true, reduced: false)
                maxPhase = max(maxPhase, clock.phase)
                if clock.phase == 0 { break }
            }
            #expect(maxPhase - initial < 0.03)
            #expect(clock.phase == 0)
            #expect(simd_distance(path.pose(at: clock.phase).origin, path.slot) < 0.000001)
        }
    }
    #expect(path.pose(at: -1).origin == path.pose(at: 0).origin)
    #expect(path.pose(at: 2).origin == path.pose(at: 1).origin)
}

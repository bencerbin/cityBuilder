import Foundation
import simd

enum SitePlanDragTarget: Equatable {
    case object(UUID)
    case road(UUID)
    case node(UUID)
    case curvature(RoadSegment)
    case roadEnd(UUID, RoadEnd)
}

struct SitePlanDragSession: Equatable {
    let target: SitePlanDragTarget
    var isBending: Bool {
        if case .curvature = target { return true }
        return false
    }
    /// Frozen for the duration of the gesture so changing bounds cannot move
    /// the coordinate system underneath the user's hand.
    let viewport: PlanViewport
    let startWorldPoint: SIMD2<Float>
    let initialObjectPosition: SIMD3<Float>?
    let initialRoadPosition: SIMD2<Float>?
}

/// Keeps a tap distinct from a manipulation without making dragging feel
/// delayed. The value is deliberately small because the plan is a precise
/// editor, not a coarse touch target.
enum SitePlanGesturePolicy {
    static let manipulationThresholdPoints: CGFloat = 3

    static func hasPassedManipulationThreshold(
        _ translation: CGSize
    ) -> Bool {
        guard translation.width.isFinite, translation.height.isFinite else {
            return false
        }

        let threshold = manipulationThresholdPoints
        return translation.width * translation.width
            + translation.height * translation.height
            >= threshold * threshold
    }
}

struct SitePlanRotationSession: Equatable {
    let roadID: UUID
    let viewport: PlanViewport
    let center: SIMD2<Float>
    let startWorldPoint: SIMD2<Float>
    let initialRotation: Float

    func rotation(at worldPoint: SIMD2<Float>) -> Float {
        RoadRotationSolver.resolve(
            initialRotation: initialRotation,
            center: center,
            startPoint: startWorldPoint,
            currentPoint: worldPoint
        )
    }
}

/// Project the drag onto the chord normal. A quadratic midpoint moves half
/// as far as its control, including for an off-centre subdivided curve.
enum RoadCurveSolver {
    static func offset(_ road: RoadSegment) -> Float {
        guard case .quadratic(let c) = road.alignment else { return 0 }
        return c.y * road.length / 2
    }

    static func resolve(_ road: RoadSegment, delta: SIMD2<Float>, snap: Float) -> RoadAlignment? {
        guard road.length > 0, delta.x.isFinite, delta.y.isFinite else { return nil }
        let normal = SIMD2<Float>(-cos(road.rotation),sin(road.rotation))
        let displacement = simd_dot(delta,normal)
        if abs(displacement) < 0.00001 { return road.alignment }
        let bend = offset(road) + displacement
        guard bend.isFinite else { return nil }
        if abs(bend) <= max(0,snap) { return .straight }
        var forward: Float = 0.5
        if case .quadratic(let c) = road.alignment { forward = c.x }
        var candidate = road
        // Clamp at the first safe radius for the inside edge.
        var low: Float = 0, high = abs(bend)*2/road.length
        let sign: Float = bend < 0 ? -1 : 1
        candidate.alignment = .quadratic(localControl: [forward,sign*high])
        if candidate.fitsAlignment { return candidate.alignment }
        guard high.isFinite else { return nil }
        for _ in 0..<20 {
            let y = (low+high)/2
            candidate.alignment = .quadratic(localControl: [forward,sign*y])
            if candidate.fitsAlignment { low = y } else { high = y }
        }
        return .quadratic(localControl: [forward,sign*low])
    }
}

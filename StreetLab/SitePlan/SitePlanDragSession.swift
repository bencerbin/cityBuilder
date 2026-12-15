import Foundation
import simd

enum SitePlanDragTarget: Equatable {
    case object(UUID)
    case road(UUID)
    case roadEnd(UUID, RoadEnd)
}

struct SitePlanDragSession: Equatable {
    let target: SitePlanDragTarget
    /// Frozen for the duration of the gesture so changing bounds cannot move
    /// the coordinate system underneath the user's hand.
    let viewport: PlanViewport
    let startWorldPoint: SIMD2<Float>
    let initialObjectPosition: SIMD3<Float>?
    let initialRoadPosition: SIMD2<Float>?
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

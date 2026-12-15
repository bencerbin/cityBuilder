import Foundation
import simd

/// Renderer-independent top-down geometry for one canonical urban object.
///
/// The footprint is derived from UrbanObject's canonical transform and size,
/// not from RealityKit entities or imported asset bounds. Plan coordinates use
/// world X/Z, while height remains available for future labels and styling.
struct ObjectPlanGeometry: Identifiable, Equatable {
    let id: UUID
    let kind: UrbanObjectKind
    let assetID: String?
    let color: UrbanColor
    let position: SIMD2<Float>
    let footprintSize: SIMD2<Float>
    let height: Float
    let rotation: Float
    let footprint: [SIMD2<Float>]

    static func make(from object: UrbanObject) -> ObjectPlanGeometry {
        let position = SIMD2<Float>(object.position.x, object.position.z)
        let footprintSize = SIMD2<Float>(object.size.x, object.size.z)
        let halfWidth = max(0, footprintSize.x) / 2
        let halfDepth = max(0, footprintSize.y) / 2

        let localCorners: [SIMD2<Float>] = [
            [-halfWidth, -halfDepth],
            [halfWidth, -halfDepth],
            [halfWidth, halfDepth],
            [-halfWidth, halfDepth]
        ]

        return ObjectPlanGeometry(
            id: object.id,
            kind: object.kind,
            assetID: object.assetID,
            color: object.color,
            position: position,
            footprintSize: footprintSize,
            height: object.size.y,
            rotation: object.rotation,
            footprint: localCorners.map {
                transform($0, position: position, rotation: object.rotation)
            }
        )
    }

    private static func transform(
        _ localPoint: SIMD2<Float>,
        position: SIMD2<Float>,
        rotation: Float
    ) -> SIMD2<Float> {
        let cosine = cos(rotation)
        let sine = sin(rotation)

        return position + SIMD2<Float>(
            cosine * localPoint.x + sine * localPoint.y,
            -sine * localPoint.x + cosine * localPoint.y
        )
    }
}

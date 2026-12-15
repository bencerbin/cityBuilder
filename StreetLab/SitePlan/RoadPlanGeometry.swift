import Foundation
import simd

typealias RoadStripKind = StreetSectionKind
typealias RoadStripSide = StreetSectionSide

struct RoadStrip: Equatable {
    let kind: RoadStripKind
    let side: RoadStripSide
    let width: Float
    let polygon: [SIMD2<Float>]
}

struct RoadPlanGeometry: Equatable {
    let roadID: UUID
    let strips: [RoadStrip]
    let centerline: [SIMD2<Float>]
    let outerPolygon: [SIMD2<Float>]

    var totalStripWidth: Float {
        strips.reduce(0) { $0 + $1.width }
    }

    /// A small plan-space handle placed just beyond the positive road end.
    /// Keeping it outside the road separates rotation from length resizing.
    var rotationHandlePoint: SIMD2<Float> {
        guard centerline.count >= 2 else {
            return centerline.first ?? .zero
        }

        let direction = centerline[1] - centerline[0]
        let length = simd_length(direction)
        guard length > 0.0001 else {
            return centerline[1]
        }

        let normalizedDirection = direction / length
        let perpendicular = SIMD2<Float>(
            -normalizedDirection.y,
            normalizedDirection.x
        )

        return centerline[1]
            + normalizedDirection * 3
            + perpendicular * 3
    }

    /// Builds the top-down geometry for a positioned road.
    ///
    /// RoadSegment uses local X for the cross-section and local Z for the
    /// length. A positive rotation follows the same convention as the
    /// RealityKit street builder: local +Z points toward world +X.
    static func make(from road: RoadSegment) -> RoadPlanGeometry {
        let segments = road.crossSection.segments
        let halfLength = max(0, road.length) / 2

        let strips = segments.map { segment in
            let localCorners: [SIMD2<Float>] = [
                [segment.minX, -halfLength],
                [segment.maxX, -halfLength],
                [segment.maxX, halfLength],
                [segment.minX, halfLength]
            ]

            return RoadStrip(
                kind: segment.kind,
                side: segment.side,
                width: segment.width,
                polygon: localCorners.map {
                    transform($0, position: road.position, rotation: road.rotation)
                }
            )
        }

        let outerPolygon = rectangle(
            minX: -road.crossSection.negativeX.totalWidth,
            maxX: road.crossSection.positiveX.totalWidth,
            length: max(0, road.length),
            position: road.position,
            rotation: road.rotation
        )

        let centerline = [
            transform([0, -halfLength], position: road.position, rotation: road.rotation),
            transform([0, halfLength], position: road.position, rotation: road.rotation)
        ]

        return RoadPlanGeometry(
            roadID: road.id,
            strips: strips,
            centerline: centerline,
            outerPolygon: outerPolygon
        )
    }

    private static func rectangle(
        minX: Float,
        maxX: Float,
        length: Float,
        position: SIMD2<Float>,
        rotation: Float
    ) -> [SIMD2<Float>] {
        let halfLength = length / 2
        return [
            transform([minX, -halfLength], position: position, rotation: rotation),
            transform([maxX, -halfLength], position: position, rotation: rotation),
            transform([maxX, halfLength], position: position, rotation: rotation),
            transform([minX, halfLength], position: position, rotation: rotation)
        ]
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

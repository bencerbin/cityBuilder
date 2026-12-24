import simd

struct PlacementResolution: Equatable {
    let position: SIMD3<Float>
    let isValid: Bool
}

/// Pure coordinate and validity rules for placement gestures.
/// Keeping this separate from RealityKit makes the important placement math
/// straightforward to test.
enum PlacementSolver {
    static func resolve(
        point: SIMD3<Float>,
        in layout: StreetLayout,
        preservingHeight height: Float
    ) -> PlacementResolution {
        let position = SiteCoordinates.world(SiteCoordinates.plan(point), elevation: height)
        return PlacementResolution(
            position: position,
            isValid: layout.contains(position)
        )
    }

    /// Resolves a world-space point against a positioned and rotated road.
    /// The cross-section constraint is evaluated in the road's local X/Z
    /// coordinates, while the returned preview position remains in site space.
    static func resolve(
        point: SIMD3<Float>,
        in road: RoadSegment,
        preservingHeight height: Float
    ) -> PlacementResolution {
        let delta = SiteCoordinates.plan(point) - road.position
        let cosine = cos(road.rotation)
        let sine = sin(road.rotation)
        let localPoint = SIMD2<Float>(
            cosine * delta.x - sine * delta.y,
            sine * delta.x + cosine * delta.y
        )
        let localPosition = SIMD3<Float>(localPoint.x, 0, localPoint.y)

        return PlacementResolution(
            position: SiteCoordinates.world(SiteCoordinates.plan(point), elevation: height),
            isValid: road.crossSection.contains(
                localPosition,
                length: road.length
            )
        )
    }
}

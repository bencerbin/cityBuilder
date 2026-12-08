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
        let position = SIMD3<Float>(point.x, height, point.z)
        return PlacementResolution(
            position: position,
            isValid: layout.contains(position)
        )
    }
}

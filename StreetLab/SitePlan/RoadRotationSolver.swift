import simd

/// Pure plan-space rotation math for a RoadSegment.
///
/// A road's local +Z direction is represented by the plan-space vector
/// [sin(rotation), cos(rotation)]. This keeps the solver aligned with the
/// RealityKit Y-axis rotation used by StreetSceneBuilder.
enum RoadRotationSolver {
    /// Returns the shortest signed angle from `start` to `current`.
    /// Positive values follow RealityKit's positive Y rotation convention.
    static func signedAngle(
        from start: SIMD2<Float>,
        to current: SIMD2<Float>
    ) -> Float {
        let startLength = simd_length(start)
        let currentLength = simd_length(current)
        guard startLength > 0.0001, currentLength > 0.0001 else {
            return 0
        }

        let normalizedStart = start / startLength
        let normalizedCurrent = current / currentLength
        let dot = simd_dot(normalizedStart, normalizedCurrent)
        let cross = normalizedStart.y * normalizedCurrent.x
            - normalizedStart.x * normalizedCurrent.y

        return atan2(cross, dot)
    }

    /// Resolves the road rotation from a continuous pointer movement around
    /// the road center without changing any other road property.
    static func resolve(
        initialRotation: Float,
        center: SIMD2<Float>,
        startPoint: SIMD2<Float>,
        currentPoint: SIMD2<Float>
    ) -> Float {
        let startVector = startPoint - center
        let currentVector = currentPoint - center
        return initialRotation + signedAngle(
            from: startVector,
            to: currentVector
        )
    }
}

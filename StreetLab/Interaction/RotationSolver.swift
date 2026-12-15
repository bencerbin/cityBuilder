import simd

enum RotationSolver {
    /// Returns the signed angle from `start` to `current` on the X/Z plane.
    /// The sign follows RealityKit's positive Y rotation convention.
    static func signedAngleXZ(
        from start: SIMD3<Float>,
        to current: SIMD3<Float>
    ) -> Float {
        let startVector = SIMD3<Float>(start.x, 0, start.z)
        let currentVector = SIMD3<Float>(current.x, 0, current.z)

        let startLength = simd_length(startVector)
        let currentLength = simd_length(currentVector)
        guard startLength > 0.0001, currentLength > 0.0001 else {
            return 0
        }

        let normalizedStart = startVector / startLength
        let normalizedCurrent = currentVector / currentLength
        let dot = simd_dot(normalizedStart, normalizedCurrent)
        let crossY = simd_cross(normalizedStart, normalizedCurrent).y

        return atan2(crossY, dot)
    }
}

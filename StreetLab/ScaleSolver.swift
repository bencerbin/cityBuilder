import Foundation
import simd

enum ScaleAxis: Equatable {
    case x, y, z

    var index: Int {
        switch self {
        case .x: return 0
        case .y: return 1
        case .z: return 2
        }
    }

    var vector: SIMD3<Float> {
        switch self {
        case .x: return [1, 0, 0]
        case .y: return [0, 1, 0]
        case .z: return [0, 0, 1]
        }
    }
}

enum ScaleSide: Equatable {
    case negative, positive

    var sign: Float { self == .positive ? 1 : -1 }
}

struct ScaleCorner: Equatable {
    let x: ScaleSide
    let y: ScaleSide
    let z: ScaleSide

    var direction: SIMD3<Float> {
        [x.sign, y.sign, z.sign]
    }
}

/// A handle identifies a face or corner being dragged.
enum ScaleHandle: Equatable {
    case axis(axis: ScaleAxis, side: ScaleSide)
    case uniform(corner: ScaleCorner)
}

enum ScaleAnchor: Equatable {
    case center
    case opposite
}

struct ScaleConstraints: Equatable {
    let minimumSize: SIMD3<Float>
    let maximumSize: SIMD3<Float>?

    init(
        minimumSize: SIMD3<Float> = [0.1, 0.1, 0.1],
        maximumSize: SIMD3<Float>? = nil
    ) {
        self.minimumSize = minimumSize
        self.maximumSize = maximumSize
    }
}

struct ScaleResolution: Equatable {
    let size: SIMD3<Float>
    /// Offset of the object's center in its local coordinate space.
    let localCenterOffset: SIMD3<Float>

    func worldCenterOffset(for rotation: Float) -> SIMD3<Float> {
        let rotation = simd_quatf(angle: rotation, axis: [0, 1, 0])
        return simd_act(rotation, localCenterOffset)
    }
}

enum ScaleSolver {
    private static let epsilon: Float = 0.0001

    /// Converts a world-space drag into local dimensions and an optional
    /// local center offset. The object's Y-axis rotation is respected.
    static func resolve(
        initialSize: SIMD3<Float>,
        worldDragDelta: SIMD3<Float>,
        objectRotation: Float,
        handle: ScaleHandle,
        anchor: ScaleAnchor = .opposite,
        constraints: ScaleConstraints = ScaleConstraints()
    ) -> ScaleResolution {
        let localDragDelta = localDelta(
            fromWorldDelta: worldDragDelta,
            objectRotation: objectRotation
        )
        let bounds = normalizedBounds(for: constraints)
        let safeInitialSize = SIMD3<Float>(
            max(initialSize.x, epsilon),
            max(initialSize.y, epsilon),
            max(initialSize.z, epsilon)
        )

        switch handle {
        case let .axis(axis, side):
            let index = axis.index
            var size = safeInitialSize
            let requestedDelta = side.sign * localDragDelta[index] * 2
            size[index] = clamp(
                safeInitialSize[index] + requestedDelta,
                lower: bounds.minimum[index],
                upper: bounds.maximum[index]
            )

            let actualDelta = size[index] - safeInitialSize[index]
            let localCenterOffset: SIMD3<Float> = anchor == .opposite
                ? axis.vector * (side.sign * actualDelta / 2)
                : .zero

            return ScaleResolution(size: size, localCenterOffset: localCenterOffset)

        case let .uniform(corner):
            let direction = corner.direction
            let projectedDeltas = [
                direction.x * localDragDelta.x / safeInitialSize.x,
                direction.y * localDragDelta.y / safeInitialSize.y,
                direction.z * localDragDelta.z / safeInitialSize.z
            ]
            let dominantIndex = projectedDeltas.indices.max {
                abs(projectedDeltas[$0]) < abs(projectedDeltas[$1])
            } ?? 0
            let requestedFactor = 1 + projectedDeltas[dominantIndex] * 2
            let minimumFactor = max(
                bounds.minimum.x / safeInitialSize.x,
                bounds.minimum.y / safeInitialSize.y,
                bounds.minimum.z / safeInitialSize.z
            )
            let maximumFactor = min(
                bounds.maximum.x / safeInitialSize.x,
                bounds.maximum.y / safeInitialSize.y,
                bounds.maximum.z / safeInitialSize.z
            )
            let factor = clamp(requestedFactor, lower: minimumFactor, upper: maximumFactor)
            let size = safeInitialSize * factor
            let localCenterOffset = anchor == .opposite
                ? (size - safeInitialSize) * direction / 2
                : .zero

            return ScaleResolution(size: size, localCenterOffset: localCenterOffset)
        }
    }

    static func localDelta(
        fromWorldDelta worldDelta: SIMD3<Float>,
        objectRotation: Float
    ) -> SIMD3<Float> {
        let inverseRotation = simd_quatf(angle: -objectRotation, axis: [0, 1, 0])
        return simd_act(inverseRotation, worldDelta)
    }

    private static func normalizedBounds(
        for constraints: ScaleConstraints
    ) -> (minimum: SIMD3<Float>, maximum: SIMD3<Float>) {
        let minimum = SIMD3<Float>(
            max(constraints.minimumSize.x, epsilon),
            max(constraints.minimumSize.y, epsilon),
            max(constraints.minimumSize.z, epsilon)
        )
        let requestedMaximum = constraints.maximumSize ?? [
            Float.greatestFiniteMagnitude,
            Float.greatestFiniteMagnitude,
            Float.greatestFiniteMagnitude
        ]
        let maximum = SIMD3<Float>(
            max(requestedMaximum.x, minimum.x),
            max(requestedMaximum.y, minimum.y),
            max(requestedMaximum.z, minimum.z)
        )
        return (minimum, maximum)
    }

    private static func clamp(_ value: Float, lower: Float, upper: Float) -> Float {
        min(max(value, lower), upper)
    }
}

import Foundation
import simd

enum ManipulationMode: Equatable {
    case move
    case rotate
    case resize
}

enum ManipulationHandle: Equatable {
    case axis(DragAxis)
    case rotationY
    case scale(ScaleHandle)
}

/// Temporary state for one continuous spatial manipulation.
/// The canonical UrbanObject remains owned by SceneStore; this value only
/// describes the gesture currently in progress.
struct ManipulationSession {
    let objectID: UUID
    let mode: ManipulationMode
    let handle: ManipulationHandle?

    let initialPosition: SIMD3<Float>
    let initialRotation: Float
    let initialSize: SIMD3<Float>
    let startPoint: SIMD3<Float>?

    var lockedAxis: DragAxis?
    var rawPosition: SIMD3<Float>
    var currentPosition: SIMD3<Float>
    var currentRotation: Float
    var currentSize: SIMD3<Float>

    init(
        objectID: UUID,
        mode: ManipulationMode = .move,
        handle: ManipulationHandle? = nil,
        initialPosition: SIMD3<Float>,
        initialRotation: Float = 0,
        initialSize: SIMD3<Float> = .zero,
        startPoint: SIMD3<Float>? = nil
    ) {
        self.objectID = objectID
        self.mode = mode
        self.handle = handle
        self.initialPosition = initialPosition
        self.initialRotation = initialRotation
        self.initialSize = initialSize
        self.startPoint = startPoint
        self.lockedAxis = nil
        self.rawPosition = initialPosition
        self.currentPosition = initialPosition
        self.currentRotation = initialRotation
        self.currentSize = initialSize
    }

    mutating func updateMovePosition(
        rawPosition: SIMD3<Float>,
        preservingHeight height: Float
    ) -> SIMD3<Float> {
        self.rawPosition = rawPosition

        let resolvedPosition: SIMD3<Float>
        switch lockedAxis {
        case .x:
            resolvedPosition = [rawPosition.x, height, initialPosition.z]
        case .y:
            resolvedPosition = [initialPosition.x, rawPosition.y, initialPosition.z]
        case .z:
            resolvedPosition = [initialPosition.x, height, rawPosition.z]
        case .xz, .none:
            resolvedPosition = [rawPosition.x, height, rawPosition.z]
        }

        currentPosition = resolvedPosition
        return resolvedPosition
    }

    mutating func updateRotation(currentPoint: SIMD3<Float>) -> Float {
        guard let startPoint else { return currentRotation }

        let startVector = startPoint - initialPosition
        let currentVector = currentPoint - initialPosition
        let delta = RotationSolver.signedAngleXZ(
            from: startVector,
            to: currentVector
        )

        currentRotation = initialRotation + delta
        return currentRotation
    }

    mutating func updateScale(
        worldDragDelta: SIMD3<Float>,
        anchor: ScaleAnchor = .opposite,
        constraints: ScaleConstraints = ScaleConstraints()
    ) -> ScaleResolution? {
        guard mode == .resize, let scaleHandle = handle?.scaleHandle else {
            return nil
        }

        let resolution = ScaleSolver.resolve(
            initialSize: initialSize,
            worldDragDelta: worldDragDelta,
            objectRotation: initialRotation,
            handle: scaleHandle,
            anchor: anchor,
            constraints: constraints
        )
        currentSize = resolution.size
        currentPosition = initialPosition + resolution.worldCenterOffset(for: initialRotation)
        return resolution
    }
}

private extension ManipulationHandle {
    var scaleHandle: ScaleHandle? {
        guard case let .scale(handle) = self else { return nil }
        return handle
    }
}

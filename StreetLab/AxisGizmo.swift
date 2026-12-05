import Foundation
import RealityKit

enum DragAxis: Equatable {
    case x
    case y
    case z
    case xz
}

struct AxisHandleComponent: Component {
    let objectID: UUID
    let axis: DragAxis
}

/// Builds the temporary X/Y/Z visual guide shown while an object is being dragged.
/// This is a runtime interaction affordance, not part of the canonical urban scene.
@MainActor
enum AxisGizmoBuilder {
    static func make(length: Float, objectID: UUID) -> Entity {
        let root = Entity()
        root.name = "AxisGizmo"

        let thickness = max(length * 0.025, 0.04)

        addHandle(
            name: "XAxis",
            axis: .x,
            size: [length * 2, thickness, thickness],
            collisionSize: [length * 2, thickness * 4, thickness * 4],
            position: .zero,
            endCapPositions: [[-length, 0, 0], [length, 0, 0]],
            endCapRadius: thickness * 1.7,
            color: .red,
            objectID: objectID,
            to: root
        )
        addHandle(
            name: "YAxis",
            axis: .y,
            size: [thickness, length * 2, thickness],
            collisionSize: [thickness * 4, length * 2, thickness * 4],
            position: .zero,
            endCapPositions: [[0, -length, 0], [0, length, 0]],
            endCapRadius: thickness * 1.7,
            color: .green,
            objectID: objectID,
            to: root
        )
        addHandle(
            name: "ZAxis",
            axis: .z,
            size: [thickness, thickness, length * 2],
            collisionSize: [thickness * 4, thickness * 4, length * 2],
            position: .zero,
            endCapPositions: [[0, 0, -length], [0, 0, length]],
            endCapRadius: thickness * 1.7,
            color: .blue,
            objectID: objectID,
            to: root
        )

        return root
    }

    private static func addHandle(
        name: String,
        axis: DragAxis,
        size: SIMD3<Float>,
        collisionSize: SIMD3<Float>,
        position: SIMD3<Float>,
        endCapPositions: [SIMD3<Float>],
        endCapRadius: Float,
        color: SimpleMaterial.Color,
        objectID: UUID,
        to parent: Entity
    ) {
        let handle = Entity()
        handle.name = "\(name)Handle"
        handle.position = position
        handle.components.set(AxisHandleComponent(objectID: objectID, axis: axis))
        handle.components.set(InputTargetComponent())
        handle.components.set(CollisionComponent(shapes: [.generateBox(size: collisionSize)]))

        let axisVisual = ModelEntity(
            mesh: .generateBox(size: size),
            materials: [SimpleMaterial(color: color, isMetallic: false)]
        )
        axisVisual.name = name
        handle.addChild(axisVisual)

        for endCapPosition in endCapPositions {
            let endCap = ModelEntity(
                mesh: .generateSphere(radius: endCapRadius),
                materials: [SimpleMaterial(color: color, isMetallic: false)]
            )
            endCap.name = "AxisEndCap"
            endCap.position = endCapPosition - position
            handle.addChild(endCap)
        }

        parent.addChild(handle)
    }
}

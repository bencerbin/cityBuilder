import Foundation
import RealityKit
import simd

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

enum RotationAxis: Equatable {
    case x
    case y
    case z
}

struct RotationHandleComponent: Component {
    let objectID: UUID
    let axis: RotationAxis
}

struct ScaleHandleComponent: Component {
    let objectID: UUID
    let handle: ScaleHandle
}

/// Builds the temporary X/Y/Z visual guide shown while an object is being dragged.
/// This is a runtime interaction affordance, not part of the canonical urban scene.
@MainActor
enum AxisGizmoBuilder {
    static func make(
        length: Float,
        objectID: UUID,
        objectSize: SIMD3<Float> = [1, 1, 1],
        objectRotation: Float = 0
    ) -> Entity {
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

        addRotationRing(
            radius: length * 0.9,
            thickness: max(thickness * 1.25, 0.05),
            objectID: objectID,
            to: root
        )

        addScaleHandles(
            objectSize: objectSize,
            objectRotation: objectRotation,
            objectID: objectID,
            to: root
        )

        return root
    }

    static func updateScaleHandles(
        in gizmo: Entity,
        objectSize: SIMD3<Float>,
        objectRotation: Float
    ) {
        guard let scaleRoot = gizmo.findEntity(named: "ScaleHandles") else { return }

        scaleRoot.orientation = simd_quatf(angle: objectRotation, axis: [0, 1, 0])
        updateScaleHandlePositions(in: scaleRoot, objectSize: objectSize)
    }

    private static func addScaleHandles(
        objectSize: SIMD3<Float>,
        objectRotation: Float,
        objectID: UUID,
        to parent: Entity
    ) {
        let scaleRoot = Entity()
        scaleRoot.name = "ScaleHandles"
        scaleRoot.orientation = simd_quatf(angle: objectRotation, axis: [0, 1, 0])

        let handleSize = max(min(objectSize.x, min(objectSize.y, objectSize.z)) * 0.12, 0.12)
        let collisionSize = SIMD3(repeating: handleSize * 1.8)
        let material = material(color: .white, opacity: 0.8)

        for (axis, side) in [
            (ScaleAxis.x, ScaleSide.negative),
            (ScaleAxis.x, ScaleSide.positive),
            (ScaleAxis.y, ScaleSide.negative),
            (ScaleAxis.y, ScaleSide.positive),
            (ScaleAxis.z, ScaleSide.negative),
            (ScaleAxis.z, ScaleSide.positive)
        ] {
            let handle = ScaleHandle.axis(axis: axis, side: side)
            addScaleHandle(
                handle,
                objectID: objectID,
                size: handleSize,
                collisionSize: collisionSize,
                material: material,
                to: scaleRoot
            )
        }

        let sides: [ScaleSide] = [.negative, .positive]
        for x in sides {
            for y in sides {
                for z in sides {
                    addScaleHandle(
                        .uniform(corner: ScaleCorner(x: x, y: y, z: z)),
                        objectID: objectID,
                        size: handleSize,
                        collisionSize: collisionSize,
                        material: material,
                        to: scaleRoot
                    )
                }
            }
        }

        updateScaleHandlePositions(in: scaleRoot, objectSize: objectSize)
        parent.addChild(scaleRoot)
    }

    private static func addScaleHandle(
        _ scaleHandle: ScaleHandle,
        objectID: UUID,
        size: Float,
        collisionSize: SIMD3<Float>,
        material: UnlitMaterial,
        to parent: Entity
    ) {
        let handle = Entity()
        handle.name = "ScaleHandle"
        handle.components.set(
            ScaleHandleComponent(objectID: objectID, handle: scaleHandle)
        )
        handle.components.set(InputTargetComponent())
        handle.components.set(
            CollisionComponent(shapes: [.generateBox(size: collisionSize)])
        )
        handle.components.set(HoverEffectComponent())

        let visual = ModelEntity(
            mesh: .generateBox(size: SIMD3(repeating: size)),
            materials: [material]
        )
        visual.name = "ScaleHandleVisual"
        handle.addChild(visual)
        parent.addChild(handle)
    }

    private static func updateScaleHandlePositions(
        in scaleRoot: Entity,
        objectSize: SIMD3<Float>
    ) {
        let halfSize = objectSize / 2
        let gap = max(min(objectSize.x, min(objectSize.y, objectSize.z)) * 0.08, 0.08)

        for child in scaleRoot.children {
            guard let component = child.components[ScaleHandleComponent.self] else { continue }

            switch component.handle {
            case let .axis(axis, side):
                var position = SIMD3<Float>.zero
                position[axis.index] = side.sign * (halfSize[axis.index] + gap)
                child.position = position
            case let .uniform(corner):
                child.position = corner.direction * (halfSize + SIMD3(repeating: gap))
            }
        }
    }

    private static func addRotationRing(
        radius: Float,
        thickness: Float,
        objectID: UUID,
        to parent: Entity
    ) {
        let segmentCount = 32
        let segmentLength = max(
            radius * 2 * tan(Float.pi / Float(segmentCount)) * 1.08,
            thickness
        )

        for index in 0..<segmentCount {
            let angle = Float(index) / Float(segmentCount) * 2 * Float.pi
            let segment = Entity()
            segment.name = "RotationRingSegment\(index)"
            segment.position = [
                cos(angle) * radius,
                0,
                sin(angle) * radius
            ]
            let tangent = SIMD3<Float>(
                -sin(angle),
                0,
                cos(angle)
            )
            segment.orientation = simd_quatf(
                from: SIMD3<Float>(1, 0, 0),
                to: tangent
            )
            segment.components.set(
                RotationHandleComponent(objectID: objectID, axis: .y)
            )

            let visual = ModelEntity(
                mesh: .generateBox(size: [segmentLength, thickness, thickness]),
                materials: [material(color: .yellow, opacity: 0.45)]
            )
            visual.name = "RotationRingVisual"
            segment.addChild(visual)
            segment.components.set(InputTargetComponent())
            segment.components.set(
                CollisionComponent(
                    shapes: [
                        .generateBox(
                            size: [segmentLength * 1.2, thickness * 3, thickness * 1.2]
                        )
                    ]
                )
            )
            segment.components.set(HoverEffectComponent())
            parent.addChild(segment)
        }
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
        handle.components.set(HoverEffectComponent())

        let axisVisual = ModelEntity(
            mesh: .generateBox(size: size),
            materials: [material(color: color, opacity: 0.45)]
        )
        axisVisual.name = name
        handle.addChild(axisVisual)

        for endCapPosition in endCapPositions {
            let coneHeight = max(endCapRadius * 2, 0.12)
            let direction = simd_normalize(endCapPosition - position)
            let endCap = ModelEntity(
                mesh: .generateCone(height: coneHeight, radius: endCapRadius),
                materials: [material(color: color, opacity: 0.45)]
            )
            endCap.name = "AxisEndCap"
            endCap.position = endCapPosition - position - direction * (coneHeight / 2)
            endCap.orientation = simd_quatf(
                from: SIMD3<Float>(0, 1, 0),
                to: direction
            )
            handle.addChild(endCap)
        }

        parent.addChild(handle)
    }

    private static func material(color: SimpleMaterial.Color, opacity: Float) -> UnlitMaterial {
        var material = UnlitMaterial(color: color)
        material.blending = opacity >= 1
            ? .opaque
            : .transparent(opacity: .init(floatLiteral: opacity))
        return material
    }
}

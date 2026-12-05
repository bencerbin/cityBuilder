import RealityKit
import SwiftUI

struct StreetImmersiveView: View {
    @ObservedObject var sceneStore: SceneStore
    @StateObject private var runtime = SceneRuntime()
    @State private var dragSession: DragSession?

    var body: some View {
        RealityView { content in
            content.add(runtime.buildScene(from: sceneStore.proposedScene))
        } update: { _ in
            runtime.synchronize(with: sceneStore.proposedScene)
        }
        .gesture(
            TapGesture()
                .targetedToAnyEntity()
                .onEnded { value in
                    if runtime.isBackgroundSurface(value.entity) {
                        sceneStore.selectedObjectID = nil
                        return
                    }

                    if let axisHandle = runtime.axisHandle(for: value.entity) {
                        sceneStore.selectedObjectID = axisHandle.objectID
                        return
                    }

                    let objectID = runtime.objectID(for: value.entity)
                    guard let objectID else { return }

                    sceneStore.selectedObjectID = objectID
                }
        )
        .onChange(of: sceneStore.selectedObjectID) { _, objectID in
            runtime.updateSelection(to: objectID)
            runtime.updateAxisGizmo(
                for: objectID,
                objectSize: objectID.flatMap { sceneStore.object(with: $0)?.size }
            )
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .targetedToAnyEntity()
                .onChanged { value in
                    let axisHandle = runtime.axisHandle(for: value.entity)
                    let objectID = axisHandle?.objectID ?? runtime.objectID(for: value.entity)

                    guard
                        let objectID,
                        let object = sceneStore.object(with: objectID),
                        let objectEntity = runtime.entity(for: objectID),
                        let parent = objectEntity.parent
                    else { return }

                    if dragSession == nil {
                        dragSession = DragSession(
                            objectID: objectID,
                            initialPosition: object.position
                        )
                        dragSession?.lockedAxis = axisHandle?.axis
                        sceneStore.selectedObjectID = objectID
                        runtime.updateSelection(to: objectID)
                    }

                    guard dragSession?.objectID == objectID else { return }

                    let movement = value.convert(value.translation3D, from: .global, to: parent)
                    guard var session = dragSession else { return }

                    let rawPosition = session.initialPosition + movement
                    let targetPosition = session.update(
                        rawPosition: rawPosition,
                        preservingHeight: session.initialPosition.y
                    )
                    dragSession = session

                    sceneStore.moveObject(
                        id: objectID,
                        to: targetPosition
                    )
                }
                .onEnded { _ in
                    dragSession = nil
                }
        )
    }
}

private struct DragSession {
    let objectID: UUID
    let initialPosition: SIMD3<Float>
    var lockedAxis: DragAxis?
    var rawPosition: SIMD3<Float>
    var currentPosition: SIMD3<Float>

    init(objectID: UUID, initialPosition: SIMD3<Float>) {
        self.objectID = objectID
        self.initialPosition = initialPosition
        self.lockedAxis = nil
        self.rawPosition = initialPosition
        self.currentPosition = initialPosition
    }

    mutating func update(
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
}

@MainActor
private final class SceneRuntime: ObservableObject {
    private let registry = EntityRegistry()
    private var root: Entity?
    private var selectedObjectID: UUID?
    private var axisGizmo: Entity?
    private var axisGizmoObjectID: UUID?

    func buildScene(from model: UrbanScene) -> Entity {
        if let root {
            return root
        }

        let root = StreetSceneBuilder(registry: registry).makeScene(from: model)

        // The model remains in real-world metres. This transform is only for the
        // initial simulator presentation so the whole neighbourhood fits in view.
        root.scale = SIMD3(repeating: 0.10)
        root.position = [0, 0.75, -1.6]

        self.root = root
        return root
    }

    func synchronize(with model: UrbanScene) {
        for object in model.objects {
            guard let entity = registry.entity(for: object.id) else { continue }
            entity.position = object.position
            entity.orientation = simd_quatf(angle: object.rotation, axis: [0, 1, 0])
        }

        if
            let axisGizmo,
            let axisGizmoObjectID,
            let objectEntity = registry.entity(for: axisGizmoObjectID)
        {
            axisGizmo.position = objectEntity.position
        }
    }

    func objectID(for entity: Entity) -> UUID? {
        registry.objectID(for: entity)
    }

    func axisHandle(for entity: Entity) -> AxisHandleComponent? {
        var current: Entity? = entity

        while let candidate = current {
            if let component = candidate.components[AxisHandleComponent.self] {
                return component
            }
            current = candidate.parent
        }

        return nil
    }

    func isBackgroundSurface(_ entity: Entity) -> Bool {
        var current: Entity? = entity

        while let candidate = current {
            if candidate.components[BackgroundSurfaceComponent.self] != nil {
                return true
            }
            current = candidate.parent
        }

        return false
    }

    func entity(for objectID: UUID) -> Entity? {
        registry.entity(for: objectID)
    }

    func updateAxisGizmo(for objectID: UUID?, objectSize: SIMD3<Float>?) {
        guard let objectID, let objectSize else {
            hideAxisGizmo()
            return
        }

        guard let root, let objectEntity = registry.entity(for: objectID) else { return }

        axisGizmo?.removeFromParent()

        let largestDimension = max(objectSize.x, max(objectSize.y, objectSize.z))
        let length = max(1.5, largestDimension * 0.75)
        let gizmo = AxisGizmoBuilder.make(length: length, objectID: objectID)
        gizmo.position = objectEntity.position
        root.addChild(gizmo)

        axisGizmo = gizmo
        axisGizmoObjectID = objectID
    }

    func hideAxisGizmo() {
        axisGizmo?.isEnabled = false
        axisGizmoObjectID = nil
    }

    func updateSelection(to objectID: UUID?) {
        if selectedObjectID == objectID { return }

        if let selectedObjectID {
            setIndicator(for: selectedObjectID, enabled: false)
        }

        if let objectID {
            setIndicator(for: objectID, enabled: true)
        }

        selectedObjectID = objectID
    }

    private func setIndicator(for objectID: UUID, enabled: Bool) {
        guard let entity = registry.entity(for: objectID) else { return }
        entity.children
            .first { $0.components[SelectionIndicatorComponent.self] != nil }?
            .isEnabled = enabled
    }
}

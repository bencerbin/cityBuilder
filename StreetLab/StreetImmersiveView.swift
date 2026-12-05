import RealityKit
import SwiftUI

struct StreetImmersiveView: View {
    @ObservedObject var sceneStore: SceneStore
    @StateObject private var runtime = SceneRuntime()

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
                    guard let objectID = runtime.objectID(for: value.entity) else { return }
                    sceneStore.selectedObjectID = objectID
                    runtime.updateSelection(to: objectID)
                }
        )
        .onChange(of: sceneStore.selectedObjectID) { _, objectID in
            runtime.updateSelection(to: objectID)
        }
    }
}

@MainActor
private final class SceneRuntime: ObservableObject {
    private let registry = EntityRegistry()
    private var root: Entity?
    private var selectedObjectID: UUID?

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
    }

    func objectID(for entity: Entity) -> UUID? {
        registry.objectID(for: entity)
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

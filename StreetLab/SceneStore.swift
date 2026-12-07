import Combine
import Foundation
import simd

/// The shared source of truth for the editable urban scene.
/// RealityKit and SwiftUI both observe this object rather than owning edits themselves.
@MainActor
final class SceneStore: ObservableObject {
    let originalScene: UrbanScene

    @Published var proposedScene: UrbanScene
    @Published var selectedObjectID: UUID?

    init(scene: UrbanScene = .demo) {
        self.originalScene = scene
        self.proposedScene = scene
    }

    func object(with id: UUID) -> UrbanObject? {
        proposedScene.objects.first { $0.id == id }
    }

    func moveObject(id: UUID, to position: SIMD3<Float>) {
        guard let index = proposedScene.objects.firstIndex(where: { $0.id == id }) else { return }

        var scene = proposedScene
        scene.objects[index].position = position
        proposedScene = scene
    }

    func rotateObject(id: UUID, to rotation: Float) {
        guard let index = proposedScene.objects.firstIndex(where: { $0.id == id }) else { return }

        var scene = proposedScene
        scene.objects[index].rotation = rotation
        proposedScene = scene
    }

    @discardableResult
    func addObject(_ object: UrbanObject) -> UUID {
        var scene = proposedScene
        scene.objects.append(object)
        proposedScene = scene
        return object.id
    }
}

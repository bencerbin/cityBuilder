import Combine
import Foundation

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
}

import Combine
import Foundation
import simd

/// The shared source of truth for the editable urban scene.
/// RealityKit and SwiftUI both observe this object rather than owning edits themselves.
@MainActor
final class SceneStore: ObservableObject {
    let originalScene: UrbanScene
    private let history = SceneHistory()
    private var activeHistoryTransaction: (label: String, before: UrbanScene)?

    @Published var proposedScene: UrbanScene
    @Published var selectedObjectID: UUID?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    init(scene: UrbanScene = .demo) {
        self.originalScene = scene
        self.proposedScene = scene
    }

    func object(with id: UUID) -> UrbanObject? {
        proposedScene.objects.first { $0.id == id }
    }

    /// Begins a transaction for a continuous gesture such as dragging.
    /// All intermediate scene updates are collapsed into one history entry.
    func beginHistoryTransaction(_ label: String) {
        guard activeHistoryTransaction == nil else { return }
        activeHistoryTransaction = (label, proposedScene)
    }

    /// Commits the current gesture as one undoable edit.
    func endHistoryTransaction() {
        guard let transaction = activeHistoryTransaction else { return }
        activeHistoryTransaction = nil
        recordHistory(
            label: transaction.label,
            before: transaction.before,
            after: proposedScene
        )
    }

    @discardableResult
    func undo() -> Bool {
        guard let scene = history.undo() else { return false }
        proposedScene = scene
        refreshHistoryState()
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let scene = history.redo() else { return false }
        proposedScene = scene
        refreshHistoryState()
        return true
    }

    func moveObject(id: UUID, to position: SIMD3<Float>) {
        guard let index = proposedScene.objects.firstIndex(where: { $0.id == id }) else { return }

        let before = proposedScene
        var scene = proposedScene
        scene.objects[index].position = position
        proposedScene = scene
        recordHistoryIfNeeded(label: "Move object", before: before)
    }

    func rotateObject(id: UUID, to rotation: Float) {
        guard let index = proposedScene.objects.firstIndex(where: { $0.id == id }) else { return }

        let before = proposedScene
        var scene = proposedScene
        scene.objects[index].rotation = rotation
        proposedScene = scene
        recordHistoryIfNeeded(label: "Rotate object", before: before)
    }

    @discardableResult
    func resizeObject(
        id: UUID,
        to size: SIMD3<Float>,
        position: SIMD3<Float>? = nil
    ) -> Bool {
        guard
            let index = proposedScene.objects.firstIndex(where: { $0.id == id }),
            size.x.isFinite,
            size.y.isFinite,
            size.z.isFinite,
            size.x > 0,
            size.y > 0,
            size.z > 0
        else { return false }

        let before = proposedScene
        var scene = proposedScene
        scene.objects[index].size = size

        if let position {
            scene.objects[index].position = position
        }

        proposedScene = scene
        recordHistoryIfNeeded(label: "Resize object", before: before)
        return true
    }

    @discardableResult
    func deleteObject(id: UUID) -> Bool {
        guard proposedScene.objects.contains(where: { $0.id == id }) else {
            return false
        }

        let before = proposedScene
        var scene = proposedScene
        scene.objects.removeAll { $0.id == id }
        proposedScene = scene

        if selectedObjectID == id {
            selectedObjectID = nil
        }

        recordHistoryIfNeeded(label: "Delete object", before: before)
        return true
    }

    @discardableResult
    func addObject(_ object: UrbanObject) -> UUID {
        let before = proposedScene
        var scene = proposedScene
        scene.objects.append(object)
        proposedScene = scene
        recordHistoryIfNeeded(label: "Add object", before: before)
        return object.id
    }

    private func recordHistoryIfNeeded(label: String, before: UrbanScene) {
        guard activeHistoryTransaction == nil else { return }
        recordHistory(label: label, before: before, after: proposedScene)
    }

    private func recordHistory(label: String, before: UrbanScene, after: UrbanScene) {
        history.record(label: label, before: before, after: after)
        refreshHistoryState()
    }

    private func refreshHistoryState() {
        canUndo = history.canUndo
        canRedo = history.canRedo
    }
}

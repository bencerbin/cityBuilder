import Foundation

/// A reversible edit represented by the canonical scene before and after it.
/// RealityKit entities and SwiftUI views are intentionally not part of history.
struct SceneHistoryEntry: Equatable {
    let label: String
    let before: SiteScene
    let after: SiteScene
}

/// Snapshot-based history for the current MVP.
/// The storage can later be replaced with command or delta entries without
/// changing SceneStore's public undo/redo API.
final class SceneHistory {
    private(set) var undoStack: [SceneHistoryEntry] = []
    private(set) var redoStack: [SceneHistoryEntry] = []

    let maximumDepth: Int

    init(maximumDepth: Int = 50) {
        self.maximumDepth = maximumDepth
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    func record(label: String, before: SiteScene, after: SiteScene) {
        guard before != after else { return }

        undoStack.append(
            SceneHistoryEntry(
                label: label,
                before: before,
                after: after
            )
        )
        redoStack.removeAll()

        if undoStack.count > maximumDepth {
            undoStack.removeFirst(undoStack.count - maximumDepth)
        }
    }

    func undo() -> SiteScene? {
        guard let entry = undoStack.popLast() else { return nil }
        redoStack.append(entry)
        return entry.before
    }

    func redo() -> SiteScene? {
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(entry)
        return entry.after
    }
}

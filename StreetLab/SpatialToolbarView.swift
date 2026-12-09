import SwiftUI

/// The compact set of tools available while editing the immersive scene.
/// The window itself is system-positioned and can be moved like the catalogue.
struct SpatialToolbarView: View {
    @ObservedObject var sceneStore: SceneStore
    @State private var activeTool: SpatialTool = .select

    var body: some View {
        HStack(spacing: 14) {
            toolButton(.select) {
                activeTool = .select
            }

            Divider()
                .frame(height: 28)

            toolButton(.delete) {
                guard let selectedObjectID = sceneStore.selectedObjectID else { return }
                sceneStore.deleteObject(id: selectedObjectID)
                activeTool = .select
            }
            .disabled(sceneStore.selectedObjectID == nil)

            toolButton(.undo) {
                sceneStore.undo()
            }
            .disabled(!sceneStore.canUndo)

            toolButton(.redo) {
                sceneStore.redo()
            }
            .disabled(!sceneStore.canRedo)
        }
        .padding(12)
        .frame(width: 238, height: 68)
        .glassBackgroundEffect()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Street editing tools")
    }

    private func toolButton(_ tool: SpatialTool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: tool.systemImageName)
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(activeTool == tool ? Color.accentColor : Color.primary)
        .help(tool.title)
        .accessibilityLabel(tool.title)
    }
}

enum SpatialTool: String, CaseIterable {
    case select
    case delete
    case undo
    case redo

    var title: String {
        rawValue.capitalized
    }

    var systemImageName: String {
        switch self {
        case .select: return "cursorarrow.rays"
        case .delete: return "trash"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        }
    }
}

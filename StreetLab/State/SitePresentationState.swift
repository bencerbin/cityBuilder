import Combine
import Foundation

/// Presentation-only state shared by the site plan and immersive scene.
///
/// This does not change the metre-based SiteScene. It controls how much of
/// that scene is shown in each presentation and is intentionally separate from
/// SceneStore's undoable urban edits.
struct SitePresentationState: Equatable {
    static let defaultViewportScale: Float = 1
    static let minimumViewportScale: Float = 0.25
    static let maximumViewportScale: Float = 4

    var viewportScaleMultiplier: Float = defaultViewportScale
}

@MainActor
final class SitePresentationStore: ObservableObject {
    @Published private(set) var state: SitePresentationState

    init(state: SitePresentationState = SitePresentationState()) {
        self.state = state
    }

    /// Updates the shared display scale without changing canonical geometry.
    func setViewportScaleMultiplier(_ multiplier: Float) {
        guard multiplier.isFinite else { return }

        state.viewportScaleMultiplier = min(
            max(
                multiplier,
                SitePresentationState.minimumViewportScale
            ),
            SitePresentationState.maximumViewportScale
        )
    }
}

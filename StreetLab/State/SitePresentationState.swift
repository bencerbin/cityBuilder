import Combine
import Foundation

/// Presentation-only state shared by the site plan and immersive scene.
///
/// This does not change the metre-based SiteScene. It controls how much of
/// that scene is shown in each presentation and is intentionally separate from
/// SceneStore's undoable urban edits.
struct SitePresentationState: Equatable {
    static let minimumViewportWidth: Float = 1
    static let minimumViewportDepth: Float = 1
    static let minimumImmersiveScale: Float = 0.25
    static let maximumImmersiveScale: Float = 4

    /// The world-space rectangle shown by the 2D plan.
    var planViewport: SitePlanViewport

    /// Defines how the shared plan viewport should affect the 3D presentation.
    var presentationMode: SitePresentationMode

    init(
        planViewport: SitePlanViewport = SitePlanViewport(),
        presentationMode: SitePresentationMode = .tabletop
    ) {
        self.planViewport = planViewport
        self.presentationMode = presentationMode
    }
}

@MainActor
final class SitePresentationStore: ObservableObject {
    @Published private(set) var state: SitePresentationState

    init(state: SitePresentationState = SitePresentationState()) {
        self.state = state
    }

    /// Updates the plan camera rectangle without changing canonical geometry.
    func setPlanViewport(
        _ viewport: SitePlanViewport,
        limits: PlanBounds? = nil
    ) {
        guard viewport.areFinite else { return }

        state.planViewport = limits.map {
            viewport.clamped(
                to: $0,
                minimumSize: [
                    SitePresentationState.minimumViewportWidth,
                    SitePresentationState.minimumViewportDepth
                ]
            )
        } ?? viewport
    }

    func setPresentationMode(_ mode: SitePresentationMode) {
        state.presentationMode = mode
    }
}

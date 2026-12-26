import Foundation

/// High-level interaction mode for the site-plan canvas.
///
/// Select mode preserves the existing object and road editing gestures.
/// Draw-road mode gives the canvas ownership of a drag until the draft is
/// explicitly committed or cancelled.
enum SitePlanInteractionMode: Equatable {
    case select
    case drawRoad
    case addNode
    case terrain

    var allowsRoadEditor: Bool {
        self == .select
    }
}

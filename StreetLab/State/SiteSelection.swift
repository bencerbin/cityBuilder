import Foundation

/// Shared selection identity for both the immersive scene and the 2D plan.
/// Selection is interaction state, not an undoable scene edit.
enum SiteSelection: Equatable {
    case object(UUID)
    case road(UUID)
    case node(UUID)
    case roadStrip(UUID, StreetSectionSide, StreetSectionKind)
}

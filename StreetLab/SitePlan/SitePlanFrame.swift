import CoreGraphics
import Foundation

/// The synchronized geometry and coordinate conversion used by one plan view
/// layout pass. Rendering and gestures should consume the same frame so they
/// cannot disagree about bounds or screen-to-world conversion.
struct SitePlanFrame: Equatable {
    let projection: SitePlanProjection
    let viewport: PlanViewport

    /// Creates a frame fitted to the projected site bounds.
    init(
        site: SiteScene,
        canvasSize: CGSize,
        padding: CGFloat = 24
    ) {
        let projection = SitePlanProjection.make(from: site)
        self.init(
            projection: projection,
            canvasSize: canvasSize,
            padding: padding,
            viewport: SitePlanViewport(bounds: projection.bounds)
        )
    }

    /// Creates a frame using the shared world-space camera rectangle.
    init(
        site: SiteScene,
        viewport: SitePlanViewport,
        canvasSize: CGSize,
        padding: CGFloat = 24
    ) {
        self.init(
            projection: SitePlanProjection.make(from: site),
            canvasSize: canvasSize,
            padding: padding,
            viewport: viewport
        )
    }

    init(
        projection: SitePlanProjection,
        canvasSize: CGSize,
        padding: CGFloat = 24,
        viewport: SitePlanViewport
    ) {
        self.projection = projection
        self.viewport = PlanViewport(
            visibleBounds: viewport,
            canvasSize: canvasSize,
            padding: padding
        )
    }
}

import CoreGraphics
import Foundation

/// The synchronized geometry and coordinate conversion used by one plan view
/// layout pass. Rendering and gestures should consume the same frame so they
/// cannot disagree about bounds or screen-to-world conversion.
struct SitePlanFrame: Equatable {
    let projection: SitePlanProjection
    let boundary: SiteBoundary
    let viewport: PlanViewport

    init(
        site: SiteScene,
        canvasSize: CGSize,
        padding: CGFloat = 24,
        viewport: PlanViewport? = nil
    ) {
        let projection = SitePlanProjection.make(from: site)
        self.projection = projection
        self.boundary = site.boundary
        self.viewport = viewport ?? PlanViewport(
            bounds: projection.bounds,
            canvasSize: canvasSize,
            padding: padding
        )
    }

    init(
        projection: SitePlanProjection,
        canvasSize: CGSize,
        padding: CGFloat = 24
    ) {
        self.projection = projection
        self.boundary = SiteBoundary(
            polygon: PlanPolygon(points: projection.boundary)
        )
        self.viewport = PlanViewport(
            bounds: projection.bounds,
            canvasSize: canvasSize,
            padding: padding
        )
    }
}

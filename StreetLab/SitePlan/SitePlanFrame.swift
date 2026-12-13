import CoreGraphics
import Foundation

/// The synchronized geometry and coordinate conversion used by one plan view
/// layout pass. Rendering and gestures should consume the same frame so they
/// cannot disagree about bounds or screen-to-world conversion.
struct SitePlanFrame: Equatable {
    let projection: SitePlanProjection
    let viewport: PlanViewport

    init(
        site: SiteScene,
        canvasSize: CGSize,
        padding: CGFloat = 24,
        scaleMultiplier: Float = SitePresentationState.defaultViewportScale
    ) {
        let projection = SitePlanProjection.make(from: site)
        self.init(
            projection: projection,
            canvasSize: canvasSize,
            padding: padding,
            scaleMultiplier: scaleMultiplier
        )
    }

    init(
        projection: SitePlanProjection,
        canvasSize: CGSize,
        padding: CGFloat = 24,
        scaleMultiplier: Float = SitePresentationState.defaultViewportScale
    ) {
        self.projection = projection
        self.viewport = PlanViewport(
            bounds: projection.bounds,
            canvasSize: canvasSize,
            padding: padding,
            scaleMultiplier: scaleMultiplier
        )
    }
}

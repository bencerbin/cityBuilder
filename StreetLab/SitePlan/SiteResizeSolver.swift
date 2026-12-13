import simd

/// Result of resolving one anchored site-plan resize gesture.
struct SiteResizeResolution: Equatable {
    let scaleMultiplier: Float
}

/// Pure math for the future minimap/site-frame resize handle.
///
/// The plan is two-dimensional X/Z space. A diagonal drag changes the
/// presentation scale uniformly; it never changes canonical metre-based scene
/// values. The opposite corner acts as the fixed anchor.
enum SiteResizeSolver {
    private static let minimumDistance: Float = 0.0001

    static func resolve(
        anchor: SIMD2<Float>,
        initialHandle: SIMD2<Float>,
        currentHandle: SIMD2<Float>,
        initialScale: Float = SitePresentationState.defaultViewportScale,
        minimumScale: Float = SitePresentationState.minimumViewportScale,
        maximumScale: Float = SitePresentationState.maximumViewportScale
    ) -> SiteResizeResolution {
        let safeMinimum = min(minimumScale, maximumScale)
        let safeMaximum = max(minimumScale, maximumScale)
        let safeInitialScale = clamped(
            initialScale,
            minimum: safeMinimum,
            maximum: safeMaximum
        )

        let initialDistance = simd_length(initialHandle - anchor)
        let currentDistance = simd_length(currentHandle - anchor)

        guard
            initialDistance.isFinite,
            currentDistance.isFinite,
            initialDistance > minimumDistance
        else {
            return SiteResizeResolution(
                scaleMultiplier: safeInitialScale
            )
        }

        let requestedScale = safeInitialScale
            * currentDistance
            / initialDistance

        return SiteResizeResolution(
            scaleMultiplier: clamped(
                requestedScale,
                minimum: safeMinimum,
                maximum: safeMaximum
            )
        )
    }

    /// Applies a uniform presentation scale around the fixed anchor.
    static func scaledPoint(
        _ point: SIMD2<Float>,
        around anchor: SIMD2<Float>,
        by scaleMultiplier: Float
    ) -> SIMD2<Float> {
        anchor + (point - anchor) * scaleMultiplier
    }

    private static func clamped(
        _ value: Float,
        minimum: Float,
        maximum: Float
    ) -> Float {
        guard value.isFinite else { return minimum }
        return min(max(value, minimum), maximum)
    }
}

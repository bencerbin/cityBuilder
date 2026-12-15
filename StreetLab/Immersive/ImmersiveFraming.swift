import Foundation
import simd

/// Presentation mode controls how a plan viewport is interpreted by the 3D
/// presentation. It never changes canonical SiteScene measurements.
enum SitePresentationMode: Equatable {
    /// The scene may be scaled to frame the selected plan rectangle.
    case tabletop

    /// The scene remains at its base real-world presentation scale; only the
    /// focus is translated.
    case immersive
}

/// Stable transform values used as the starting point for RealityKit framing.
/// Keeping these values in one model prevents repeated updates from applying
/// transforms on top of already-transformed values.
struct SceneBaseTransform: Equatable {
    let position: SIMD3<Float>
    let scale: Float

    static let `default` = SceneBaseTransform(
        position: [0, 0.75, -1.6],
        scale: 0.10
    )
}

struct ImmersiveFraming: Equatable {
    let focus: SIMD2<Float>
    let rootPosition: SIMD3<Float>
    let rootScale: Float
    let scaleMultiplier: Float
}

/// Pure math that maps a plan viewport into an absolute RealityKit root
/// presentation transform.
enum ImmersiveFramingSolver {
    static func resolve(
        viewport: SitePlanViewport,
        mode: SitePresentationMode,
        baseTransform: SceneBaseTransform = .default,
        referenceViewportSize: SIMD2<Float> = [36, 36],
        minimumScaleMultiplier: Float = 0.25,
        maximumScaleMultiplier: Float = 4
    ) -> ImmersiveFraming {
        let safeBaseScale = finitePositive(baseTransform.scale, fallback: 0.1)
        let safeReferenceSize = SIMD2<Float>(
            finitePositive(referenceViewportSize.x, fallback: 1),
            finitePositive(referenceViewportSize.y, fallback: 1)
        )
        let safeMinimum = min(
            finitePositive(minimumScaleMultiplier, fallback: 0.25),
            finitePositive(maximumScaleMultiplier, fallback: 4)
        )
        let safeMaximum = max(
            finitePositive(minimumScaleMultiplier, fallback: 0.25),
            finitePositive(maximumScaleMultiplier, fallback: 4)
        )

        let requestedMultiplier: Float
        switch mode {
        case .immersive:
            requestedMultiplier = 1
        case .tabletop:
            let widthRatio = safeReferenceSize.x / max(viewport.size.x, 0.001)
            let depthRatio = safeReferenceSize.y / max(viewport.size.y, 0.001)
            requestedMultiplier = max(widthRatio, depthRatio)
        }

        let multiplier = min(
            max(requestedMultiplier, safeMinimum),
            safeMaximum
        )
        let rootScale = safeBaseScale * multiplier
        let focus = viewport.center
        let rootPosition = SIMD3<Float>(
            baseTransform.position.x - focus.x * rootScale,
            finite(baseTransform.position.y, fallback: 0),
            baseTransform.position.z - focus.y * rootScale
        )

        return ImmersiveFraming(
            focus: focus,
            rootPosition: rootPosition,
            rootScale: rootScale,
            scaleMultiplier: multiplier
        )
    }

    private static func finitePositive(
        _ value: Float,
        fallback: Float
    ) -> Float {
        guard value.isFinite, value > 0 else { return fallback }
        return value
    }

    private static func finite(
        _ value: Float,
        fallback: Float
    ) -> Float {
        value.isFinite ? value : fallback
    }
}

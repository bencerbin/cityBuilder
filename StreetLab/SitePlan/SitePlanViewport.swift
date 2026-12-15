import Foundation
import simd

/// The world-space rectangle currently shown by the site-plan editor.
///
/// This is presentation state, not site geometry. Changing it moves or
/// resizes the plan camera without changing any roads, buildings, or objects.
struct SitePlanViewport: Equatable {
    var bounds: PlanBounds

    init(bounds: PlanBounds = .defaultBounds) {
        self.bounds = bounds
    }

    init(center: SIMD2<Float>, size: SIMD2<Float>) {
        let safeWidth = max(abs(size.x), 0.001)
        let safeDepth = max(abs(size.y), 0.001)
        self.bounds = PlanBounds(
            minX: center.x - safeWidth / 2,
            maxX: center.x + safeWidth / 2,
            minZ: center.y - safeDepth / 2,
            maxZ: center.y + safeDepth / 2
        )
    }

    var center: SIMD2<Float> {
        [
            (bounds.minX + bounds.maxX) / 2,
            (bounds.minZ + bounds.maxZ) / 2
        ]
    }

    var size: SIMD2<Float> {
        [max(bounds.width, 0.001), max(bounds.depth, 0.001)]
    }

    var areFinite: Bool {
        bounds.areFinite && size.x.isFinite && size.y.isFinite
    }

    func translated(by delta: SIMD2<Float>) -> SitePlanViewport {
        SitePlanViewport(
            bounds: PlanBounds(
                minX: bounds.minX + delta.x,
                maxX: bounds.maxX + delta.x,
                minZ: bounds.minZ + delta.y,
                maxZ: bounds.maxZ + delta.y
            )
        )
    }

    /// Keeps the viewport inside a configured site extent while preserving
    /// its dimensions whenever the extent is large enough.
    func clamped(
        to limits: PlanBounds,
        minimumSize: SIMD2<Float> = [1, 1]
    ) -> SitePlanViewport {
        guard limits.areFinite else { return self }

        let safeMinimumSize = SIMD2<Float>(
            max(minimumSize.x.isFinite ? minimumSize.x : 1, 0.001),
            max(minimumSize.y.isFinite ? minimumSize.y : 1, 0.001)
        )
        let width = min(
            max(size.x, safeMinimumSize.x),
            max(limits.width, safeMinimumSize.x)
        )
        let depth = min(
            max(size.y, safeMinimumSize.y),
            max(limits.depth, safeMinimumSize.y)
        )
        let centerX = clampedCenter(
            center.x,
            extent: width,
            minimum: limits.minX,
            maximum: limits.maxX
        )
        let centerZ = clampedCenter(
            center.y,
            extent: depth,
            minimum: limits.minZ,
            maximum: limits.maxZ
        )

        return SitePlanViewport(
            center: [centerX, centerZ],
            size: [width, depth]
        )
    }

    private func clampedCenter(
        _ value: Float,
        extent: Float,
        minimum: Float,
        maximum: Float
    ) -> Float {
        let halfExtent = extent / 2
        return min(
            max(value, minimum + halfExtent),
            maximum - halfExtent
        )
    }
}

enum SiteViewportHandle: Equatable, CaseIterable, Hashable {
    case left
    case right
    case top
    case bottom
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
}

struct SiteViewportResizeResolution: Equatable {
    let viewport: SitePlanViewport
}

/// Pure world-space math for resizing a site-plan viewport.
enum SiteViewportResizeSolver {
    static func resolve(
        viewport: SitePlanViewport,
        handle: SiteViewportHandle,
        currentPoint: SIMD2<Float>,
        minimumSize: SIMD2<Float> = [1, 1],
        limits: PlanBounds? = nil
    ) -> SiteViewportResizeResolution {
        guard currentPoint.x.isFinite, currentPoint.y.isFinite else {
            return SiteViewportResizeResolution(viewport: viewport)
        }

        let safeMinimumSize = SIMD2<Float>(
            max(minimumSize.x.isFinite ? minimumSize.x : 1, 0.001),
            max(minimumSize.y.isFinite ? minimumSize.y : 1, 0.001)
        )
        let initial = viewport.bounds
        var minX = initial.minX
        var maxX = initial.maxX
        var minZ = initial.minZ
        var maxZ = initial.maxZ

        switch handle {
        case .left, .topLeft, .bottomLeft:
            minX = min(currentPoint.x, maxX - safeMinimumSize.x)
        case .right, .topRight, .bottomRight:
            maxX = max(currentPoint.x, minX + safeMinimumSize.x)
        case .top, .bottom:
            break
        }

        switch handle {
        case .top, .topLeft, .topRight:
            maxZ = max(currentPoint.y, minZ + safeMinimumSize.y)
        case .bottom, .bottomLeft, .bottomRight:
            minZ = min(currentPoint.y, maxZ - safeMinimumSize.y)
        case .left, .right:
            break
        }

        let resized = SitePlanViewport(
            bounds: PlanBounds(
                minX: minX,
                maxX: maxX,
                minZ: minZ,
                maxZ: maxZ
            )
        )
        let constrained = limits.map {
            resized.clamped(to: $0, minimumSize: safeMinimumSize)
        } ?? resized

        return SiteViewportResizeResolution(viewport: constrained)
    }
}

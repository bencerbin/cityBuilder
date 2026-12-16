import CoreGraphics
import Foundation
import simd

/// The horizontal X/Z extent represented by a site-plan viewport.
///
/// Plan coordinates use X horizontally and Z vertically. The Y coordinate
/// from the 3D scene is intentionally not part of these bounds.
struct PlanBounds: Equatable {
    let minX: Float
    let maxX: Float
    let minZ: Float
    let maxZ: Float

    init(minX: Float, maxX: Float, minZ: Float, maxZ: Float) {
        self.minX = minX
        self.maxX = maxX
        self.minZ = minZ
        self.maxZ = maxZ
    }

    static let defaultBounds = PlanBounds(
        minX: -10,
        maxX: 10,
        minZ: -10,
        maxZ: 10
    )

    var width: Float {
        maxX - minX
    }

    var depth: Float {
        maxZ - minZ
    }
}

/// Converts between real-world plan coordinates and Canvas coordinates.
///
/// The conversion preserves the same scale on X and Z so a one-metre square
/// remains square on screen. Any unused space caused by aspect-ratio fitting
/// is centered inside the viewport.
struct PlanViewport: Equatable {
    let bounds: PlanBounds
    let canvasSize: CGSize
    let padding: CGFloat

    init(
        bounds: PlanBounds = .defaultBounds,
        canvasSize: CGSize,
        padding: CGFloat = 24
    ) {
        self.bounds = bounds
        self.canvasSize = canvasSize
        self.padding = max(0, padding)
    }

    func screenPoint(for worldPoint: SIMD2<Float>) -> CGPoint {
        let layout = layoutMetrics
        return CGPoint(
            x: layout.origin.x + CGFloat(worldPoint.x - bounds.minX) * layout.scale,
            y: layout.origin.y + CGFloat(bounds.maxZ - worldPoint.y) * layout.scale
        )
    }

    func worldPoint(from screenPoint: CGPoint) -> SIMD2<Float> {
        let layout = layoutMetrics
        return SIMD2<Float>(
            bounds.minX + Float((screenPoint.x - layout.origin.x) / layout.scale),
            bounds.maxZ - Float((screenPoint.y - layout.origin.y) / layout.scale)
        )
    }

    /// Converts a screen-space distance into the equivalent plan-space
    /// distance. Interaction thresholds should use this instead of a fixed
    /// metre value so snapping feels consistent at every zoom level.
    func worldDistance(forScreenDistance distance: CGFloat) -> Float {
        guard distance.isFinite else { return 0 }
        return Float(max(0, distance) / layoutMetrics.scale)
    }

    private var layoutMetrics: LayoutMetrics {
        let safeWidth = max(CGFloat(bounds.width), 0.001)
        let safeDepth = max(CGFloat(bounds.depth), 0.001)
        let availableWidth = max(canvasSize.width - padding * 2, 0.001)
        let availableHeight = max(canvasSize.height - padding * 2, 0.001)
        let scale = min(
            availableWidth / safeWidth,
            availableHeight / safeDepth
        )

        let renderedSize = CGSize(
            width: safeWidth * scale,
            height: safeDepth * scale
        )
        let origin = CGPoint(
            x: padding + max(availableWidth - renderedSize.width, 0) / 2,
            y: padding + max(availableHeight - renderedSize.height, 0) / 2
        )

        return LayoutMetrics(origin: origin, scale: scale)
    }

    private struct LayoutMetrics: Equatable {
        let origin: CGPoint
        let scale: CGFloat
    }
}

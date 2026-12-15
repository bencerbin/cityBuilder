import CoreGraphics
import Foundation
import simd

/// Geometry shared by the minimap renderer and its resize gesture.
struct SiteMiniMapGeometry: Equatable {
    let mapViewport: PlanViewport
    let viewportRect: CGRect
    let resizeHandleRect: CGRect
    let resizeAnchor: SIMD2<Float>
    let initialHandle: SIMD2<Float>

    init(
        projection: SitePlanProjection,
        viewport: SitePlanViewport,
        minimapSize: CGSize,
        padding: CGFloat = 10,
        handleSize: CGFloat = 18
    ) {
        let mapViewport = PlanViewport(
            visibleBounds: SitePlanViewport(bounds: projection.bounds),
            canvasSize: minimapSize,
            padding: padding
        )
        let visibleBounds = viewport.bounds
        let topLeft = mapViewport.screenPoint(
            for: [visibleBounds.minX, visibleBounds.maxZ]
        )
        let bottomRight = mapViewport.screenPoint(
            for: [visibleBounds.maxX, visibleBounds.minZ]
        )
        let viewportRect = CGRect(
            x: min(topLeft.x, bottomRight.x),
            y: min(topLeft.y, bottomRight.y),
            width: abs(bottomRight.x - topLeft.x),
            height: abs(bottomRight.y - topLeft.y)
        )

        self.mapViewport = mapViewport
        self.viewportRect = viewportRect
        self.resizeHandleRect = CGRect(
            x: viewportRect.maxX - handleSize / 2,
            y: viewportRect.maxY - handleSize / 2,
            width: handleSize,
            height: handleSize
        )
        self.resizeAnchor = [visibleBounds.minX, visibleBounds.maxZ]
        self.initialHandle = [visibleBounds.maxX, visibleBounds.minZ]
    }

    func containsResizeHandle(_ point: CGPoint) -> Bool {
        resizeHandle(at: point) != nil
    }

    /// Returns the most specific handle under a minimap point. Corners win
    /// over edges so diagonal resizing remains discoverable and deterministic.
    func resizeHandle(at point: CGPoint) -> SiteViewportHandle? {
        for handle in cornerHandles {
            if handleRect(for: handle).insetBy(dx: -6, dy: -6).contains(point) {
                return handle
            }
        }

        for handle in edgeHandles {
            if handleRect(for: handle).insetBy(dx: -6, dy: -6).contains(point) {
                return handle
            }
        }

        return nil
    }

    func containsViewport(_ point: CGPoint) -> Bool {
        viewportRect.insetBy(dx: -6, dy: -6).contains(point)
    }

    func handleRect(for handle: SiteViewportHandle) -> CGRect {
        let cornerSize: CGFloat = 10
        let edgeThickness: CGFloat = 8
        let edgeLength: CGFloat = 24

        switch handle {
        case .topLeft:
            return CGRect(
                x: viewportRect.minX - cornerSize / 2,
                y: viewportRect.minY - cornerSize / 2,
                width: cornerSize,
                height: cornerSize
            )
        case .topRight:
            return CGRect(
                x: viewportRect.maxX - cornerSize / 2,
                y: viewportRect.minY - cornerSize / 2,
                width: cornerSize,
                height: cornerSize
            )
        case .bottomLeft:
            return CGRect(
                x: viewportRect.minX - cornerSize / 2,
                y: viewportRect.maxY - cornerSize / 2,
                width: cornerSize,
                height: cornerSize
            )
        case .bottomRight:
            return CGRect(
                x: viewportRect.maxX - cornerSize / 2,
                y: viewportRect.maxY - cornerSize / 2,
                width: cornerSize,
                height: cornerSize
            )
        case .left:
            return CGRect(
                x: viewportRect.minX - edgeThickness / 2,
                y: viewportRect.midY - edgeLength / 2,
                width: edgeThickness,
                height: edgeLength
            )
        case .right:
            return CGRect(
                x: viewportRect.maxX - edgeThickness / 2,
                y: viewportRect.midY - edgeLength / 2,
                width: edgeThickness,
                height: edgeLength
            )
        case .top:
            return CGRect(
                x: viewportRect.midX - edgeLength / 2,
                y: viewportRect.minY - edgeThickness / 2,
                width: edgeLength,
                height: edgeThickness
            )
        case .bottom:
            return CGRect(
                x: viewportRect.midX - edgeLength / 2,
                y: viewportRect.maxY - edgeThickness / 2,
                width: edgeLength,
                height: edgeThickness
            )
        }
    }

    private var cornerHandles: [SiteViewportHandle] {
        [.topLeft, .topRight, .bottomLeft, .bottomRight]
    }

    private var edgeHandles: [SiteViewportHandle] {
        [.left, .right, .top, .bottom]
    }
}

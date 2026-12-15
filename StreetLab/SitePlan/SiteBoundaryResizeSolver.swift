import CoreGraphics
import Foundation
import simd

enum SiteBoundaryHandle: CaseIterable, Equatable, Hashable {
    case topLeft
    case top
    case topRight
    case right
    case bottomRight
    case bottom
    case bottomLeft
    case left

    func worldPoint(in bounds: SiteBounds) -> SIMD2<Float> {
        let centerX = (bounds.minX + bounds.maxX) / 2
        let centerZ = (bounds.minZ + bounds.maxZ) / 2

        switch self {
        case .topLeft: return [bounds.minX, bounds.maxZ]
        case .top: return [centerX, bounds.maxZ]
        case .topRight: return [bounds.maxX, bounds.maxZ]
        case .right: return [bounds.maxX, centerZ]
        case .bottomRight: return [bounds.maxX, bounds.minZ]
        case .bottom: return [centerX, bounds.minZ]
        case .bottomLeft: return [bounds.minX, bounds.minZ]
        case .left: return [bounds.minX, centerZ]
        }
    }
}

struct SiteBoundaryResizeSession: Equatable {
    let initialBoundary: SiteBoundary
    let viewport: PlanViewport
    let handle: SiteBoundaryHandle
    let startWorldPoint: SIMD2<Float>
}

enum SiteBoundaryResizeSolver {
    static func resolve(
        boundary: SiteBoundary,
        handle: SiteBoundaryHandle,
        currentPoint: SIMD2<Float>,
        minimumContentSize: SIMD2<Float> = [1, 1]
    ) -> SiteBoundary {
        let initial = boundary.bounds
        let minimumWidth = max(0.001, minimumContentSize.x + boundary.margin * 2)
        let minimumDepth = max(0.001, minimumContentSize.y + boundary.margin * 2)
        var bounds = initial

        switch handle {
        case .topLeft:
            bounds.minX = min(currentPoint.x, initial.maxX - minimumWidth)
            bounds.maxZ = max(currentPoint.y, initial.minZ + minimumDepth)
        case .top:
            bounds.maxZ = max(currentPoint.y, initial.minZ + minimumDepth)
        case .topRight:
            bounds.maxX = max(currentPoint.x, initial.minX + minimumWidth)
            bounds.maxZ = max(currentPoint.y, initial.minZ + minimumDepth)
        case .right:
            bounds.maxX = max(currentPoint.x, initial.minX + minimumWidth)
        case .bottomRight:
            bounds.maxX = max(currentPoint.x, initial.minX + minimumWidth)
            bounds.minZ = min(currentPoint.y, initial.maxZ - minimumDepth)
        case .bottom:
            bounds.minZ = min(currentPoint.y, initial.maxZ - minimumDepth)
        case .bottomLeft:
            bounds.minX = min(currentPoint.x, initial.maxX - minimumWidth)
            bounds.minZ = min(currentPoint.y, initial.maxZ - minimumDepth)
        case .left:
            bounds.minX = min(currentPoint.x, initial.maxX - minimumWidth)
        }

        return SiteBoundary(
            contentBounds: SiteBounds(
                minX: bounds.minX + boundary.margin,
                maxX: bounds.maxX - boundary.margin,
                minZ: bounds.minZ + boundary.margin,
                maxZ: bounds.maxZ - boundary.margin
            ),
            margin: boundary.margin
        )
    }

    static func hitTest(
        screenPoint: CGPoint,
        boundary: SiteBoundary,
        viewport: PlanViewport,
        hitRadius: CGFloat = 16
    ) -> SiteBoundaryHandle? {
        guard !boundary.bounds.isEmpty else { return nil }
        let radiusSquared = hitRadius * hitRadius

        return SiteBoundaryHandle.allCases.first { handle in
            let handlePoint = viewport.screenPoint(
                for: handle.worldPoint(in: boundary.bounds)
            )
            let dx = screenPoint.x - handlePoint.x
            let dy = screenPoint.y - handlePoint.y
            return dx * dx + dy * dy <= radiusSquared
        }
    }
}

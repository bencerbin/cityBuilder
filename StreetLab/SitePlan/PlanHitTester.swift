import CoreGraphics
import Foundation
import simd

enum RoadEnd: Equatable {
    case negative
    case positive
}

enum SitePlanHit: Equatable {
    case object(UUID)
    case road(UUID)
    case roadStrip(UUID, StreetSectionSide, StreetSectionKind)
    case roadEnd(UUID, RoadEnd)
    case curvature(UUID)
    case roadRotation(UUID)
    case empty
    case node(UUID)
}

/// Pure hit-testing for plan-space geometry.
///
/// Objects are tested before roads because the renderer draws objects after
/// roads. Reversing each collection also makes the last drawn item win when
/// geometry overlaps.
enum PlanHitTester {
    static func hitTest(
        screenPoint: CGPoint,
        in frame: SitePlanFrame,
        selection: SiteSelection? = nil
    ) -> SitePlanHit {
        // On short segments the hit circles overlap. Prefer the closest control.
        if let id = selectedRoadID(from: selection),
           let road = frame.projection.roads.first(where: { $0.roadID == id }),
           let first = road.centerline.first, let last = road.centerline.last {
            let distance = distanceSquared(screenPoint,frame.viewport.screenPoint(for: road.curveHandle))
            if distance <= 144,
               [first,last,road.rotationHandlePoint].allSatisfy({
                   distance < distanceSquared(screenPoint,frame.viewport.screenPoint(for: $0))
               }), !frame.projection.network.visibleNodes.contains(where: {
                   distanceSquared(screenPoint,frame.viewport.screenPoint(for: $0.position)) <= distance
               }) { return .curvature(id) }
        }
        if let node = frame.projection.network.visibleNodes.min(by: {
            distanceSquared(screenPoint, frame.viewport.screenPoint(for: $0.position)) <
            distanceSquared(screenPoint, frame.viewport.screenPoint(for: $1.position))
        }), distanceSquared(screenPoint, frame.viewport.screenPoint(for: node.position)) <= 196 {
            return .node(node.id)
        }
        if let selectedRoadID = selectedRoadID(from: selection),
           !frame.projection.network.connected(selectedRoadID),
           let selectedRoad = frame.projection.roads.first(where: {
               $0.roadID == selectedRoadID
           }),
           hitRoadRotation(
               screenPoint: screenPoint,
               road: selectedRoad,
               viewport: frame.viewport
           ) {
            return .roadRotation(selectedRoad.roadID)
        }

        if let selectedRoadID = selectedRoadID(from: selection),
           !frame.projection.network.connected(selectedRoadID),
           let selectedRoad = frame.projection.roads.first(where: {
               $0.roadID == selectedRoadID
           }),
           let roadEndHit = hitRoadEnd(
               screenPoint: screenPoint,
               road: selectedRoad,
               viewport: frame.viewport
           ) {
            return roadEndHit
        }

        let worldPoint = frame.viewport.worldPoint(from: screenPoint)

        return hitTest(worldPoint: worldPoint, in: frame.projection)
    }

    static func hitTest(
        worldPoint: SIMD2<Float>,
        in projection: SitePlanProjection
    ) -> SitePlanHit {
        for object in projection.objects.reversed()
        where contains(worldPoint, in: object.footprint) {
            return .object(object.id)
        }

        for road in projection.roads.reversed() {
            for strip in road.strips.reversed()
            where contains(worldPoint, in: strip.polygon) {
                return .roadStrip(road.roadID, strip.side, strip.kind)
            }

            if contains(worldPoint, in: road.outerPolygon) {
                return .road(road.roadID)
            }
        }

        return .empty
    }

    private static func selectedRoadID(from selection: SiteSelection?) -> UUID? {
        switch selection {
        case .road(let roadID), .roadStrip(let roadID, _, _):
            return roadID
        case .object, .node, .none:
            return nil
        }
    }

    private static func hitRoadEnd(
        screenPoint: CGPoint,
        road: RoadPlanGeometry,
        viewport: PlanViewport
    ) -> SitePlanHit? {
        guard road.centerline.count >= 2 else { return nil }

        let negative = viewport.screenPoint(for: road.centerline[0])
        let positive = viewport.screenPoint(for: road.centerline[road.centerline.count - 1])
        let hitRadius: CGFloat = 14

        if distanceSquared(screenPoint, negative) <= hitRadius * hitRadius,
           distanceSquared(screenPoint, negative) <= distanceSquared(screenPoint, positive) {
            return .roadEnd(road.roadID, .negative)
        }
        if distanceSquared(screenPoint, positive) <= hitRadius * hitRadius {
            return .roadEnd(road.roadID, .positive)
        }

        return nil
    }

    private static func hitRoadRotation(
        screenPoint: CGPoint,
        road: RoadPlanGeometry,
        viewport: PlanViewport
    ) -> Bool {
        let handle = viewport.screenPoint(for: road.rotationHandlePoint)
        let hitRadius: CGFloat = 14
        return distanceSquared(screenPoint, handle) <= hitRadius * hitRadius
    }

    private static func distanceSquared(_ lhs: CGPoint, _ rhs: CGPoint) -> CGFloat {
        let dx = lhs.x - rhs.x
        let dy = lhs.y - rhs.y
        return dx * dx + dy * dy
    }

    private static func contains(
        _ point: SIMD2<Float>,
        in polygon: [SIMD2<Float>]
    ) -> Bool {
        guard polygon.count >= 3 else { return false }

        var isInside = false
        var previous = polygon[polygon.count - 1]

        for current in polygon {
            if isOnSegment(point, from: previous, to: current) {
                return true
            }

            let crossesHorizontalRay =
                (current.y > point.y) != (previous.y > point.y)

            if crossesHorizontalRay {
                let intersectionX =
                    (previous.x - current.x)
                    * (point.y - current.y)
                    / (previous.y - current.y)
                    + current.x

                if point.x < intersectionX {
                    isInside.toggle()
                }
            }

            previous = current
        }

        return isInside
    }

    private static func isOnSegment(
        _ point: SIMD2<Float>,
        from start: SIMD2<Float>,
        to end: SIMD2<Float>
    ) -> Bool {
        let segment = end - start
        let relative = point - start
        let cross = segment.x * relative.y - segment.y * relative.x
        let tolerance: Float = 0.0001
        let lengthSquared = simd_dot(segment, segment)

        if lengthSquared <= tolerance * tolerance {
            return simd_dot(relative, relative) <= tolerance * tolerance
        }

        guard abs(cross) <= tolerance else { return false }

        let dot = simd_dot(relative, segment)
        return dot >= -tolerance && dot <= lengthSquared + tolerance
    }
}

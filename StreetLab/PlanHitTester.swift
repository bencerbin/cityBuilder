import CoreGraphics
import Foundation
import simd

enum SitePlanHit: Equatable {
    case object(UUID)
    case road(UUID)
    case empty
}

/// Pure hit-testing for plan-space geometry.
///
/// Objects are tested before roads because the renderer draws objects after
/// roads. Reversing each collection also makes the last drawn item win when
/// geometry overlaps.
enum PlanHitTester {
    static func hitTest(
        screenPoint: CGPoint,
        in frame: SitePlanFrame
    ) -> SitePlanHit {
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
            if road.strips.reversed().contains(where: {
                contains(worldPoint, in: $0.polygon)
            }) {
                return .road(road.roadID)
            }

            if contains(worldPoint, in: road.outerPolygon) {
                return .road(road.roadID)
            }
        }

        return .empty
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

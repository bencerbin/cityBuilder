import CoreGraphics
import Foundation
import simd

struct RoadSnapConfiguration: Equatable {
    /// Screen-space distance required to enter a snap target.
    var enterThresholdPoints: CGFloat = 24

    /// Screen-space distance at which an existing snap is released. Keeping
    /// this larger than the enter threshold prevents pointer jitter.
    var exitThresholdPoints: CGFloat = 36
}

enum RoadSnapTarget: Equatable {
    case node(UUID)
    case roadEndpoint(UUID, RoadEnd)
    case roadCenterline(UUID)
}

struct RoadSnapCandidate: Equatable {
    let position: SIMD2<Float>
    let roadID: UUID?
    let nodeID: UUID?
    let distance: Float
    let label: String
    let target: RoadSnapTarget
}

/// Pure world-space snapping for site-plan road construction.
///
/// The solver knows about road geometry and named nodes, but not SwiftUI,
/// RealityKit, or SceneStore. This keeps future RoadNetwork integration
/// limited to supplying its nodes here.
enum RoadSnapSolver {
    static func resolve(
        pointer: SIMD2<Float>,
        roads: [RoadSegment],
        nodes: [RoadNode] = [],
        viewport: PlanViewport,
        activeCandidate: RoadSnapCandidate? = nil,
        configuration: RoadSnapConfiguration = RoadSnapConfiguration()
    ) -> RoadSnapCandidate? {
        guard pointer.x.isFinite, pointer.y.isFinite else { return nil }

        let candidates = candidates(
            near: pointer,
            roads: roads,
            nodes: nodes
        )
        let enterDistance = viewport.worldDistance(
            forScreenDistance: configuration.enterThresholdPoints
        )
        let exitDistance = viewport.worldDistance(
            forScreenDistance: configuration.exitThresholdPoints
        )

        if let activeCandidate,
           let refreshed = candidates.first(where: {
               $0.target == activeCandidate.target
           }),
           refreshed.distance <= exitDistance {
            return refreshed
        }

        return candidates
            .filter { $0.distance <= enterDistance }
            .sorted(by: isHigherPriority)
            .first
    }

    static func candidates(
        near pointer: SIMD2<Float>,
        roads: [RoadSegment],
        nodes: [RoadNode]
    ) -> [RoadSnapCandidate] {
        guard pointer.x.isFinite, pointer.y.isFinite else { return [] }

        var candidates = nodes.compactMap { node -> RoadSnapCandidate? in
            guard node.position.x.isFinite, node.position.y.isFinite else {
                return nil
            }

            return RoadSnapCandidate(
                position: node.position,
                roadID: nil,
                nodeID: node.id,
                distance: simd_distance(pointer, node.position),
                label: "Connect to \(node.name)",
                target: .node(node.id)
            )
        }

        for (index, road) in roads.enumerated() {
            let geometry = RoadPlanGeometry.make(from: road)
            guard geometry.centerline.count >= 2 else { continue }

            let negativeEnd = geometry.centerline[0]
            let positiveEnd = geometry.centerline[1]
            let roadLabel = "Road \(index + 1)"

            candidates.append(
                RoadSnapCandidate(
                    position: negativeEnd,
                    roadID: road.id,
                    nodeID: nil,
                    distance: simd_distance(pointer, negativeEnd),
                    label: "Connect to \(roadLabel)",
                    target: .roadEndpoint(road.id, .negative)
                )
            )
            candidates.append(
                RoadSnapCandidate(
                    position: positiveEnd,
                    roadID: road.id,
                    nodeID: nil,
                    distance: simd_distance(pointer, positiveEnd),
                    label: "Connect to \(roadLabel)",
                    target: .roadEndpoint(road.id, .positive)
                )
            )

            let closest = closestPoint(
                pointer,
                onSegmentFrom: negativeEnd,
                to: positiveEnd
            )
            candidates.append(
                RoadSnapCandidate(
                    position: closest,
                    roadID: road.id,
                    nodeID: nil,
                    distance: simd_distance(pointer, closest),
                    label: "Connect to \(roadLabel)",
                    target: .roadCenterline(road.id)
                )
            )
        }

        return candidates
    }

    private static func isHigherPriority(
        _ lhs: RoadSnapCandidate,
        _ rhs: RoadSnapCandidate
    ) -> Bool {
        let lhsPriority = priority(for: lhs.target)
        let rhsPriority = priority(for: rhs.target)
        if lhsPriority != rhsPriority {
            return lhsPriority < rhsPriority
        }
        return lhs.distance < rhs.distance
    }

    private static func priority(for target: RoadSnapTarget) -> Int {
        switch target {
        case .node:
            return 0
        case .roadEndpoint:
            return 1
        case .roadCenterline:
            return 2
        }
    }

    private static func closestPoint(
        _ point: SIMD2<Float>,
        onSegmentFrom start: SIMD2<Float>,
        to end: SIMD2<Float>
    ) -> SIMD2<Float> {
        let segment = end - start
        let lengthSquared = simd_dot(segment, segment)
        guard lengthSquared > 0.000001 else { return start }

        let projection = simd_dot(point - start, segment) / lengthSquared
        let t = min(max(projection, 0), 1)
        return start + segment * t
    }
}

import Foundation
import simd

struct RoadAttachment: Codable, Equatable {
    let roadID: UUID
    let nodeID: UUID
    // Zero and one are fixed endpoints. Interior nodes slide on the segment.
    var fraction: Float
    var interior: Bool { fraction > 0 && fraction < 1 }
}

struct RoadNetwork: Codable, Equatable {
    var nodes: [RoadNode] = []
    var attachments: [RoadAttachment] = []
    var nextNumber = 1

    func links(_ node: UUID) -> [RoadAttachment] {
        attachments.filter { $0.nodeID == node }
    }

    func connected(_ road: UUID) -> Bool {
        attachments.contains { $0.roadID == road }
    }

    func node(_ id: UUID) -> RoadNode? { nodes.first { $0.id == id } }
}

extension RoadSegment {
    var axis: SIMD2<Float> { [sin(rotation), cos(rotation)] }
    func point(_ fraction: Float) -> SIMD2<Float> {
        position + axis * ((fraction - 0.5) * length)
    }
    func fraction(at p: SIMD2<Float>) -> Float {
        min(1, max(0, 0.5 + simd_dot(p - position, axis) / length))
    }
}

extension SiteScene {
    func allowsNode(_ p: SIMD2<Float>) -> Bool {
        let b = boundary.bounds
        return p.x.isFinite && p.y.isFinite && (b.isEmpty ||
            (p.x >= b.minX && p.x <= b.maxX && p.y >= b.minZ && p.y <= b.maxZ))
    }

    func nodeTarget(_ p: SIMD2<Float>, radius: Float) -> SIMD2<Float>? {
        guard allowsNode(p) else { return nil }
        let nearby = roads.filter {
            $0.elevation == 0 && simd_distance($0.point($0.fraction(at: p)), p) <= radius
        }
        var crossings = [SIMD2<Float>]()
        for (i, a) in nearby.enumerated() {
            for b in nearby.dropFirst(i + 1) {
                let normal = SIMD2<Float>(-b.axis.y, b.axis.x)
                let divisor = simd_dot(a.axis, normal)
                guard abs(divisor) > 0.001 else { continue }
                let hit = a.position + a.axis * (simd_dot(b.position - a.position, normal) / divisor)
                if [a,b].allSatisfy({ simd_distance($0.point($0.fraction(at: hit)), hit) < 0.0001 }) {
                    crossings.append(hit)
                }
            }
        }
        for group in [roadNetwork.nodes.map(\.position), crossings,
                      nearby.flatMap({ [$0.point(0), $0.point(1)] }),
                      nearby.map({ $0.point($0.fraction(at: p)) })] {
            if let nearest = group.filter({ allowsNode($0) }).min(by: {
                simd_distance($0,p) < simd_distance($1,p)
            }), simd_distance(nearest,p) <= radius { return nearest }
        }
        return p
    }

    mutating func insertNode(_ p: SIMD2<Float>) -> UUID? {
        guard allowsNode(p) else { return nil }
        var net = roadNetwork
        if let existing = net.nodes.first(where: { simd_distance($0.position,p) < 0.001 }) {
            return existing.id
        }
        let node = RoadNode(position: p, drawingOrder: net.nextNumber)
        net.nextNumber += 1
        net.nodes.append(node)
        for road in roads where road.elevation == 0 {
            let f = road.fraction(at: p)
            guard simd_distance(road.point(f),p) < 0.001 else { continue }
            let fraction: Float = f * road.length < 0.001 ? 0 :
                ((1 - f) * road.length < 0.001 ? 1 : f)
            net.attachments.append(.init(roadID: road.id, nodeID: node.id, fraction: fraction))
        }
        roadNetwork = net
        return node.id
    }

    mutating func connect(_ start: UUID, _ end: UUID) -> UUID? {
        var net = roadNetwork
        guard let a = net.node(start), let b = net.node(end),
              let road = RoadConstructionSolver.makeRoad(startPoint: a.position, endPoint: b.position)
        else { return nil }
        // Reject overlapping collinear runs, including a duplicate drawn backwards.
        for other in roads where other.elevation == 0 {
            let x = road.fraction(at: other.point(0))
            let y = road.fraction(at: other.point(1))
            if abs(x-y) * road.length > 0.001 &&
                [x,y].allSatisfy({ simd_distance(road.point($0), other.point(other.fraction(at: road.point($0)))) < 0.001 }) {
                return nil
            }
        }
        for node in net.nodes {
            let f = node.id == start ? Float(0) : node.id == end ? Float(1) : road.fraction(at: node.position)
            if simd_distance(road.point(f),node.position) < 0.001 {
                net.attachments.append(.init(roadID: road.id, nodeID: node.id, fraction: f))
            }
        }
        roads.append(road)
        roadNetwork = net
        synchronizeEmbeddedStreet()
        return road.id
    }

    mutating func reposition(_ id: UUID, to target: SIMD2<Float>) -> Bool {
        var net = roadNetwork
        guard let index = net.nodes.firstIndex(where: { $0.id == id }), allowsNode(target) else { return false }
        let hosts = net.links(id).filter(\.interior)
        guard hosts.count <= 1 else { return false }
        var p = target
        if let host = hosts.first, let road = roads.first(where: { $0.id == host.roadID }),
           let i = net.attachments.firstIndex(of: host) {
            let f = road.fraction(at: p)
            guard f > 0 && f < 1 else { return false }
            net.attachments[i].fraction = f
            p = road.point(f)
        }
        guard allowsNode(p), !net.nodes.contains(where: { $0.id != id && simd_distance($0.position,p) < 0.001 }) else { return false }
        var updated = roads
        for link in net.links(id) where !link.interior {
            guard let i = roads.firstIndex(where: { $0.id == link.roadID }) else { return false }
            let r = roads[i]
            guard let changed = RoadConstructionSolver.makeRoad(id: r.id,
                startPoint: link.fraction == 0 ? p : r.point(0),
                endPoint: link.fraction == 1 ? p : r.point(1),
                elevation: r.elevation, crossSection: r.crossSection) else { return false }
            for j in net.attachments.indices where net.attachments[j].roadID == r.id && net.attachments[j].interior {
                guard let fixed = net.node(net.attachments[j].nodeID) else { return false }
                let f = changed.fraction(at: fixed.position)
                guard f > 0, f < 1, simd_distance(changed.point(f), fixed.position) < 0.001 else { return false }
                net.attachments[j].fraction = f
            }
            updated[i] = changed
        }
        net.nodes[index].position = p
        roads = updated
        roadNetwork = net
        synchronizeEmbeddedStreet()
        return true
    }
}

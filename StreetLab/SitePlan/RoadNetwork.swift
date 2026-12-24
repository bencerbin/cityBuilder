import Foundation
import simd

struct RoadEdge: Codable, Equatable {
    let roadID: UUID
    let corridorID: UUID
    var start: UUID
    var end: UUID
}

struct RoadAttachment: Equatable {
    let roadID: UUID
    let nodeID: UUID
    let atStart: Bool
}

struct RoadNetwork: Codable, Equatable {
    var nodes: [RoadNode] = []
    var edges: [RoadEdge] = []
    // Private endpoints belong to legacy or explicitly disconnected roads.
    var privateEnds: Set<UUID> = []
    var nextNumber = 1

    var visibleNodes: [RoadNode] { nodes.filter { !privateEnds.contains($0.id) } }

    func links(_ node: UUID) -> [RoadAttachment] {
        edges.compactMap { edge in
            guard edge.start == node || edge.end == node else { return nil }
            return RoadAttachment(roadID: edge.roadID, nodeID: node, atStart: edge.start == node)
        }
    }

    func connected(_ road: UUID) -> Bool {
        guard let edge = edge(road) else { return false }
        return !privateEnds.contains(edge.start) || !privateEnds.contains(edge.end)
    }

    func edge(_ id: UUID) -> RoadEdge? { edges.first { $0.roadID == id } }
    func node(_ id: UUID) -> RoadNode? { nodes.first { $0.id == id } }

    mutating func endpoint(_ p: SIMD2<Float>, visible: Bool) -> UUID {
        let node = RoadNode(name: visible ? "Node \(nextNumber)" : "", position: p)
        if visible { nextNumber += 1 } else { privateEnds.insert(node.id) }
        nodes.append(node)
        return node.id
    }

    mutating func expose(_ id: UUID) {
        guard privateEnds.remove(id) != nil,
              let i = nodes.firstIndex(where: { $0.id == id }) else { return }
        nodes[i].name = "Node \(nextNumber)"
        nextNumber += 1
    }

    mutating func addFree(_ road: RoadSegment) {
        let start = endpoint(road.point(0), visible: false)
        let end = endpoint(road.point(1), visible: false)
        edges.append(RoadEdge(roadID: road.id, corridorID: road.id, start: start, end: end))
    }

    mutating func syncFree(_ road: RoadSegment) {
        guard let edge = edge(road.id) else { addFree(road); return }
        for i in nodes.indices where privateEnds.contains(nodes[i].id) {
            if nodes[i].id == edge.start { nodes[i].position = road.point(0) }
            if nodes[i].id == edge.end { nodes[i].position = road.point(1) }
        }
    }

    mutating func removeOrphans() {
        let used = Set(edges.flatMap { [$0.start, $0.end] })
        nodes.removeAll { privateEnds.contains($0.id) && !used.contains($0.id) }
        privateEnds.formIntersection(used)
    }

    mutating func disconnect(_ id: UUID, road: UUID?) {
        guard let p = node(id)?.position else { return }
        for i in edges.indices where road == nil || edges[i].roadID == road {
            if edges[i].start == id {
                let replacement = endpoint(p, visible: false)
                edges[i].start = replacement
            }
            if edges[i].end == id {
                let replacement = endpoint(p, visible: false)
                edges[i].end = replacement
            }
        }
        if road == nil { nodes.removeAll { $0.id == id }; privateEnds.remove(id) }
    }

    // Build a complete chain before publishing any of its children.
    mutating func segment(_ source: RoadSegment, corridor: UUID, through ids: [UUID],
                          minimum: Float = RoadConstructionDefaults.minimumLength) -> [RoadSegment]? {
        var result: [RoadSegment] = []
        var chain: [RoadEdge] = []
        for (start,end) in zip(ids,ids.dropFirst()) {
            guard let a = node(start), let b = node(end),
                  var road = RoadConstructionSolver.makeRoad(
                    id: result.isEmpty ? source.id : UUID(),
                    startPoint: a.position, endPoint: b.position,
                    elevation: source.elevation, crossSection: source.crossSection,
                    minimumLength: minimum
                  ) else { return nil }
            if source.alignment != .straight {
                let lo = source.fraction(at: a.position), hi = source.fraction(at: b.position)
                guard hi > lo else { return nil }
                road.alignment = source.portion(from: lo, to: hi).alignment
                guard road.fitsAlignment else { return nil }
            }
            road.crossSection.length = road.length
            result.append(road)
            chain.append(RoadEdge(roadID: road.id, corridorID: corridor, start: start, end: end))
        }
        edges.removeAll { $0.roadID == source.id }
        edges += chain
        return result
    }
}

extension RoadSegment {
    func overlaps(_ other: RoadSegment) -> Bool {
        guard id != other.id, elevation == other.elevation else { return false }
        let x = fraction(at: other.point(0)), y = fraction(at: other.point(1))
        return abs(x-y) * length > 0.001 && [x,y].allSatisfy {
            simd_distance(point($0), other.point(other.fraction(at: point($0)))) < 0.001
        }
    }

    var axis: SIMD2<Float> { centerline.tangent(at: 0) }
    func point(_ fraction: Float) -> SIMD2<Float> {
        centerline.point(at: fraction)
    }
    func fraction(at p: SIMD2<Float>) -> Float {
        centerline.fraction(at: p)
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
            $0.supportsGroundConnections && simd_distance($0.point($0.fraction(at: p)), p) <= radius
        }
        var crossings = [SIMD2<Float>]()
        for (i, a) in nearby.enumerated() {
            for b in nearby.dropFirst(i + 1) {
                if a.alignment != .straight || b.alignment != .straight {
                    let sa = a.samples(), sb = b.samples()
                    for (u,v) in zip(sa,sa.dropFirst()) {
                        for (w,x) in zip(sb,sb.dropFirst()) {
                            let d = v.point-u.point, e = x.point-w.point
                            let n = SIMD2<Float>(-e.y,e.x)
                            let divisor = simd_dot(d,n)
                            guard abs(divisor) > 0.000001 else { continue }
                            let t = simd_dot(w.point-u.point,n)/divisor
                            guard (0...1).contains(t) else { continue }
                            var hit = u.point+d*t
                            let s = simd_dot(hit-w.point,e)/simd_length_squared(e)
                            guard (0...1).contains(s) else { continue }
                            for _ in 0..<5 {
                                let ta = a.fraction(at: hit), tb = b.fraction(at: hit)
                                let ad = a.centerline.tangent(at: ta), bn = b.centerline.normal(at: tb)
                                let den = simd_dot(ad,bn)
                                guard abs(den) > 0.001 else { break }
                                hit = a.point(ta) + ad * (simd_dot(b.point(tb)-a.point(ta),bn)/den)
                            }
                            if [a,b].allSatisfy({ simd_distance($0.centerline.closestPoint(to: hit),hit) < 0.0001 }) {
                                crossings.append(hit)
                            }
                        }
                    }
                    continue
                }
                let normal = b.centerline.normal(at: 0)
                let divisor = simd_dot(a.axis, normal)
                guard abs(divisor) > 0.001 else { continue }
                let hit = a.position + a.axis * (simd_dot(b.position - a.position, normal) / divisor)
                if [a,b].allSatisfy({ simd_distance($0.point($0.fraction(at: hit)), hit) < 0.0001 }) {
                    crossings.append(hit)
                }
            }
        }
        for group in [roadNetwork.visibleNodes.map(\.position), crossings,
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
        let existing = net.visibleNodes.first { simd_distance($0.position,p) < 0.001 }
        let id = existing?.id ?? net.endpoint(p, visible: true)
        let position = existing?.position ?? p
        var updated: [RoadSegment] = []
        for road in roads {
            let f = road.fraction(at: position)
            guard road.supportsGroundConnections, simd_distance(road.point(f),position) < 0.001,
                  let i = net.edges.firstIndex(where: { $0.roadID == road.id })
            else { updated.append(road); continue }
            let edge = net.edges[i]
            if min(f,1-f) * road.length < 0.001 {
                let old = f < 0.5 ? edge.start : edge.end
                if old != id && net.privateEnds.contains(old) {
                    if f < 0.5 { net.edges[i].start = id } else { net.edges[i].end = id }
                }
                updated.append(road)
            } else {
                guard let pieces = net.segment(road, corridor: edge.corridorID,
                    through: [edge.start,id,edge.end]) else { return nil }
                updated += pieces
            }
            if let first = net.edge(road.id) {
                net.expose(first.start)
                net.expose(first.end)
            }
            if min(f,1-f) * road.length >= 0.001 { net.expose(edge.end) }
        }
        net.removeOrphans()
        roadNetwork = net
        roads = updated
        synchronizeEmbeddedStreet()
        return id
    }

    mutating func connect(_ start: UUID, _ end: UUID) -> UUID? {
        var net = roadNetwork
        guard let a = net.node(start), let b = net.node(end),
              let road = RoadConstructionSolver.makeRoad(startPoint: a.position, endPoint: b.position),
              !roads.contains(where: { road.overlaps($0) }) else { return nil }
        let middle = net.visibleNodes.compactMap { node -> (Float,UUID)? in
            let f = road.fraction(at: node.position)
            guard node.id != start, node.id != end, f > 0, f < 1,
                  simd_distance(road.point(f),node.position) < 0.001 else { return nil }
            return (f,node.id)
        }.sorted { $0.0 < $1.0 }
        guard let chain = net.segment(road, corridor: road.id,
            through: [start] + middle.map(\.1) + [end]) else { return nil }
        roads += chain
        roadNetwork = net
        synchronizeEmbeddedStreet()
        return road.id
    }

    mutating func reposition(_ id: UUID, to target: SIMD2<Float>) -> Bool {
        var net = roadNetwork
        guard let index = net.nodes.firstIndex(where: { $0.id == id }), allowsNode(target),
              !net.visibleNodes.contains(where: { $0.id != id && simd_distance($0.position,target) < 0.001 })
        else { return false }
        net.nodes[index].position = target
        var updated = roads
        var changed: [Int] = []
        for link in net.links(id) {
            guard let edge = net.edge(link.roadID),
                  let i = roads.firstIndex(where: { $0.id == link.roadID }),
                  let a = net.node(edge.start), let b = net.node(edge.end),
                  var road = RoadConstructionSolver.makeRoad(id: edge.roadID,
                    startPoint: a.position, endPoint: b.position,
                    elevation: roads[i].elevation, crossSection: roads[i].crossSection)
            else { return false }
            road.crossSection.length = road.length
            road.alignment = roads[i].alignment
            guard road.fitsAlignment else { return false }
            updated[i] = road
            changed.append(i)
        }
        for i in changed where updated.contains(where: { updated[i].overlaps($0) }) { return false }
        roads = updated
        roadNetwork = net
        synchronizeEmbeddedStreet()
        return true
    }
}

enum RoadNetworkIssue: Equatable {
    case duplicateRoad(UUID), duplicateNode(UUID), duplicateEdge(UUID)
    case missingRoad(UUID), missingEdge(UUID), missingNode(UUID)
    case invalidRoad(UUID), invalidNode(UUID), invalidPrivateEnd(UUID)
    case endpointMismatch(UUID), selfLoop(UUID), invalidNumbering
}

/// Validate a complete document before publishing it. Standalone visible nodes
/// are intentional. Corridor IDs survive deletion of the original segment.
enum RoadNetworkValidator {
    static func validate(_ site: SiteScene) -> [RoadNetworkIssue] {
        let network = site.roadNetwork
        var issues = [RoadNetworkIssue]()
        var roads = [UUID:RoadSegment]()
        var nodes = [UUID:SIMD2<Float>]()
        var degree = [UUID:Int]()
        var edges = Set<UUID>()
        if network.nextNumber < 1 || network.nextNumber > Int.max - network.nodes.count - 2 {
            issues.append(.invalidNumbering)
        }
        for road in site.roads {
            if roads.updateValue(road,forKey: road.id) != nil { issues.append(.duplicateRoad(road.id)) }
            let layout = road.crossSection
            let widths = layout.negativeX.segmentsFromCenter + layout.positiveX.segmentsFromCenter
            if !road.elevation.isFinite || !road.fitsAlignment || !layout.totalWidth.isFinite ||
                !widths.allSatisfy({ $0.1.isFinite && $0.1 >= 0 }) {
                issues.append(.invalidRoad(road.id))
            }
        }
        for node in network.nodes {
            if nodes.updateValue(node.position,forKey: node.id) != nil { issues.append(.duplicateNode(node.id)) }
            if !node.position.x.isFinite || !node.position.y.isFinite { issues.append(.invalidNode(node.id)) }
        }
        for edge in network.edges {
            if !edges.insert(edge.roadID).inserted { issues.append(.duplicateEdge(edge.roadID)) }
            if edge.start == edge.end { issues.append(.selfLoop(edge.roadID)) }
            guard let road = roads[edge.roadID] else { issues.append(.missingRoad(edge.roadID)); continue }
            for (id,point) in [(edge.start,road.centerline.start),(edge.end,road.centerline.end)] {
                degree[id,default: 0] += 1
                guard let position = nodes[id] else { issues.append(.missingNode(id)); continue }
                if !(simd_distance(position,point) < 0.001) { issues.append(.endpointMismatch(edge.roadID)) }
            }
        }
        for road in site.roads where !edges.contains(road.id) { issues.append(.missingEdge(road.id)) }
        for id in network.privateEnds where degree[id] != 1 || nodes[id] == nil {
            issues.append(.invalidPrivateEnd(id))
        }
        return issues
    }
}

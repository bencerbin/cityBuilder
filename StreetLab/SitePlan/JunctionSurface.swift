import Foundation
import simd

/// Both renderers consume the same kept intervals and upward-facing triangles.
struct JunctionSurface: Equatable {
    struct Face: Equatable {
        let node: UUID
        let sidewalk: Bool
        let points: [SIMD2<Float>]
    }
    struct Arm {
        let road: RoadSegment
        let link: RoadAttachment
        let sign: Float
        var d: SIMD2<Float> { road.centerline.tangent(at: link.atStart ? 0 : 1) * sign }
        var n: SIMD2<Float> { [-d.y,d.x] }
        var left: StreetSideLayout { sign > 0 ? road.crossSection.negativeX : road.crossSection.positiveX }
        var right: StreetSideLayout { sign > 0 ? road.crossSection.positiveX : road.crossSection.negativeX }
        var station: Float { link.atStart ? 0 : road.centerline.length }
        var angle: Float { atan2(d.y,d.x) }
    }
    var faces = [Face]()
    var pieces = [RoadSegment]()
    var types = [UUID:String]()
    var unsupported = Set<UUID>()

    typealias Point = SIMD2<Float>
    struct Curb: Equatable {
        let a: Point
        let b: Point
    }
    var curbs = [Curb]()
    private struct Patch {
        let node: UUID
        let walk: Bool
        let polygon: [Point]
    }

    init(_ site: SiteScene) {
        var cuts = [UUID:[ClosedRange<Float>]]()
        var patches = [Patch]()
        for node in site.roadNetwork.visibleNodes {
            let arms = site.roadNetwork.links(node.id).compactMap { link -> Arm? in
                guard let road = site.roads.first(where: { $0.id == link.roadID }) else { return nil }
                return Arm(road: road, link: link, sign: link.atStart ? 1 : -1)
            }.sorted { $0.angle < $1.angle }
            let straight = arms.count == 2 && simd_dot(arms[0].d,arms[1].d) < -0.99999
            let names = ["Standalone","Terminal",straight ? "Continuation" : "Bend","Three-way","Four-way"]
            types[node.id] = arms.count < names.count ? names[arms.count] : "Complex"
            if arms.count < 2 || straight { continue }
            guard arms.count <= 4, arms.allSatisfy({ $0.road.supportsGroundConnections }) else {
                unsupported.insert(node.id)
                continue
            }
            let origin = node.position
            func add(_ points: [Point], walk: Bool = false) {
                let polygon = Self.clean(points)
                guard polygon.count >= 3 else { return }
                patches.append(Patch(node: node.id, walk: walk, polygon: polygon))
            }
            var reach = arms.map { min($0.road.centerline.length, max($0.left.totalWidth, $0.right.totalWidth)) }
            for i in arms.indices {
                let j = (i+1) % arms.count
                let a = arms[i], b = arms[j]
                let sine = simd_dot(a.n,b.d), cosine = simd_dot(a.d,b.d)
                let l = a.left.totalWidth, r = b.right.totalWidth
                if sine > 0 {
                    // Project both outer corners onto each finite arm. Nearly parallel
                    // approaches may share their entire length.
                    let da = sine < 0.00001 && cosine > 0 ? a.road.centerline.length : (r + cosine*l)/sine
                    let db = sine < 0.00001 && cosine > 0 ? b.road.centerline.length : (l + cosine*r)/sine
                    reach[i] = min(a.road.centerline.length, max(reach[i], da))
                    reach[j] = min(b.road.centerline.length, max(reach[j], db))
                } else if sine < -0.00001 {
                    // Bridge the outside of a bend with a bevel.
                    let join = node.continuousSidewalks && min(a.left.sidewalkWidth,b.right.sidewalkWidth) > 0
                    let p = origin + a.n * (join ? l - a.left.sidewalkWidth : l)
                    let q = origin - b.n * (join ? r - b.right.sidewalkWidth : r)
                    add([origin,p,q])
                    if join { add([p,origin + a.n*l,origin - b.n*r,q], walk: true) }
                }
            }
            for (i,arm) in arms.enumerated() {
                let end = arm.station + arm.sign * reach[i]
                cuts[arm.road.id,default: []].append(min(end,arm.station)...max(end,arm.station))
                let line = arm.road.centerline
                let lo = line.parameter(atDistance: min(arm.station,end))
                let hi = line.parameter(atDistance: max(arm.station,end))
                let samples = arm.road.samples(from: lo, to: hi)
                let offset = arm.d * reach[i]
                func strip(_ low: Float, _ high: Float, walk: Bool = false) {
                    guard high > low else { return }
                    if arm.road.alignment != .straight {
                        let x = -arm.sign * low, y = -arm.sign * high
                        for (a,b) in zip(samples,samples.dropFirst()) {
                            add([a.offset(x),b.offset(x),b.offset(y),a.offset(y)], walk: walk)
                        }
                        return
                    }
                    let p = origin + arm.n * low, q = origin + arm.n * high
                    add([p,p+offset,q+offset,q], walk: walk)
                }
                let l = arm.left.totalWidth, r = arm.right.totalWidth
                let innerL = l - (node.continuousSidewalks ? arm.left.sidewalkWidth : 0)
                let innerR = r - (node.continuousSidewalks ? arm.right.sidewalkWidth : 0)
                strip(-innerR,innerL)
                strip(innerL,l,walk: true)
                strip(-r,-innerR,walk: true)
            }
        }
        // Give pavement priority. Adjacent junctions can consume the same short
        // segment, so subtract already covered areas before triangulating.
        // Only junctions sharing a consumed segment may merge.
        var groups = Dictionary(uniqueKeysWithValues: site.roadNetwork.visibleNodes.map { ($0.id,$0.id) })
        for edge in site.roadNetwork.edges {
            guard let ranges = cuts[edge.roadID], ranges.count == 2,
                  ranges[0].overlaps(ranges[1]),
                  let first = groups[edge.start], let second = groups[edge.end], first != second else { continue }
            for (id,group) in groups where group == second { groups[id] = first }
        }
        let grouped = Dictionary(grouping: patches, by: { groups[$0.node] })
        for node in site.roadNetwork.visibleNodes where groups[node.id] == node.id {
            if let group = grouped[node.id] { triangulate(group) }
        }
        for road in site.roads {
            guard let ranges = cuts[road.id] else { pieces.append(road); continue }
            var start: Float = 0
            func appendPiece(to end: Float) {
                guard end-start > 0.0001 else { return }
                if road.alignment != .straight {
                    let line = road.centerline
                    pieces.append(road.portion(from: line.parameter(atDistance: start),
                                               to: line.parameter(atDistance: end)))
                    return
                }
                var piece = road
                piece.position = road.point((start+end)/(2*road.centerline.length))
                piece.length = end-start
                pieces.append(piece)
            }
            for cut in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                appendPiece(to: cut.lowerBound)
                start = max(start,cut.upperBound)
            }
            appendPiece(to: road.centerline.length)
        }
    }

    private mutating func triangulate(_ patches: [Patch]) {
        let pavement = patches.filter { !$0.walk }
        var covered = [[Point]]()
        for patch in pavement + patches.filter({ $0.walk }) {
            var fragments = [patch.polygon]
            for mask in covered {
                fragments = fragments.flatMap { Self.subtract($0, mask) }
                if fragments.isEmpty { break }
            }
            covered.append(patch.polygon)
            for poly in fragments {
                for i in 1..<(poly.count-1) {
                    let tri = [poly[0],poly[i],poly[i+1]]
                    if Self.cross(tri[1]-tri[0],tri[2]-tri[0]) > 0.000001 {
                        faces.append(Face(node: patch.node, sidewalk: patch.walk, points: tri))
                    }
                }
                if patch.walk {
                    for i in poly.indices {
                        let a = poly[i], b = poly[(i+1)%poly.count]
                        let length = simd_distance(a,b)
                        guard length > 0.0001 else { continue }
                        let d = (b-a)/length
                        var intervals = [ClosedRange<Float>]()
                        for road in pavement {
                            for k in road.polygon.indices {
                                let p = road.polygon[k], q = road.polygon[(k+1)%road.polygon.count]
                                guard abs(Self.cross(d,p-a)) < 0.0001, abs(Self.cross(d,q-a)) < 0.0001 else { continue }
                                let low = max(0,simd_dot(q-a,d)), high = min(length,simd_dot(p-a,d))
                                if high > low { intervals.append(low...high) }
                            }
                        }
                        var until: Float = 0
                        for range in intervals.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                            let start = max(until,range.lowerBound)
                            if range.upperBound > start + 0.0001 {
                                curbs.append(Curb(a: a+d*start,b: a+d*range.upperBound))
                                until = range.upperBound
                            }
                        }
                    }
                }
            }
        }
    }

    private static func cross(_ a: Point, _ b: Point) -> Float { a.x*b.y - a.y*b.x }

    private static func clean(_ points: [Point]) -> [Point] {
        guard points.count >= 3 else { return [] }
        var area: Float = 0
        for i in 1..<(points.count-1) {
            area += cross(points[i]-points[0],points[i+1]-points[0])
        }
        guard abs(area) > 0.000001 else { return [] }
        return area > 0 ? points : Array(points.reversed())
    }

    // Split a convex polygon along each mask edge. Only the inside portion
    // needs to be tested against the remaining edges.
    private static func subtract(_ polygon: [Point], _ mask: [Point]) -> [[Point]] {
        var inside = polygon
        var result = [[Point]]()
        for i in mask.indices {
            let p = mask[i], edge = mask[(i+1)%mask.count]-p
            let length = simd_length(edge)
            if length < 0.00001 { continue }
            let d = edge/length
            let distances = inside.map { point -> Float in
                let v = cross(d,point-p)
                return abs(v) < 0.00001 ? 0 : v
            }
            if !distances.contains(where: { $0 > 0 }) { return [polygon] }
            if !distances.contains(where: { $0 < 0 }) { continue }
            var kept = [Point](), outside = [Point]()
            for k in inside.indices {
                let j = (k+1)%inside.count
                let u = distances[k], v = distances[j]
                if u >= 0 { kept.append(inside[k]) }
                if u <= 0 { outside.append(inside[k]) }
                if u*v < 0 {
                    let hit = inside[k] + (inside[j]-inside[k]) * (u/(u-v))
                    kept.append(hit)
                    outside.append(hit)
                }
            }
            let piece = clean(outside)
            if !piece.isEmpty { result.append(piece) }
            inside = kept
        }
        return result
    }
}

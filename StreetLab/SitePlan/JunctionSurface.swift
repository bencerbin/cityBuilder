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
        var d: SIMD2<Float> { road.axis * sign }
        var n: SIMD2<Float> { [-d.y,d.x] }
        var left: StreetSideLayout { sign > 0 ? road.crossSection.negativeX : road.crossSection.positiveX }
        var right: StreetSideLayout { sign > 0 ? road.crossSection.positiveX : road.crossSection.negativeX }
        var station: Float { link.fraction * road.length }
        var angle: Float { atan2(d.y,d.x) }
    }
    var faces = [Face]()
    var pieces = [RoadSegment]()
    var types = [UUID:String]()
    var unsupported = Set<UUID>()

    init(_ site: SiteScene) {
        var cuts = [UUID:[ClosedRange<Float>]]()
        for node in site.roadNetwork.nodes {
            let links = site.roadNetwork.links(node.id)
            var arms = [Arm]()
            for link in links {
                guard let road = site.roads.first(where: { $0.id == link.roadID }) else { continue }
                if link.fraction > 0 { arms.append(Arm(road: road, link: link, sign: -1)) }
                if link.fraction < 1 { arms.append(Arm(road: road, link: link, sign: 1)) }
            }
            arms.sort { $0.angle < $1.angle }
            let straight = arms.count == 2 && simd_dot(arms[0].d,arms[1].d) < -0.99999
            let names = ["Standalone","Terminal",straight ? "Continuation" : "Bend","Three-way","Four-way"]
            types[node.id] = arms.count < names.count ? names[arms.count] : "Complex"
            if arms.count < 2 || straight { continue }
            guard arms.count <= 4 else { unsupported.insert(node.id); continue }

            // Offset adjacent outer edges and solve for their common corner.
            var reach = Array(repeating: Float(0), count: arms.count)
            var valid = true
            for i in arms.indices {
                let j = (i+1) % arms.count
                let a = arms[i], b = arms[j]
                let sine = simd_dot(a.n,b.d)
                let cosine = simd_dot(a.d,b.d)
                if cosine > 0.94 { valid = false; break }
                if sine > 0.001 {
                    reach[i] = max(reach[i], (b.right.totalWidth + cosine*a.left.totalWidth)/sine)
                    reach[j] = max(reach[j], (a.left.totalWidth + cosine*b.right.totalWidth)/sine)
                }
            }
            var pending = cuts
            for i in arms.indices {
                let arm = arms[i]
                let end = arm.station + reach[i]*arm.sign
                let interval = min(arm.station,end)...max(arm.station,end)
                let otherStations = site.roadNetwork.attachments.filter {
                    $0.roadID == arm.road.id && $0.nodeID != node.id
                }
                if end < 0 || end > arm.road.length ||
                    otherStations.contains(where: { interval.contains($0.fraction * arm.road.length) }) ||
                    (cuts[arm.road.id] ?? []).contains(where: { $0.overlaps(interval) }) {
                    valid = false
                }
                pending[arm.road.id,default: []].append(interval)
            }
            guard valid else { unsupported.insert(node.id); continue }
            cuts = pending
            let origin = node.position
            func triangle(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, walk: Bool = false) {
                let u = b-a, v = c-a
                let area = u.x*v.y-u.y*v.x
                guard abs(area) > 0.00001 else { return }
                faces.append(Face(node: node.id, sidewalk: walk, points: area > 0 ? [a,b,c] : [a,c,b]))
            }
            for i in arms.indices {
                let j = (i+1) % arms.count
                let a = arms[i], b = arms[j]
                let m = origin + a.d * reach[i], next = origin + b.d * reach[j]
                let left = m + a.n * a.left.totalWidth
                let right = next - b.n * b.right.totalWidth
                let inner = left - a.n * a.left.sidewalkWidth
                let other = right + b.n * b.right.sidewalkWidth
                let walk = node.continuousSidewalks && a.left.sidewalkWidth > 0 && b.right.sidewalkWidth > 0
                let p = walk ? inner : left, q = walk ? other : right
                triangle(origin,m,p)
                triangle(origin,q,next)
                triangle(origin,p,q)
                if walk {
                    triangle(inner,left,right,walk: true)
                    triangle(inner,right,other,walk: true)
                }
            }
        }
        for road in site.roads {
            guard let ranges = cuts[road.id] else { pieces.append(road); continue }
            var start: Float = 0
            func appendPiece(to end: Float) {
                guard end-start > 0.0001 else { return }
                var piece = road
                piece.position = road.point((start+end)/(2*road.length))
                piece.length = end-start
                pieces.append(piece)
            }
            for cut in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
                appendPiece(to: cut.lowerBound)
                start = max(start,cut.upperBound)
            }
            appendPiece(to: road.length)
        }
    }
}

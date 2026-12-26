import Foundation
import simd

enum TerrainBrush: String, CaseIterable {
    case raise = "Raise", lower = "Lower", smooth = "Smooth", flatten = "Flatten"
}

/// A stroke previews a swept disc. Each sample uses its strongest influence
/// against the original grid, independent of event frequency or stationary taps.
struct TerrainStroke {
    let siteID: UUID
    let boundary: SiteBoundary
    let original: TerrainHeightfield?
    let field: TerrainHeightfield
    let tool: TerrainBrush
    let radius: Float
    let strength: Float
    let target: Float
    private(set) var heights: [Float]
    private(set) var point: SIMD2<Float>

    init?(site: SiteScene, start: SIMD2<Float>, tool: TerrainBrush, radius: Float, strength: Float) {
        let b = site.boundary.bounds
        guard !b.isEmpty, b.width.isFinite, b.depth.isFinite,
              radius.isFinite, radius > 0, strength > 0, strength <= 1 else { return nil }
        siteID = site.id
        boundary = site.boundary
        original = site.terrain.heightfield
        if let original {
            field = original
        } else {
            // Bound the cost of a new editable grid on large sites.
            let spacing = max(1, max(b.width,b.depth)/512)
            let w = max(2,Int(ceil(b.width/spacing))+1)
            let h = max(2,Int(ceil(b.depth/spacing))+1)
            guard let grid = try? TerrainHeightfield(origin: [b.minX,b.minZ], spacing: spacing,
                columns: w, rows: h, heights: Array(repeating: 0,count: w*h)) else { return nil }
            field = grid
        }
        self.tool = tool
        self.radius = max(radius,field.frame.spacing)
        self.strength = strength
        heights = field.heights
        point = start
        target = TerrainSampler(terrain: site.terrain).height(at: start)
        guard contains(start) else { return nil }
        move(to: start)
    }

    func contains(_ p: SIMD2<Float>) -> Bool {
        let b = boundary.bounds
        return p.x >= max(b.minX,field.frame.origin.x) && p.y >= max(b.minZ,field.frame.origin.y)
            && p.x <= min(b.maxX,field.maximum.x) && p.y <= min(b.maxZ,field.maximum.y)
    }

    mutating func move(to next: SIMD2<Float>) {
        guard contains(next) else { return }
        let a = field.frame.fractionalIndex(at: point)
        let b = field.frame.fractionalIndex(at: next)
        let r = radius/field.frame.spacing
        let lo = simd_max(.zero,simd_min(a,b)-r)
        let hi = simd_min(SIMD2<Float>(Float(field.columns-1),Float(field.rows-1)),simd_max(a,b)+r)
        let d = b-a
        let lengthSquared = simd_length_squared(d)
        for z in Int(lo.y)...Int(hi.y) {
            for x in Int(lo.x)...Int(hi.x) {
                let offset = SIMD2<Float>(Float(x),Float(z))-a
                let t = lengthSquared > 0 ? min(1,max(0,simd_dot(offset,d)/lengthSquared)) : 0
                let u = 1-simd_length(offset-d*t)/r
                guard u > 0 else { continue }
                let weight = Double(strength*u*u*(3-2*u))
                let i = z*field.columns+x
                let old = Double(field.heights[i])
                let goal: Double
                switch tool {
                case .raise: goal = old+1
                case .lower: goal = old-1
                case .flatten: goal = Double(target)
                case .smooth:
                    var sum = 0.0, count = 0.0
                    for row in max(0,z-1)...min(field.rows-1,z+1) {
                        for col in max(0,x-1)...min(field.columns-1,x+1) {
                            sum += Double(field.heights[row*field.columns+col])
                            count += 1
                        }
                    }
                    goal = sum/count
                }
                let value = Float(old+(goal-old)*weight)
                if abs(Double(value)-old) > abs(Double(heights[i])-old) { heights[i] = value }
            }
        }
        point = next
    }

    func result() -> TerrainHeightfield? {
        guard heights != field.heights else { return nil }
        return try? TerrainHeightfield(origin: field.frame.origin,spacing: field.frame.spacing,
            columns: field.columns,rows: field.rows,heights: heights)
    }
}

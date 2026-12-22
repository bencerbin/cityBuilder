import Foundation
import simd

enum RoadAlignment: Codable, Equatable {
    case straight
    /// Control in chord units, measured forward from start and left of the chord.
    case quadratic(localControl: SIMD2<Float>)

    var reversed: Self {
        switch self {
        case .straight: return .straight
        case .quadratic(let c): return .quadratic(localControl: [1-c.x,-c.y])
        }
    }
}

/// Immutable X/Z geometry. RoadSegment.length remains the endpoint chord.
struct RoadCenterline {
    typealias Point = SIMD2<Float>
    private typealias Vector = SIMD2<Double>
    private let midpoint: Point
    private let direction: Point
    let chordLength: Float
    let alignment: RoadAlignment

    private init(midpoint: Point, direction: Point, chordLength: Float, alignment: RoadAlignment) {
        self.midpoint = midpoint
        self.direction = direction
        self.chordLength = chordLength
        self.alignment = alignment
    }

    init(_ road: RoadSegment) {
        midpoint = road.position
        direction = [sin(road.rotation), cos(road.rotation)]
        chordLength = max(0, road.length)
        alignment = road.alignment
    }

    private var left: Point { [-direction.y,direction.x] }
    var start: Point { midpoint - direction * (0.5 * chordLength) }
    var end: Point { midpoint + direction * (0.5 * chordLength) }
    var control: Point? {
        guard case .quadratic(let c) = alignment else { return nil }
        return start + (direction*c.x + left*c.y)*chordLength
    }

    private func unit(_ t: Float) -> Float { min(1,max(0,t)) }

    func point(at t: Float) -> Point {
        let t = unit(t)
        let base = midpoint + direction * ((t - 0.5) * chordLength)
        guard t > 0, t < 1, case .quadratic(let c) = alignment else { return base }
        let offset = direction * (c.x - 0.5) + left * c.y
        return base + offset * (2*t*(1-t)*chordLength)
    }

    func tangent(at t: Float) -> Point {
        guard case .quadratic(let c) = alignment else { return direction }
        let t = unit(t)
        let v = c * (1-t) + (Point(1,0)-c) * t
        let speed = simd_length(v)
        guard speed > 0 else { return direction }
        return (direction*v.x + left*v.y)/speed
    }

    func normal(at t: Float) -> Point {
        let d = tangent(at: t)
        return [-d.y,d.x]
    }

    var length: Float { distance(at: 1) }

    func distance(at t: Float) -> Float {
        let t = unit(t)
        guard case .quadratic(let c) = alignment else { return chordLength*t }
        return Float(Self.arc(Vector(c),Double(t)) * Double(chordLength))
    }

    // Integrate |2(c + t*d)| by resolving c parallel and perpendicular to d.
    private static func arc(_ c: Vector, _ t: Double) -> Double {
        let d = Vector(1,0) - 2*c
        let m = simd_length(d)
        if m < 1e-7 { return 2*t*simd_length(c + d*(t/2)) }
        let x = simd_dot(c,d)/m
        let h = abs(c.y)/m
        func primitive(_ u: Double) -> Double {
            if h == 0 { return u*abs(u) }
            return u*hypot(u,h) + h*h*asinh(u/h)
        }
        return (primitive(x+m*t)-primitive(x))/m
    }

    func parameter(atDistance distance: Float) -> Float {
        guard chordLength > 0, distance > 0 else { return 0 }
        guard case .quadratic(let c) = alignment else { return unit(distance/chordLength) }
        if distance >= length { return 1 }
        let target = Double(distance)/Double(chordLength)
        var low = 0.0, high = 1.0
        for _ in 0..<28 {
            let mid = (low+high)/2
            if Self.arc(Vector(c),mid) < target { low = mid } else { high = mid }
        }
        return Float((low+high)/2)
    }

    func point(atDistance distance: Float) -> Point {
        point(at: parameter(atDistance: distance))
    }

    /// Returns the Bézier parameter, which need not be the fraction of arc length.
    func fraction(at p: Point) -> Float {
        guard chordLength > 0 else { return 0 }
        guard case .quadratic(let control) = alignment else {
            return unit(0.5 + simd_dot(p - midpoint, direction) / chordLength)
        }
        let delta = (p-midpoint)/chordLength
        let q = Vector(Double(simd_dot(delta,direction))+0.5,Double(simd_dot(delta,left)))
        let b = 2*Vector(control), a = Vector(1,0)-b
        // Stationary points of squared distance form a cubic. Split at its
        // extrema so bisection finds every candidate, even on deep bends.
        let k3 = 2*simd_dot(a,a), k2 = 3*simd_dot(a,b)
        let k1 = simd_dot(b,b)-2*simd_dot(a,q), k0 = -simd_dot(b,q)
        func slope(_ t: Double) -> Double { ((k3*t+k2)*t+k1)*t+k0 }
        var bounds = [0.0,1.0]
        let disc = k2*k2-3*k3*k1
        if k3 > 0 && disc >= 0 {
            for root in [(-k2-sqrt(disc))/(3*k3),(-k2+sqrt(disc))/(3*k3)] where root > 0 && root < 1 {
                bounds.append(root)
            }
            bounds.sort()
        }
        var candidates = bounds
        for (l,r) in zip(bounds,bounds.dropFirst()) where slope(l)*slope(r) < 0 {
            var lo = l, hi = r
            for _ in 0..<32 {
                let mid = (lo+hi)/2
                if slope(lo)*slope(mid) <= 0 { hi = mid } else { lo = mid }
            }
            candidates.append((lo+hi)/2)
        }
        func error(_ t: Double) -> Double { simd_length_squared((a*t+b)*t-q) }
        return Float(candidates.min { error($0) < error($1) } ?? 0)
    }

    func closestPoint(to p: Point) -> Point { point(at: fraction(at: p)) }

    /// de Casteljau subdivision. Re-express each control in its own chord frame.
    func split(at t: Float) -> (left: RoadCenterline, right: RoadCenterline)? {
        guard t > 0, t < 1, chordLength > 0 else { return nil }
        let joint = point(at: t)
        func child(_ a: Point, _ b: Point, _ handle: Point?) -> RoadCenterline? {
            let chord = b-a, size = simd_length(chord)
            guard size > 0, size.isFinite else { return nil }
            var shape = RoadAlignment.straight
            if let handle {
                let d = chord/size, v = (handle-a)/size
                shape = .quadratic(localControl: [simd_dot(v,d),simd_dot(v,[-d.y,d.x])])
            }
            return RoadCenterline(midpoint: (a+b)/2, direction: chord/size, chordLength: size, alignment: shape)
        }
        guard let l = child(start,joint,control.map { start+($0-start)*t }),
              let r = child(joint,end,control.map { $0+(end-$0)*t }) else { return nil }
        return (l,r)
    }

    /// The inside offset must stay below the minimum radius of curvature.
    func supportsOffsets(leftWidth: Float, rightWidth: Float) -> Bool {
        guard chordLength.isFinite, chordLength > 0, midpoint.x.isFinite, midpoint.y.isFinite,
              direction.x.isFinite, direction.y.isFinite, leftWidth.isFinite, rightWidth.isFinite,
              min(leftWidth,rightWidth) >= 0 else { return false }
        guard case .quadratic(let control) = alignment else { return true }
        guard control.x.isFinite, control.y.isFinite, length.isFinite else { return false }
        let c = Vector(control), d = Vector(1,0)-2*c
        let dd = simd_length_squared(d)
        let t = dd == 0 ? 0 : min(1,max(0,-simd_dot(c,d)/dd))
        let speed = simd_length(c+d*t)
        guard speed > 1e-8 else { return false }
        let inside = c.y > 0 ? rightWidth : leftWidth
        return Double(inside)*abs(c.y) < 2*Double(chordLength)*speed*speed*speed
    }
}

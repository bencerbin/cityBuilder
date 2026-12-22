import Foundation
import simd

typealias RoadStripKind = StreetSectionKind
typealias RoadStripSide = StreetSectionSide

struct RoadStrip: Equatable {
    let kind: RoadStripKind
    let side: RoadStripSide
    let width: Float
    let polygon: [SIMD2<Float>]
}

struct RoadPlanGeometry: Equatable {
    let roadID: UUID
    let strips: [RoadStrip]
    let centerline: [SIMD2<Float>]
    let curveHandle: SIMD2<Float>
    let outerPolygon: [SIMD2<Float>]

    var totalStripWidth: Float {
        strips.reduce(0) { $0 + $1.width }
    }

    /// A small plan-space handle placed just beyond the positive road end.
    /// Keeping it outside the road separates rotation from length resizing.
    var rotationHandlePoint: SIMD2<Float> {
        guard centerline.count >= 2 else {
            return centerline.first ?? .zero
        }

        let direction = centerline[centerline.count - 1] - centerline[centerline.count - 2]
        let length = simd_length(direction)
        guard length > 0.0001 else {
            return centerline[centerline.count - 1]
        }

        let normalizedDirection = direction / length
        let perpendicular = SIMD2<Float>(
            -normalizedDirection.y,
            normalizedDirection.x
        )

        return centerline[centerline.count - 1]
            + normalizedDirection * 3
            + perpendicular * 3
    }

    /// Builds the top-down geometry for a positioned road.
    ///
    /// RoadSegment uses local X for the cross-section and local Z for the
    /// length. A positive rotation follows the same convention as the
    /// RealityKit street builder: local +Z points toward world +X.
    static func make(from road: RoadSegment) -> RoadPlanGeometry {
        let segments = road.crossSection.segments
        if road.alignment != .straight {
            let samples = road.samples()
            func band(_ low: Float, _ high: Float) -> [SIMD2<Float>] {
                samples.map { $0.offset(low) } + samples.reversed().map { $0.offset(high) }
            }
            let strips = segments.map {
                RoadStrip(kind: $0.kind, side: $0.side, width: $0.width, polygon: band($0.minX,$0.maxX))
            }
            return RoadPlanGeometry(roadID: road.id, strips: strips, centerline: samples.map(\.point),
                curveHandle: road.centerline.point(at: 0.5), outerPolygon: band(-road.crossSection.negativeX.totalWidth,road.crossSection.positiveX.totalWidth))
        }
        let halfLength = max(0, road.length) / 2

        let strips = segments.map { segment in
            let localCorners: [SIMD2<Float>] = [
                [segment.minX, -halfLength],
                [segment.maxX, -halfLength],
                [segment.maxX, halfLength],
                [segment.minX, halfLength]
            ]

            return RoadStrip(
                kind: segment.kind,
                side: segment.side,
                width: segment.width,
                polygon: localCorners.map {
                    transform($0, position: road.position, rotation: road.rotation)
                }
            )
        }

        let outerPolygon = rectangle(
            minX: -road.crossSection.negativeX.totalWidth,
            maxX: road.crossSection.positiveX.totalWidth,
            length: max(0, road.length),
            position: road.position,
            rotation: road.rotation
        )

        let line = road.centerline
        let centerline = [line.start, line.end]

        return RoadPlanGeometry(
            roadID: road.id,
            strips: strips,
            centerline: centerline,
            curveHandle: road.position, outerPolygon: outerPolygon
        )
    }

    private static func rectangle(
        minX: Float,
        maxX: Float,
        length: Float,
        position: SIMD2<Float>,
        rotation: Float
    ) -> [SIMD2<Float>] {
        let halfLength = length / 2
        return [
            transform([minX, -halfLength], position: position, rotation: rotation),
            transform([maxX, -halfLength], position: position, rotation: rotation),
            transform([maxX, halfLength], position: position, rotation: rotation),
            transform([minX, halfLength], position: position, rotation: rotation)
        ]
    }

    private static func transform(
        _ localPoint: SIMD2<Float>,
        position: SIMD2<Float>,
        rotation: Float
    ) -> SIMD2<Float> {
        let cosine = cos(rotation)
        let sine = sin(rotation)

        return position + SIMD2<Float>(
            cosine * localPoint.x + sine * localPoint.y,
            -sine * localPoint.x + cosine * localPoint.y
        )
    }
}

struct RoadSample {
    let point: SIMD2<Float>
    let right: SIMD2<Float>
    let distance: Float
    func offset(_ x: Float) -> SIMD2<Float> { point + right*x }
}

extension RoadSegment {
    var fitsAlignment: Bool {
        centerline.supportsOffsets(leftWidth: crossSection.negativeX.totalWidth,
                                   rightWidth: crossSection.positiveX.totalWidth)
    }

    /// Bound midpoint error across the entire strip, including the wider outer edge.
    func samples(from lower: Float = 0, to upper: Float = 1) -> [RoadSample] {
        let line = centerline
        func sample(_ t: Float) -> RoadSample {
            RoadSample(point: line.point(at: t), right: -line.normal(at: t), distance: line.distance(at: t))
        }
        var result = [sample(lower)]
        func refine(_ lo: Float, _ hi: Float, _ a: RoadSample, _ b: RoadSample, _ depth: Int) {
            let mid = (lo+hi)/2
            let m = sample(mid)
            let offsets: [Float] = [-crossSection.negativeX.totalWidth,0,crossSection.positiveX.totalWidth]
            let split = simd_dot(a.right,b.right) < 0.998 || offsets.contains {
                simd_distance(m.offset($0),(a.offset($0)+b.offset($0))/2) > 0.025
            }
            if depth < 10 && split {
                refine(lo,mid,a,m,depth+1)
                refine(mid,hi,m,b,depth+1)
            } else { result.append(b) }
        }
        refine(lower,upper,result[0],sample(upper),0)
        return result
    }

    /// Exact quadratic restriction, including off-centre control points.
    func portion(from lo: Float, to hi: Float) -> RoadSegment {
        let line = centerline
        let a = line.point(at: lo), b = line.point(at: hi)
        let chord = b-a
        var piece = self
        piece.position = (a+b)/2
        piece.length = simd_length(chord)
        piece.rotation = atan2(chord.x,chord.y)
        if alignment != .straight && piece.length > 0 {
            let d = chord/piece.length
            let v = (line.point(at: (lo+hi)/2)-piece.position)*(2/piece.length)
            piece.alignment = .quadratic(localControl: [0.5+simd_dot(v,d),simd_dot(v,[-d.y,d.x])])
        }
        return piece
    }
}

import Foundation
import simd

enum RoadConstructionDefaults {
    static let minimumLength: Float = 1
    static let defaultCrossSection = StreetLayout.defaultRoad
}

enum RoadConstructionValidationError: Equatable {
    case nonFinitePoint
    case nonFiniteElevation
    case invalidRoadGeometry
    case tooShort(actual: Float, minimum: Float)
}

struct RoadConstructionResolution: Equatable {
    let startPoint: SIMD2<Float>
    let endPoint: SIMD2<Float>
    let position: SIMD2<Float>
    let rotation: Float
    let length: Float
}

/// Pure geometry and validation for straight-road construction.
enum RoadConstructionSolver {
    static func validationError(
        startPoint: SIMD2<Float>,
        endPoint: SIMD2<Float>,
        minimumLength: Float = RoadConstructionDefaults.minimumLength
    ) -> RoadConstructionValidationError? {
        guard isFinite(startPoint), isFinite(endPoint) else {
            return .nonFinitePoint
        }

        let length = simd_length(endPoint - startPoint)
        let minimum = max(0.001, minimumLength)
        guard length >= minimum else {
            return .tooShort(actual: length, minimum: minimum)
        }

        return nil
    }

    static func resolve(
        startPoint: SIMD2<Float>,
        endPoint: SIMD2<Float>,
        minimumLength: Float = RoadConstructionDefaults.minimumLength
    ) -> RoadConstructionResolution? {
        guard validationError(
            startPoint: startPoint,
            endPoint: endPoint,
            minimumLength: minimumLength
        ) == nil else {
            return nil
        }

        let delta = endPoint - startPoint
        let length = simd_length(delta)

        return RoadConstructionResolution(
            startPoint: startPoint,
            endPoint: endPoint,
            position: (startPoint + endPoint) / 2,
            rotation: atan2(delta.x, delta.y),
            length: length
        )
    }

    static func validationError(
        for road: RoadSegment,
        minimumLength: Float = RoadConstructionDefaults.minimumLength
    ) -> RoadConstructionValidationError? {
        guard
            road.position.x.isFinite,
            road.position.y.isFinite,
            road.rotation.isFinite,
            road.length.isFinite
        else {
            return .invalidRoadGeometry
        }

        guard road.elevation.isFinite else {
            return .nonFiniteElevation
        }

        let minimum = max(0.001, minimumLength)
        guard road.length >= minimum else {
            return .tooShort(actual: road.length, minimum: minimum)
        }

        return nil
    }

    static func makeRoad(
        id: UUID = UUID(),
        startPoint: SIMD2<Float>,
        endPoint: SIMD2<Float>,
        elevation: Float = SiteCoordinates.datum,
        crossSection: StreetLayout = RoadConstructionDefaults.defaultCrossSection,
        minimumLength: Float = RoadConstructionDefaults.minimumLength
    ) -> RoadSegment? {
        guard elevation.isFinite else { return nil }
        guard let resolution = resolve(
            startPoint: startPoint,
            endPoint: endPoint,
            minimumLength: minimumLength
        ) else {
            return nil
        }

        return RoadSegment(
            id: id,
            position: resolution.position,
            rotation: resolution.rotation,
            length: resolution.length,
            elevation: elevation,
            crossSection: crossSection
        )
    }

    private static func isFinite(_ point: SIMD2<Float>) -> Bool {
        point.x.isFinite && point.y.isFinite
    }
}

/// Transient state for a future draw-road interaction.
/// It can produce a preview without changing SceneStore.
struct RoadConstructionSession: Equatable {
    let id: UUID
    let rawStartPoint: SIMD2<Float>
    let startPoint: SIMD2<Float>
    let startSnapCandidate: RoadSnapCandidate?
    var rawCurrentPoint: SIMD2<Float>
    var currentPoint: SIMD2<Float>
    var snapCandidate: RoadSnapCandidate?
    var elevation: Float
    var crossSection: StreetLayout
    let minimumLength: Float

    init(
        id: UUID = UUID(),
        startPoint: SIMD2<Float>,
        elevation: Float = SiteCoordinates.datum,
        crossSection: StreetLayout = RoadConstructionDefaults.defaultCrossSection,
        minimumLength: Float = RoadConstructionDefaults.minimumLength
    ) {
        self.id = id
        self.rawStartPoint = startPoint
        self.startPoint = startPoint
        self.startSnapCandidate = nil
        self.rawCurrentPoint = startPoint
        self.currentPoint = startPoint
        self.snapCandidate = nil
        self.elevation = elevation
        self.crossSection = crossSection
        self.minimumLength = minimumLength
    }

    init(
        id: UUID = UUID(),
        rawStartPoint: SIMD2<Float>,
        snappedTo startSnapCandidate: RoadSnapCandidate?,
        elevation: Float = SiteCoordinates.datum,
        crossSection: StreetLayout = RoadConstructionDefaults.defaultCrossSection,
        minimumLength: Float = RoadConstructionDefaults.minimumLength
    ) {
        self.id = id
        self.rawStartPoint = rawStartPoint
        self.startPoint = startSnapCandidate?.position ?? rawStartPoint
        self.startSnapCandidate = startSnapCandidate
        self.rawCurrentPoint = rawStartPoint
        self.currentPoint = rawStartPoint
        self.snapCandidate = nil
        self.elevation = elevation
        self.crossSection = crossSection
        self.minimumLength = minimumLength
    }

    mutating func updateCurrentPoint(_ point: SIMD2<Float>) {
        rawCurrentPoint = point
        currentPoint = point
        snapCandidate = nil
    }

    mutating func updateCurrentPoint(
        _ rawPoint: SIMD2<Float>,
        snappedTo candidate: RoadSnapCandidate?
    ) {
        rawCurrentPoint = rawPoint
        currentPoint = candidate?.position ?? rawPoint
        snapCandidate = candidate
    }

    var validationError: RoadConstructionValidationError? {
        if !elevation.isFinite {
            return .nonFiniteElevation
        }

        return RoadConstructionSolver.validationError(
            startPoint: startPoint,
            endPoint: currentPoint,
            minimumLength: minimumLength
        )
    }

    var preview: RoadSegment? {
        RoadConstructionSolver.makeRoad(
            id: id,
            startPoint: startPoint,
            endPoint: currentPoint,
            elevation: elevation,
            crossSection: crossSection,
            minimumLength: minimumLength
        )
    }

    var canCommit: Bool {
        preview != nil
    }
}

import Foundation
import simd

/// The canonical, renderer-independent description of the first StreetLab scene.
/// All distances are metres and all angles are radians.
struct UrbanScene {
    var street: StreetLayout
    var objects: [UrbanObject]

    static let demo = UrbanScene(
        street: StreetLayout(
            length: 28,
            vehicleLaneWidth: 3.2,
            parkingWidth: 2.4,
            bikeLaneWidth: 1.8,
            sidewalkWidth: 3.0
        ),
        objects: [
            UrbanObject(kind: .building, position: SIMD3(-8.0, 3.0, -8.0), size: SIMD3(8.0, 6.0, 8.0), color: .warmBuilding),
            UrbanObject(kind: .building, position: SIMD3(8.0, 4.0, -8.0), size: SIMD3(8.0, 8.0, 8.0), color: .coolBuilding),
            UrbanObject(kind: .tree, position: SIMD3(-10.0, 0.0, 5.8), size: SIMD3(repeating: 1.4), color: .tree),
            UrbanObject(kind: .tree, position: SIMD3(10.0, 0.0, 5.8), size: SIMD3(repeating: 1.4), color: .tree),
            UrbanObject(kind: .bench, position: SIMD3(-6.0, 0.45, 5.8), size: SIMD3(2.0, 0.9, 0.55), color: .bench),
            UrbanObject(kind: .bench, position: SIMD3(6.0, 0.45, 5.8), size: SIMD3(2.0, 0.9, 0.55), color: .bench)
        ]
    )
}

struct StreetLayout {
    var length: Float
    var vehicleLaneWidth: Float
    var parkingWidth: Float
    var bikeLaneWidth: Float
    var sidewalkWidth: Float

    var totalWidth: Float {
        2 * sidewalkWidth + 2 * parkingWidth + 2 * bikeLaneWidth + 2 * vehicleLaneWidth
    }
}

enum UrbanObjectKind: String {
    case building, tree, bench
}

struct UrbanObject: Identifiable {
    let id = UUID()
    var kind: UrbanObjectKind
    var position: SIMD3<Float>
    var size: SIMD3<Float>
    var rotation: Float = 0
    var color: UrbanColor
}

enum UrbanColor {
    case warmBuilding, coolBuilding, tree, bench
    case sidewalk, bikeLane, parking, road, trunk
}

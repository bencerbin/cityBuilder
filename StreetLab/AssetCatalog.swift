import Foundation
import simd

enum AssetCategory: String, CaseIterable, Codable, Hashable {
    case buildings
    case plants
    case streets
}

struct AssetSubcategory: Identifiable, Codable, Hashable {
    let id: String
    let title: String
}

enum StreetAssetKind: String, Codable, Hashable {
    case sidewalk
    case road
}

enum AssetSource: Codable, Hashable {
    case procedural(UrbanObjectKind)
    case proceduralStreet(StreetAssetKind)
    case usdZ(resourceName: String)
}

/// Describes something the user can add to a scene.
/// It contains no RealityKit entities and no scene-specific identity.
struct AssetDefinition: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let category: AssetCategory
    let subcategoryID: String?
    let source: AssetSource
    let defaultSize: SIMD3<Float>
    let defaultColor: UrbanColor
    let previewName: String?
}

enum AssetCatalog {
    static let all: [AssetDefinition] = [
        AssetDefinition(
            id: "building.warm",
            title: "Warm Building",
            category: .buildings,
            subcategoryID: nil,
            source: .procedural(.building),
            defaultSize: [8.0, 6.0, 8.0],
            defaultColor: .warmBuilding,
            previewName: nil
        ),
        AssetDefinition(
            id: "building.cool",
            title: "Cool Building",
            category: .buildings,
            subcategoryID: nil,
            source: .procedural(.building),
            defaultSize: [8.0, 8.0, 8.0],
            defaultColor: .coolBuilding,
            previewName: nil
        ),
        AssetDefinition(
            id: "building.warm.midrise",
            title: "Warm Mid-Rise",
            category: .buildings,
            subcategoryID: nil,
            source: .procedural(.warmMidRise),
            defaultSize: [8.0, 13.0, 8.0],
            defaultColor: .warmBuilding,
            previewName: nil
        ),
        AssetDefinition(
            id: "building.apartment.block",
            title: "Apartment Building (2,560 tri)",
            category: .buildings,
            subcategoryID: nil,
            source: .usdZ(resourceName: "ApartmentBlockLOD2"),
            defaultSize: [6.0, 10.2, 9.8],
            defaultColor: .warmBuilding,
            previewName: nil
        ),
        AssetDefinition(
            id: "plant.tree.standard",
            title: "Street Tree",
            category: .plants,
            subcategoryID: nil,
            source: .procedural(.tree),
            defaultSize: [1.4, 1.4, 1.4],
            defaultColor: .tree,
            previewName: nil
        ),
        AssetDefinition(
            id: "street.bench.standard",
            title: "Street Bench",
            category: .streets,
            subcategoryID: "streets.street-furniture",
            source: .procedural(.bench),
            defaultSize: [2.0, 0.9, 0.55],
            defaultColor: .bench,
            previewName: nil
        ),
        AssetDefinition(
            id: "street.sidewalk.standard",
            title: "Sidewalk Segment",
            category: .streets,
            subcategoryID: "streets.sidewalks",
            source: .proceduralStreet(.sidewalk),
            defaultSize: [3.0, 0.18, 28.0],
            defaultColor: .sidewalk,
            previewName: nil
        ),
        AssetDefinition(
            id: "street.road.standard",
            title: "Road Segment",
            category: .streets,
            subcategoryID: "streets.roads",
            source: .proceduralStreet(.road),
            defaultSize: [3.2, 0.05, 28.0],
            defaultColor: .road,
            previewName: nil
        )
    ]

    static let subcategories: [AssetSubcategory] = [
        AssetSubcategory(id: "streets.sidewalks", title: "Sidewalks"),
        AssetSubcategory(id: "streets.roads", title: "Roads"),
        AssetSubcategory(id: "streets.street-furniture", title: "Furniture")
    ]

    static func definition(withID id: String) -> AssetDefinition? {
        all.first { $0.id == id }
    }

    static func definitions(in category: AssetCategory) -> [AssetDefinition] {
        all.filter { $0.category == category }
    }

    static func subcategories(for category: AssetCategory) -> [AssetSubcategory] {
        switch category {
        case .streets:
            return subcategories
        case .buildings, .plants:
            return []
        }
    }
}

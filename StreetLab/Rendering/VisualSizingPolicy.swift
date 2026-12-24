import simd

enum VisualSizingStrategy: Equatable {
    case parentEntityScale
    case rebuildVisual
}

/// Renderer-facing sizing policy. The MVP uses parent scaling for every asset.
/// Future asset definitions can select `.rebuildVisual` here without changing
/// UrbanObject, SceneStore, or the spatial manipulation code.
enum VisualSizingPolicy {
    static func strategy(for object: UrbanObject) -> VisualSizingStrategy {
        .parentEntityScale
    }

    static func baseSize(for object: UrbanObject, definitions: [AssetDefinition] = AssetCatalog.all) -> SIMD3<Float> {
        guard
            let assetID = object.assetID,
            let definition = definitions.first(where: { $0.id == assetID })
        else {
            // Existing procedural scene objects were authored at their current
            // size, so that size is their visual baseline.
            return object.size
        }

        return definition.defaultSize
    }

    static func scale(for object: UrbanObject) -> SIMD3<Float> {
        scale(for: object.size, relativeTo: baseSize(for: object))
    }

    static func scale(
        for size: SIMD3<Float>,
        relativeTo baseSize: SIMD3<Float>
    ) -> SIMD3<Float> {
        SIMD3(
            size.x / max(baseSize.x, 0.001),
            size.y / max(baseSize.y, 0.001),
            size.z / max(baseSize.z, 0.001)
        )
    }
}

import Foundation

/// Phase 0 site-scene envelope.
///
/// The existing UrbanScene remains the canonical editable payload for now.
/// Future phases can add roads, terrain, and plan geometry beside it without
/// making RealityKit or SwiftUI part of the document model.
struct SiteScene: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var urbanScene: UrbanScene

    init(
        id: UUID = UUID(),
        name: String = "Untitled Site",
        urbanScene: UrbanScene = .demo
    ) {
        self.id = id
        self.name = name
        self.urbanScene = urbanScene
    }

    /// Compatibility projection for systems that still operate on UrbanScene.
    var urbanSceneProjection: UrbanScene {
        urbanScene
    }
}

extension UrbanScene {
    /// Embeds the current scene without changing any object IDs or values.
    func embeddedAsSiteScene(
        id: UUID = UUID(),
        name: String = "Untitled Site"
    ) -> SiteScene {
        SiteScene(id: id, name: name, urbanScene: self)
    }
}

extension SiteScene {
    /// Extracts the legacy scene representation without losing current data.
    func extractingUrbanScene() -> UrbanScene {
        urbanSceneProjection
    }
}

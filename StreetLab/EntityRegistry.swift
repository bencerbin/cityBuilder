import RealityKit
import Foundation

/// Links persistent model identities to their current RealityKit projections.
@MainActor
final class EntityRegistry {
    private(set) var entities: [UUID: Entity] = [:]

    func register(_ entity: Entity, for objectID: UUID) {
        entities[objectID] = entity
    }

    func entity(for objectID: UUID) -> Entity? {
        entities[objectID]
    }

    func objectID(for entity: Entity) -> UUID? {
        var current: Entity? = entity

        while let candidate = current {
            if let component = candidate.components[SceneObjectComponent.self] {
                return component.objectID
            }
            current = candidate.parent
        }

        return nil
    }

    func remove(objectID: UUID) {
        entities.removeValue(forKey: objectID)
    }
}

struct SceneObjectComponent: Component {
    let objectID: UUID
}

struct SelectionIndicatorComponent: Component {
}

struct BackgroundSurfaceComponent: Component {
}

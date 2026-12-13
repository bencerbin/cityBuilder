import Foundation
import simd

/// Transient state for one continuous placement operation.
///
/// A session is not part of the saved scene. It describes the asset currently
/// being previewed and can be discarded without changing SceneStore.
struct PlacementSession: Identifiable, Equatable {
    let id: UUID
    let definitionID: String
    let initialPosition: SIMD3<Float>
    let initialSize: SIMD3<Float>

    var position: SIMD3<Float>
    var rotation: Float
    var size: SIMD3<Float>
    var isValid: Bool

    init(
        definition: AssetDefinition,
        initialPosition: SIMD3<Float>,
        id: UUID = UUID()
    ) {
        self.id = id
        self.definitionID = definition.id
        self.initialPosition = initialPosition
        self.initialSize = definition.defaultSize
        self.position = initialPosition
        self.rotation = 0
        self.size = definition.defaultSize
        self.isValid = true
    }
}

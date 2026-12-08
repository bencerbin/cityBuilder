import Foundation

/// The lifecycle of the shared placement workflow.
///
/// The state is deliberately small. Detailed, rapidly changing values belong
/// to PlacementSession; this enum answers the higher-level question of whether
/// the app is currently in placement mode.
enum PlacementState: String, Codable, Equatable {
    case idle
    case loading
    case placing
}

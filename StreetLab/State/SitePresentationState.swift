import Combine
import Foundation

/// Discrete presentation multipliers for the RealityKit scene root.
/// These values never change canonical metre-based object or road dimensions.
enum SiteViewingScale: Float, CaseIterable, Equatable, Identifiable {
    case half = 0.5
    case standard = 1.0
    case double = 2.0

    var id: Float { rawValue }

    var label: String {
        String(format: "%.1fx", rawValue)
    }

    var canDecrease: Bool {
        self != Self.allCases.first
    }

    var canIncrease: Bool {
        self != Self.allCases.last
    }

    var decreased: SiteViewingScale {
        switch self {
        case .half: return .half
        case .standard: return .half
        case .double: return .standard
        }
    }

    var increased: SiteViewingScale {
        switch self {
        case .half: return .standard
        case .standard: return .double
        case .double: return .double
        }
    }
}

enum SitePresentationScaleSolver {
    /// The simulator-facing scale that makes the metre-based demo fit in view.
    /// `SiteViewingScale` is a multiplier on this presentation value only.
    static let baseRealityKitScale: Float = 0.10

    static func rootScale(for viewingScale: SiteViewingScale) -> SIMD3<Float> {
        SIMD3(repeating: baseRealityKitScale * viewingScale.rawValue)
    }
}

@MainActor
final class SitePresentationStore: ObservableObject {
    @Published private(set) var viewingScale: SiteViewingScale

    init(viewingScale: SiteViewingScale = .standard) {
        self.viewingScale = viewingScale
    }

    func decreaseScale() {
        viewingScale = viewingScale.decreased
    }

    func increaseScale() {
        viewingScale = viewingScale.increased
    }

    func setViewingScale(_ scale: SiteViewingScale) {
        viewingScale = scale
    }
}

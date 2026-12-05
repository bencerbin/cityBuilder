import RealityKit
import SwiftUI

struct StreetImmersiveView: View {
    private let scene: Entity = {
        let scene = StreetSceneBuilder().makeScene()

        // The model remains in real-world metres. This transform is only for the
        // initial simulator presentation so the whole neighbourhood fits in view.
        scene.scale = SIMD3(repeating: 0.10)
        scene.position = [0, 0.75, -1.6]
        return scene
    }()

    var body: some View {
        RealityView { content in
            content.add(scene)
        }
    }
}

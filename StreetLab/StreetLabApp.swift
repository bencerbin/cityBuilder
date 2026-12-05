import SwiftUI

@main
struct StreetLabApp: App {
    @State private var immersionStyle: ImmersionStyle = .mixed

    var body: some Scene {
        WindowGroup {
            ContentView()
        }

        ImmersiveSpace(id: "StreetLabSpace") {
            StreetImmersiveView()
        }
        .immersionStyle(selection: $immersionStyle, in: .mixed)
    }
}

import SwiftUI

@main
struct ARPaintApp: App {
    init() { Lang.registerDefault() }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
    }
}

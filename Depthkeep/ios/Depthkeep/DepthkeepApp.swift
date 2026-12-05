import SwiftUI

@main
struct DepthkeepApp: App {
    var body: some Scene {
        WindowGroup {
            GameWebView()
                .ignoresSafeArea()
                .preferredColorScheme(.dark)
        }
    }
}

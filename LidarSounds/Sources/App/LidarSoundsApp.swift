import SwiftUI

@main
struct LidarSoundsApp: App {
    var body: some Scene {
        WindowGroup {
            SoundscapeRootView()
                .preferredColorScheme(.dark)
        }
    }
}

import SwiftUI

struct SoundscapeRootView: View {
    @State private var showSplash = true

    var body: some View {
        ZStack {
            SpatialSoundscapeView(onClose: nil, splashComplete: !showSplash)

            if showSplash {
                SoundscapeSplashView {
                    withAnimation(.easeOut(duration: 0.35)) {
                        showSplash = false
                    }
                }
                .transition(.opacity)
                .zIndex(10)
            }
        }
    }
}

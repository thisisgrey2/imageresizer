import SwiftUI

@main
struct ImageResizerApp: App {
    var body: some Scene {
        WindowGroup("Image Resizer") {
            ContentView()
        }
        .windowResizability(.contentSize)
        .defaultSize(width: WindowMetrics.size.width, height: WindowMetrics.size.height)
    }
}

enum WindowMetrics {
    // The reference screenshot was captured on a Retina display, so we match its
    // visual size in macOS points rather than raw screenshot pixels.
    static let size = CGSize(width: 570, height: 540)
}

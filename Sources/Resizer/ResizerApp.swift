import SwiftUI

@main
struct ImageResizerApp: App {
    private let smokeTestConfiguration: AppSmokeTestConfiguration?
    @StateObject private var viewModel: ResizeViewModel

    init() {
        let smokeTestConfiguration = AppSmokeTestConfiguration.current
        self.smokeTestConfiguration = smokeTestConfiguration
        _viewModel = StateObject(
            wrappedValue: ResizeViewModel(
                processorClient: smokeTestConfiguration?.makeProcessorClient() ?? .live,
                preferencesClient: smokeTestConfiguration?.makePreferencesClient() ?? .live
            )
        )
    }

    var body: some Scene {
        WindowGroup("Image Resizer") {
            AppRootView(
                viewModel: viewModel,
                smokeTestConfiguration: smokeTestConfiguration
            )
        }
        .windowResizability(.contentSize)
        .defaultSize(width: WindowMetrics.size.width, height: WindowMetrics.size.height)
    }
}

private struct AppRootView: View {
    @ObservedObject var viewModel: ResizeViewModel
    let smokeTestConfiguration: AppSmokeTestConfiguration?
    @State private var didStartSmokeTest = false

    var body: some View {
        ContentView(viewModel: viewModel)
            .task {
                guard let smokeTestConfiguration, !didStartSmokeTest else {
                    return
                }

                didStartSmokeTest = true
                await smokeTestConfiguration.run(with: viewModel)
            }
    }
}

enum WindowMetrics {
    // The reference screenshot was captured on a Retina display, so we match its
    // visual size in macOS points rather than raw screenshot pixels.
    static let size = CGSize(width: 570, height: 540)
}

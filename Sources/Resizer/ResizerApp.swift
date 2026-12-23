import Foundation
import SwiftUI

struct ImageResizerApp: App {
    private let smokeTestConfiguration: AppSmokeTestConfiguration?
    private let terminalCommandManager: TerminalCommandManager?

    init() {
        let smokeTestConfiguration = AppSmokeTestConfiguration.current
        self.smokeTestConfiguration = smokeTestConfiguration
        self.terminalCommandManager = smokeTestConfiguration == nil ? TerminalCommandManager() : nil
    }

    var body: some Scene {
        WindowGroup("Image Resizer", id: "resize") {
            AppRootView(
                smokeTestConfiguration: smokeTestConfiguration,
                terminalCommandManager: terminalCommandManager
            )
            .fontDesign(.monospaced)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: WindowMetrics.size.width, height: WindowMetrics.size.height)
    }
}

private struct AppRootView: View {
    @StateObject private var viewModel: ResizeViewModel
    let smokeTestConfiguration: AppSmokeTestConfiguration?
    let terminalCommandManager: TerminalCommandManager?
    @Environment(\.openWindow) private var openWindow
    @State private var didStartSmokeTest = false

    init(smokeTestConfiguration: AppSmokeTestConfiguration?, terminalCommandManager: TerminalCommandManager?) {
        self.smokeTestConfiguration = smokeTestConfiguration
        self.terminalCommandManager = terminalCommandManager
        _viewModel = StateObject(
            wrappedValue: ResizeViewModel(
                processorClient: smokeTestConfiguration?.makeProcessorClient() ?? .live,
                preferencesClient: smokeTestConfiguration?.makePreferencesClient() ?? .live
            )
        )
    }

    var body: some View {
        ContentView(viewModel: viewModel)
            .task {
                refreshTerminalCommandIfPossible()
            }
            .task {
                guard let smokeTestConfiguration, !didStartSmokeTest else {
                    return
                }

                didStartSmokeTest = true
                await smokeTestConfiguration.run(with: viewModel, openWindow: openWindow)
            }
    }

    private func refreshTerminalCommandIfPossible() {
        guard let terminalCommandManager else {
            return
        }

        do {
            _ = try terminalCommandManager.refresh()
        } catch {
            // Keep failures invisible in the main UI. The next app launch can retry.
            NSLog("ImageResizer terminal command refresh failed: %@", error.localizedDescription)
        }
    }
}

enum WindowMetrics {
    // The reference screenshot was captured on a Retina display, so we match its
    // visual size in macOS points rather than raw screenshot pixels.
    static let size = CGSize(width: 570, height: 540)
}

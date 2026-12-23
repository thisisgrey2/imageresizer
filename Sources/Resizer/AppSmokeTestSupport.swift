import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct AppSmokeTestResult: Codable, Equatable {
    struct Snapshot: Codable, Equatable {
        let windowTitle: String
        let maxDimensionText: String
        let statusMessage: String
        let isProcessing: Bool
        let stats: DisplayStatsPayload
    }

    struct DisplayStatsPayload: Codable, Equatable {
        let queuedImages: Int
        let resizedImages: Int
        let skippedImages: Int
        let failedImages: Int
        let originalTotalBytes: Int64
        let finalTotalBytes: Int64
    }

    struct ProcessorCall: Codable, Equatable {
        let imageNames: [String]
        let maxDimension: Int
    }

    let scenario: String
    let snapshot: Snapshot
    let processorCalls: [ProcessorCall]
}

enum AppSmokeTestError: LocalizedError {
    case missingOutputPath
    case unsupportedScenario(String)
    case windowNotFound
    case timedOutWaiting(String)

    var errorDescription: String? {
        switch self {
        case .missingOutputPath:
            return "Missing smoke test output path."
        case let .unsupportedScenario(scenario):
            return "Unsupported smoke test scenario: \(scenario)"
        case .windowNotFound:
            return "The app window did not appear."
        case let .timedOutWaiting(description):
            return "Timed out waiting for \(description)."
        }
    }
}

actor AppSmokeTestRecorder {
    private(set) var models: [ResizeViewModel] = []

    func register(_ model: ResizeViewModel) -> Bool {
        models.append(model)
        return models.count == 1
    }

    private var calls: [AppSmokeTestResult.ProcessorCall] = []

    func record(imageURLs: [URL], maxDimension: Int) {
        let imageNames = imageURLs.map(\.lastPathComponent)
        calls.append(
            AppSmokeTestResult.ProcessorCall(
                imageNames: imageNames,
                maxDimension: maxDimension
            )
        )
    }

    func allCalls() -> [AppSmokeTestResult.ProcessorCall] {
        calls
    }
}

struct AppSmokeTestConfiguration {
    enum Scenario: String {
        case windows
        case launch
        case queueAppend = "queue-append"
    }

    let scenario: Scenario
    let outputURL: URL
    let recorder = AppSmokeTestRecorder()

    static var current: AppSmokeTestConfiguration? {
        let environment = ProcessInfo.processInfo.environment
        guard let rawScenario = environment["IMAGE_RESIZER_SMOKE_TEST_SCENARIO"] else {
            return nil
        }

        guard let scenario = Scenario(rawValue: rawScenario) else {
            return AppSmokeTestConfiguration.invalidScenario(rawScenario)
        }

        guard let outputPath = environment["IMAGE_RESIZER_SMOKE_TEST_OUTPUT"], !outputPath.isEmpty else {
            return AppSmokeTestConfiguration.missingOutput
        }

        return AppSmokeTestConfiguration(
            scenario: scenario,
            outputURL: URL(fileURLWithPath: outputPath)
        )
    }

    private static func invalidScenario(_ rawValue: String) -> AppSmokeTestConfiguration {
        AppSmokeTestConfiguration(
            scenario: .launch,
            outputURL: URL(fileURLWithPath: "/dev/null"),
            startupError: AppSmokeTestError.unsupportedScenario(rawValue)
        )
    }

    private static var missingOutput: AppSmokeTestConfiguration {
        AppSmokeTestConfiguration(
            scenario: .launch,
            outputURL: URL(fileURLWithPath: "/dev/null"),
            startupError: AppSmokeTestError.missingOutputPath
        )
    }

    private let startupError: AppSmokeTestError?

    init(
        scenario: Scenario,
        outputURL: URL,
        startupError: AppSmokeTestError? = nil
    ) {
        self.scenario = scenario
        self.outputURL = outputURL
        self.startupError = startupError
    }

    func makeProcessorClient() -> ImageBatchProcessorClient {
        ImageBatchProcessorClient(
            discoverImageFiles: { items in
                items
            },
            processImages: { imageURLs, maxDimension, progress in
                await recorder.record(imageURLs: imageURLs, maxDimension: maxDimension)

                var resizedImages = 0
                for (index, _) in imageURLs.enumerated() {
                    try await Task.sleep(nanoseconds: 60_000_000)
                    resizedImages += 1
                    await progress(
                        ResizeProgressUpdate(
                            processedImages: index + 1,
                            resizedImages: resizedImages,
                            skippedImages: 0,
                            failedImages: 0,
                            originalTotalBytes: Int64((index + 1) * 5_000_000),
                            finalTotalBytes: Int64((index + 1) * 3_000_000)
                        )
                    )
                }

                return ResizeSummary(
                    discoveredImages: imageURLs.count,
                    resizedImages: imageURLs.count,
                    skippedImages: 0,
                    failedImages: 0,
                    originalTotalBytes: Int64(imageURLs.count * 5_000_000),
                    finalTotalBytes: Int64(imageURLs.count * 3_000_000)
                )
            }
        )
    }

    func makePreferencesClient() -> AppPreferencesClient {
        AppPreferencesClient(
            loadMaxDimension: {
                nil
            },
            saveMaxDimension: { _ in
            },
            loadBundledCLIAppPath: {
                nil
            },
            saveBundledCLIAppPath: { _ in
            }
        )
    }

    @MainActor
    func run(with viewModel: ResizeViewModel, openWindow: OpenWindowAction) async {
        guard await recorder.register(viewModel) else { return }
        do {
            if let startupError {
                throw startupError
            }

            _ = try await waitForWindow()

            switch scenario {
            case .windows:
                try await runWindowsScenario(first: viewModel, openWindow: openWindow)
            case .launch:
                break
            case .queueAppend:
                try await runQueueAppendScenario(with: viewModel)
            }

            let snapshot = try await makeSnapshot(from: viewModel)
            let result = AppSmokeTestResult(
                scenario: scenario.rawValue,
                snapshot: snapshot,
                processorCalls: await recorder.allCalls()
            )
            try write(result: result)
        } catch {
            try? write(error: error.localizedDescription)
        }

        await MainActor.run {
            NSApp.terminate(nil)
        }
    }

    @MainActor
    private func runWindowsScenario(first: ResizeViewModel, openWindow: OpenWindowAction) async throws {
        let window = try await waitForWindow()
        first.maxDimensionText = "800"
        let urls = (0..<60).map { URL(fileURLWithPath: "/tmp/first-\($0).png") }
        await first.enqueueDroppedFileURLs(urls)
        openWindow(id: "resize")
        let deadline = ContinuousClock.now + .seconds(2)
        while await recorder.models.count < 2 {
            guard ContinuousClock.now < deadline else { throw AppSmokeTestError.windowNotFound }
            try await Task.sleep(for: .milliseconds(10))
        }
        let second = await recorder.models[1]
        guard !second.isProcessing, second.maxDimensionText == "2400", first.isProcessing else {
            throw AppSmokeTestError.timedOutWaiting("independent window state")
        }
        await second.enqueueDroppedFileURLs([URL(fileURLWithPath: "/tmp/second.png")])
        window.performClose(nil)
        try await waitUntil("close confirmation") { window.attachedSheet != nil }
        if let sheet = window.attachedSheet {
            window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        }
        try await waitUntil("independent cancellation") {
            !window.isVisible && !first.isProcessing && !second.isProcessing &&
                second.displayStats.resizedImages == 1 && first.maxDimensionText == "800"
        }
    }

    private func runQueueAppendScenario(with viewModel: ResizeViewModel) async throws {
        await MainActor.run {
            viewModel.maxDimensionText = "2400"
            _ = viewModel.handleDrop(
                providers: smokeProviders(for: [
                    URL(fileURLWithPath: "/tmp/queue-first-a.png"),
                    URL(fileURLWithPath: "/tmp/queue-first-b.png")
                ])
            )
        }

        try await Task.sleep(nanoseconds: 70_000_000)

        await MainActor.run {
            viewModel.maxDimensionText = "1200"
            _ = viewModel.handleDrop(
                providers: smokeProviders(for: [
                    URL(fileURLWithPath: "/tmp/queue-second.png")
                ])
            )
        }

        try await waitUntil("queue processing to finish") {
            !viewModel.isProcessing
        }
    }

    private func makeSnapshot(from viewModel: ResizeViewModel) async throws -> AppSmokeTestResult.Snapshot {
        let window = try await waitForWindow()
        return await MainActor.run {
            let stats = viewModel.displayStats
            return AppSmokeTestResult.Snapshot(
                windowTitle: window.title,
                maxDimensionText: viewModel.maxDimensionText,
                statusMessage: viewModel.statusMessage,
                isProcessing: viewModel.isProcessing,
                stats: AppSmokeTestResult.DisplayStatsPayload(
                    queuedImages: stats.queuedImages,
                    resizedImages: stats.resizedImages,
                    skippedImages: stats.skippedImages,
                    failedImages: stats.failedImages,
                    originalTotalBytes: stats.originalTotalBytes,
                    finalTotalBytes: stats.finalTotalBytes
                )
            )
        }
    }

    private func waitForWindow(timeoutNanoseconds: UInt64 = 2_000_000_000) async throws -> NSWindow {
        let deadline = ContinuousClock.now + .nanoseconds(Int(timeoutNanoseconds))
        while ContinuousClock.now < deadline {
            if let window = await MainActor.run(body: { NSApp.windows.first(where: \.isVisible) }) {
                return window
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw AppSmokeTestError.windowNotFound
    }

    private func waitUntil(
        _ description: String,
        timeoutNanoseconds: UInt64 = 4_000_000_000,
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .nanoseconds(Int(timeoutNanoseconds))
        while ContinuousClock.now < deadline {
            if await MainActor.run(body: condition) {
                return
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw AppSmokeTestError.timedOutWaiting(description)
    }

    private func smokeProviders(for urls: [URL]) -> [NSItemProvider] {
        urls.map { url in
            let provider = NSItemProvider()
            provider.registerDataRepresentation(
                forTypeIdentifier: UTType.fileURL.identifier,
                visibility: .all
            ) { completion in
                completion(url.dataRepresentation, nil)
                return nil
            }
            return provider
        }
    }

    private func write(result: AppSmokeTestResult) throws {
        let data = try JSONEncoder().encode(result)
        try data.write(to: outputURL, options: .atomic)
    }

    private func write(error: String) throws {
        let payload = ["error": error]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [])
        try data.write(to: outputURL, options: .atomic)
    }
}

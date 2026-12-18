import Foundation
import Testing
@testable import ImageResizer

struct AppSmokeTests {
    @Test
    func launchScenarioShowsMainWindow() throws {
        let result = try runSmokeScenario("launch")

        #expect(result.scenario == "launch")
        #expect(result.snapshot.windowTitle == "Image Resizer")
        #expect(result.snapshot.maxDimensionText == "2400")
        #expect(result.snapshot.statusMessage == "Ready for images or folders.")
        #expect(result.snapshot.isProcessing == false)
        #expect(result.snapshot.stats.queuedImages == 0)
        #expect(result.snapshot.stats.resizedImages == 0)
        #expect(result.processorCalls.isEmpty)
    }

    @Test
    func queueAppendScenarioProcessesBatchesInFIFOOrder() throws {
        let result = try runSmokeScenario("queue-append")

        #expect(result.scenario == "queue-append")
        #expect(result.snapshot.windowTitle == "Image Resizer")
        #expect(result.snapshot.maxDimensionText == "1200")
        #expect(result.snapshot.statusMessage == "Finished. 3 processed, 3 resized, 0 skipped, 0 failed.")
        #expect(result.snapshot.isProcessing == false)
        #expect(result.snapshot.stats.queuedImages == 0)
        #expect(result.snapshot.stats.resizedImages == 3)
        #expect(result.snapshot.stats.skippedImages == 0)
        #expect(result.snapshot.stats.failedImages == 0)
        #expect(result.processorCalls == [
            AppSmokeTestResult.ProcessorCall(
                imageNames: ["queue-first-a.png", "queue-first-b.png"],
                maxDimension: 2400
            ),
            AppSmokeTestResult.ProcessorCall(
                imageNames: ["queue-second.png"],
                maxDimension: 1200
            )
        ])
    }

    @Test
    func closingOneWindowCancelsOnlyItsQueue() throws {
        let result = try runSmokeScenario("windows")
        #expect(result.snapshot.statusMessage.hasPrefix("Cancelled."))
        #expect(result.processorCalls.map(\.maxDimension) == [800, 2400])
    }

    private func runSmokeScenario(_ scenario: String) throws -> AppSmokeTestResult {
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: outputURL) }

        let process = Process()
        process.executableURL = try locateAppExecutable()
        process.currentDirectoryURL = repositoryRootURL
        process.environment = ProcessInfo.processInfo.environment.merging([
            "IMAGE_RESIZER_SMOKE_TEST_SCENARIO": scenario,
            "IMAGE_RESIZER_SMOKE_TEST_OUTPUT": outputURL.path
        ]) { _, new in new }

        try process.run()
        try waitForExit(of: process)

        let data = try Data(contentsOf: outputURL)
        if let errorPayload = try? JSONSerialization.jsonObject(with: data) as? [String: String],
           let error = errorPayload["error"] {
            Issue.record("Smoke scenario failed: \(error)")
            throw CocoaError(.coderInvalidValue)
        }

        return try JSONDecoder().decode(AppSmokeTestResult.self, from: data)
    }

    private var repositoryRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func locateAppExecutable() throws -> URL {
        let buildDirectory = repositoryRootURL.appendingPathComponent(".build")
        let candidates = [
            buildDirectory.appendingPathComponent("debug/ImageResizer"),
            buildDirectory.appendingPathComponent("release/ImageResizer")
        ]

        for candidate in candidates {
            let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isExecutableKey])
            if values?.isRegularFile == true, values?.isExecutable == true {
                return candidate
            }
        }

        Issue.record("Unable to locate the built ImageResizer executable in .build.")
        throw CocoaError(.fileNoSuchFile)
    }

    private func waitForExit(of process: Process, timeout: TimeInterval = 5) throws {
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }

        if process.isRunning {
            process.terminate()
            Issue.record("Smoke test app launch timed out.")
            throw CocoaError(.userCancelled)
        }

        #expect(process.terminationStatus == 0)
    }
}

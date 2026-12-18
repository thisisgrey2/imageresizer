import Foundation
import Testing
@testable import ImageResizer

struct ResizeViewModelTests {
    @Test
    @MainActor
    func initializesMaxDimensionFromPreferences() {
        let viewModel = ResizeViewModel(
            processorClient: .immediateSuccess,
            preferencesClient: .test(loadMaxDimension: 1800)
        )

        #expect(viewModel.maxDimensionText == "1800")
    }

    @Test
    @MainActor
    func persistsValidMaxDimensionEdits() async throws {
        let savedValues = SavedValuesRecorder()
        let viewModel = ResizeViewModel(
            processorClient: .immediateSuccess,
            preferencesClient: .test(savedValues: savedValues)
        )

        viewModel.maxDimensionText = "1600"

        #expect(savedValues.values() == [1600])
    }

    @Test
    @MainActor
    func invalidMaxDimensionFallsBackToDefaultAndPersistsIt() async throws {
        let savedValues = SavedValuesRecorder()
        let viewModel = ResizeViewModel(
            processorClient: .immediateSuccess,
            preferencesClient: .test(savedValues: savedValues)
        )

        viewModel.maxDimensionText = "0"
        await viewModel.enqueueDroppedFileURLs(Self.makeURLs("fallback-test"))
        try await Self.waitUntil { !viewModel.isProcessing }

        #expect(viewModel.maxDimensionText == "2400")
        #expect(savedValues.values().last == 2400)
    }

    @Test
    @MainActor
    func processesSingleBatchToCompletion() async throws {
        let client = ImageBatchProcessorClient(
            discoverImageFiles: { items in items },
            processImages: { imageURLs, _, progress in
                progress(
                    ResizeProgressUpdate(
                        processedImages: imageURLs.count,
                        resizedImages: imageURLs.count,
                        skippedImages: 0,
                        failedImages: 0
                    )
                )
                return ResizeSummary(
                    discoveredImages: imageURLs.count,
                    resizedImages: imageURLs.count,
                    skippedImages: 0,
                    failedImages: 0
                )
            }
        )

        let viewModel = ResizeViewModel(processorClient: client)

        await viewModel.enqueueDroppedFileURLs(Self.makeURLs("single-a", "single-b"))
        try await Self.waitUntil { !viewModel.isProcessing }

        let stats = viewModel.displayStats
        #expect(stats.queuedImages == 0)
        #expect(stats.resizedImages == 2)
        #expect(stats.skippedImages == 0)
        #expect(stats.failedImages == 0)
        #expect(viewModel.statusMessage == "Finished. 2 processed, 2 resized, 0 skipped, 0 failed.")
    }

    @Test
    @MainActor
    func appendsSecondBatchWhileProcessingInFIFOOrder() async throws {
        let callLog = ProcessCallLog()
        let firstBatchStarted = AsyncSignal()
        let releaseFirstBatch = AsyncSignal()

        let client = ImageBatchProcessorClient(
            discoverImageFiles: { items in items },
            processImages: { imageURLs, maxDimension, progress in
                let callNumber = await callLog.record(urls: imageURLs, maxDimension: maxDimension)
                if callNumber == 1 {
                    await firstBatchStarted.signal()
                    await releaseFirstBatch.wait()
                }

                progress(
                    ResizeProgressUpdate(
                        processedImages: imageURLs.count,
                        resizedImages: imageURLs.count,
                        skippedImages: 0,
                        failedImages: 0
                    )
                )
                return ResizeSummary(
                    discoveredImages: imageURLs.count,
                    resizedImages: imageURLs.count,
                    skippedImages: 0,
                    failedImages: 0
                )
            }
        )

        let viewModel = ResizeViewModel(processorClient: client)
        let firstBatch = Self.makeURLs("fifo-first")
        let secondBatch = Self.makeURLs("fifo-second")

        await viewModel.enqueueDroppedFileURLs(firstBatch, maxDimension: 2400)
        await firstBatchStarted.wait()
        await viewModel.enqueueDroppedFileURLs(secondBatch, maxDimension: 1200)
        await releaseFirstBatch.signal()

        try await Self.waitUntil { !viewModel.isProcessing }

        let recordedCalls = await callLog.calls()
        #expect(recordedCalls.map(\.urls) == [firstBatch, secondBatch])
        #expect(recordedCalls.map(\.maxDimension) == [2400, 1200])
    }

    @Test
    @MainActor
    func allowsDuplicateDropsAcrossSeparateBatches() async throws {
        let callLog = ProcessCallLog()

        let client = ImageBatchProcessorClient(
            discoverImageFiles: { items in items },
            processImages: { imageURLs, maxDimension, _ in
                _ = await callLog.record(urls: imageURLs, maxDimension: maxDimension)
                return ResizeSummary(
                    discoveredImages: imageURLs.count,
                    resizedImages: imageURLs.count,
                    skippedImages: 0,
                    failedImages: 0
                )
            }
        )

        let viewModel = ResizeViewModel(processorClient: client)
        let duplicateURL = Self.makeURLs("duplicate").first!

        await viewModel.enqueueDroppedFileURLs([duplicateURL], maxDimension: 2400)
        try await Self.waitUntil { !viewModel.isProcessing }

        await viewModel.enqueueDroppedFileURLs([duplicateURL], maxDimension: 2400)
        try await Self.waitUntil {
            !viewModel.isProcessing && viewModel.displayStats.resizedImages == 1
        }

        let recordedCalls = await callLog.calls()
        #expect(recordedCalls.count == 2)
        #expect(recordedCalls[0].urls == [duplicateURL])
        #expect(recordedCalls[1].urls == [duplicateURL])
    }

    @Test
    @MainActor
    func snapshotsMaxDimensionAtDropTime() async throws {
        let callLog = ProcessCallLog()
        let firstBatchStarted = AsyncSignal()
        let releaseFirstBatch = AsyncSignal()

        let client = ImageBatchProcessorClient(
            discoverImageFiles: { items in items },
            processImages: { imageURLs, maxDimension, _ in
                let callNumber = await callLog.record(urls: imageURLs, maxDimension: maxDimension)
                if callNumber == 1 {
                    await firstBatchStarted.signal()
                    await releaseFirstBatch.wait()
                }

                return ResizeSummary(
                    discoveredImages: imageURLs.count,
                    resizedImages: imageURLs.count,
                    skippedImages: 0,
                    failedImages: 0
                )
            }
        )

        let viewModel = ResizeViewModel(processorClient: client)
        viewModel.maxDimensionText = "2400"
        await viewModel.enqueueDroppedFileURLs(Self.makeURLs("snapshot-first"))

        await firstBatchStarted.wait()
        viewModel.maxDimensionText = "1200"
        await viewModel.enqueueDroppedFileURLs(Self.makeURLs("snapshot-second"))
        await releaseFirstBatch.signal()

        try await Self.waitUntil { !viewModel.isProcessing }

        let recordedCalls = await callLog.calls()
        #expect(recordedCalls.map(\.maxDimension) == [2400, 1200])
    }

    @Test
    @MainActor
    func continuesProcessingAfterABatchFailure() async throws {
        let callLog = ProcessCallLog()
        let firstBatchStarted = AsyncSignal()
        let releaseFirstBatch = AsyncSignal()

        let client = ImageBatchProcessorClient(
            discoverImageFiles: { items in items },
            processImages: { imageURLs, maxDimension, _ in
                let callNumber = await callLog.record(urls: imageURLs, maxDimension: maxDimension)
                if callNumber == 1 {
                    await firstBatchStarted.signal()
                    await releaseFirstBatch.wait()
                    throw BatchFailure()
                }

                return ResizeSummary(
                    discoveredImages: imageURLs.count,
                    resizedImages: imageURLs.count,
                    skippedImages: 0,
                    failedImages: 0
                )
            }
        )

        let viewModel = ResizeViewModel(processorClient: client)
        await viewModel.enqueueDroppedFileURLs(Self.makeURLs("failure-first"), maxDimension: 2400)
        await firstBatchStarted.wait()
        await viewModel.enqueueDroppedFileURLs(Self.makeURLs("failure-second"), maxDimension: 2400)
        await releaseFirstBatch.signal()

        try await Self.waitUntil { !viewModel.isProcessing }

        let stats = viewModel.displayStats
        #expect(stats.queuedImages == 0)
        #expect(stats.resizedImages == 1)
        #expect(stats.failedImages == 1)

        let recordedCalls = await callLog.calls()
        #expect(recordedCalls.count == 2)
        #expect(recordedCalls.map { $0.urls.map(\.lastPathComponent) } == [["failure-first"], ["failure-second"]])
    }

    @Test
    @MainActor
    func resetsCompletionStateBeforeStartingBrandNewQueue() async throws {
        let secondBatchStarted = AsyncSignal()
        let releaseSecondBatch = AsyncSignal()
        let callCounter = CallCounter()

        let client = ImageBatchProcessorClient(
            discoverImageFiles: { items in items },
            processImages: { imageURLs, _, _ in
                let callNumber = await callCounter.increment()
                if callNumber == 2 {
                    await secondBatchStarted.signal()
                    await releaseSecondBatch.wait()
                }

                return ResizeSummary(
                    discoveredImages: imageURLs.count,
                    resizedImages: imageURLs.count,
                    skippedImages: 0,
                    failedImages: 0
                )
            }
        )

        let viewModel = ResizeViewModel(processorClient: client)

        await viewModel.enqueueDroppedFileURLs(Self.makeURLs("reset-first"), maxDimension: 2400)
        try await Self.waitUntil { !viewModel.isProcessing }
        #expect(viewModel.displayStats.resizedImages == 1)

        await viewModel.enqueueDroppedFileURLs(Self.makeURLs("reset-second"), maxDimension: 2400)
        await secondBatchStarted.wait()

        let statsDuringSecondQueue = viewModel.displayStats
        #expect(statsDuringSecondQueue.queuedImages == 1)
        #expect(statsDuringSecondQueue.resizedImages == 0)
        #expect(statsDuringSecondQueue.skippedImages == 0)
        #expect(statsDuringSecondQueue.failedImages == 0)

        await releaseSecondBatch.signal()
        try await Self.waitUntil { !viewModel.isProcessing }
        #expect(viewModel.displayStats.resizedImages == 1)
    }

    @Test
    @MainActor
    func cancelsLongRunningQueueAndClearsPendingBatches() async throws {
        let firstProgress = AsyncSignal()
        let callLog = ProcessCallLog()

        let client = ImageBatchProcessorClient(
            discoverImageFiles: { items in items },
            processImages: { imageURLs, maxDimension, progress in
                _ = await callLog.record(urls: imageURLs, maxDimension: maxDimension)

                var resizedImages = 0
                for index in imageURLs.indices {
                    try Task.checkCancellation()
                    try await Task.sleep(nanoseconds: 40_000_000)

                    resizedImages += 1
                    progress(
                        ResizeProgressUpdate(
                            processedImages: index + 1,
                            resizedImages: resizedImages,
                            skippedImages: 0,
                            failedImages: 0
                        )
                    )

                    if index == 0 {
                        await firstProgress.signal()
                    }
                }

                return ResizeSummary(
                    discoveredImages: imageURLs.count,
                    resizedImages: resizedImages,
                    skippedImages: 0,
                    failedImages: 0
                )
            }
        )

        let viewModel = ResizeViewModel(processorClient: client)
        await viewModel.enqueueDroppedFileURLs(
            Self.makeURLs("cancel-a", "cancel-b", "cancel-c"),
            maxDimension: 2400
        )
        await viewModel.enqueueDroppedFileURLs(
            Self.makeURLs("cancel-queued"),
            maxDimension: 1200
        )

        await firstProgress.wait()
        viewModel.cancelProcessing()

        try await Self.waitUntil { !viewModel.isProcessing }

        let stats = viewModel.displayStats
        #expect(stats.queuedImages == 0)
        #expect(stats.failedImages == 0)
        #expect(stats.resizedImages >= 1)
        #expect(stats.resizedImages < 4)
        #expect(viewModel.statusMessage.contains("Cancelled."))

        let recordedCalls = await callLog.calls()
        #expect(recordedCalls.count == 1)
        #expect(recordedCalls[0].urls.map(\.lastPathComponent) == ["cancel-a", "cancel-b", "cancel-c"])
    }

    @Test
    @MainActor
    func cancellationDuringDiscoveryDiscardsLateResults() async {
        let started = AsyncSignal()
        let finish = AsyncSignal()
        let client = ImageBatchProcessorClient(
            discoverImageFiles: { urls in
                await started.signal()
                await finish.wait()
                return urls
            },
            processImages: { _, _, _ in
                Issue.record("Cancelled discovery started resizing")
                throw CancellationError()
            }
        )
        let model = ResizeViewModel(processorClient: client)
        let task = Task { await model.enqueueDroppedFileURLs(Self.makeURLs("pending"), maxDimension: 100) }
        await started.wait()
        model.cancelProcessing()
        #expect(model.isCancelling)
        #expect(model.isProcessing)
        await finish.signal()
        await task.value
        #expect(!model.isProcessing)
        #expect(model.displayStats.queuedImages == 0)
    }

    @MainActor
    private static func waitUntil(
        timeoutNanoseconds: UInt64 = 2_000_000_000,
        pollIntervalNanoseconds: UInt64 = 10_000_000,
        _ condition: @escaping @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .nanoseconds(Int(timeoutNanoseconds))
        while ContinuousClock.now < deadline {
            if condition() {
                return
            }

            try await Task.sleep(nanoseconds: pollIntervalNanoseconds)
        }

        Issue.record("Timed out waiting for queue state to settle.")
    }

    private static func makeURLs(_ names: String...) -> [URL] {
        names.map { name in
            URL(fileURLWithPath: "/tmp/\(name)")
        }
    }
}

private extension ImageBatchProcessorClient {
    static var immediateSuccess: ImageBatchProcessorClient {
        ImageBatchProcessorClient(
            discoverImageFiles: { items in items },
            processImages: { imageURLs, _, progress in
                progress(
                    ResizeProgressUpdate(
                        processedImages: imageURLs.count,
                        resizedImages: imageURLs.count,
                        skippedImages: 0,
                        failedImages: 0
                    )
                )
                return ResizeSummary(
                    discoveredImages: imageURLs.count,
                    resizedImages: imageURLs.count,
                    skippedImages: 0,
                    failedImages: 0
                )
            }
        )
    }
}

private extension AppPreferencesClient {
    static func test(
        loadMaxDimension: Int? = nil,
        savedValues: SavedValuesRecorder? = nil
    ) -> AppPreferencesClient {
        AppPreferencesClient(
            loadMaxDimension: {
                loadMaxDimension
            },
            saveMaxDimension: { value in
                savedValues?.record(value)
            },
            loadBundledCLIAppPath: {
                nil
            },
            saveBundledCLIAppPath: { _ in
            }
        )
    }
}

private struct ProcessCall: Equatable, Sendable {
    let urls: [URL]
    let maxDimension: Int
}

private actor ProcessCallLog {
    private var recordedCalls: [ProcessCall] = []

    func record(urls: [URL], maxDimension: Int) -> Int {
        recordedCalls.append(ProcessCall(urls: urls, maxDimension: maxDimension))
        return recordedCalls.count
    }

    func calls() -> [ProcessCall] {
        recordedCalls
    }
}

private actor AsyncSignal {
    private var isSignalled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isSignalled else {
            return
        }

        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func signal() {
        guard !isSignalled else {
            return
        }

        isSignalled = true
        let continuations = waiters
        waiters.removeAll()
        continuations.forEach { $0.resume() }
    }
}

private actor CallCounter {
    private var value = 0

    func increment() -> Int {
        value += 1
        return value
    }
}

private final class SavedValuesRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedValues: [Int] = []

    func record(_ value: Int) {
        lock.lock()
        recordedValues.append(value)
        lock.unlock()
    }

    func values() -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        return recordedValues
    }
}

private struct BatchFailure: LocalizedError {
    var errorDescription: String? {
        "Injected batch failure"
    }
}

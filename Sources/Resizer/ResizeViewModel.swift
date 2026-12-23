import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ImageBatchProcessorClient: Sendable {
    let discoverImageFiles: @Sendable ([URL]) async throws -> [URL]
    let processImages: @Sendable ([URL], Int, @escaping @Sendable (ResizeProgressUpdate) async -> Void) async throws -> ResizeSummary

    var releaseReservations: @Sendable () -> Void = {}

    static var live: Self {
        let job = UUID()
        return Self(
            discoverImageFiles: { items in
                try await ResizeScheduler.shared.run(job: job) {
                    try ResizeReservations.shared.discover(items, job: job)
                }
            },
            processImages: { imageURLs, maxDimension, progress in
                try await ImageBatchProcessor.scheduled(job: job).process(
                    imageURLs: imageURLs, maxDimension: maxDimension, progress: progress
                )
            },
            releaseReservations: { ResizeReservations.shared.release(job: job) }
        )
    }
}

@MainActor
final class ResizeViewModel: ObservableObject {
    @Published var maxDimensionText: String {
        didSet {
            persistMaxDimensionIfValid(from: maxDimensionText)
        }
    }
    @Published private var queueState = ResizeQueueState()

    private let processorClient: ImageBatchProcessorClient
    private let preferencesClient: AppPreferencesClient
    @Published private var preparations: [UUID: Task<Void, Never>] = [:]
    @Published private(set) var isCancelling = false
    private var lastPreparation: Task<Void, Never>?
    @Published private var processingTask: Task<Void, Never>?

    init(
        processorClient: ImageBatchProcessorClient = .live,
        preferencesClient: AppPreferencesClient = .live
    ) {
        self.processorClient = processorClient
        self.preferencesClient = preferencesClient
        self.maxDimensionText = String(
            preferencesClient.loadMaxDimension() ?? AppPreferencesClient.defaultMaxDimension
        )
    }

    var statusMessage: String {
        if isCancelling { return "Cancelling..." }
        if !preparations.isEmpty && processingTask == nil && !queueState.isBusy {
            return "Preparing dropped items..."
        }
        return queueState.statusMessage
    }

    var isProcessing: Bool {
        !preparations.isEmpty || processingTask != nil
    }

    var activityLog: [ResizeActivity] {
        queueState.activityLog
    }

    var displayStats: DisplayStats {
        queueState.displayStats
    }

    var savedSpaceSummary: SavedSpaceSummary? {
        let stats = queueState.displayStats
        guard stats.originalTotalBytes > 0 else {
            return nil
        }

        let savedBytes = stats.originalTotalBytes - stats.finalTotalBytes
        let savingsRatio = Double(savedBytes) / Double(stats.originalTotalBytes)

        return SavedSpaceSummary(
            originalSizeText: DataSizeFormatter.string(for: stats.originalTotalBytes),
            finalSizeText: DataSizeFormatter.string(for: stats.finalTotalBytes),
            savingsPercentText: String(Int((savingsRatio * 100).rounded())),
            savingsSizeText: DataSizeFormatter.string(for: savedBytes)
        )
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        let supportedProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !supportedProviders.isEmpty else {
            queueState.setFailure("Only files and folders from Finder are supported.")
            return false
        }

        guard !isCancelling else { return false }
        prepare(maxDimension: resolvedMaxDimension()) {
            try await supportedProviders.loadFileURLs()
        }
        return true
    }

    func enqueueDroppedFileURLs(_ urls: [URL], maxDimension: Int? = nil) async {
        guard !isCancelling else { return }
        await prepare(maxDimension: maxDimension ?? resolvedMaxDimension()) { urls }.value
    }

    @discardableResult
    private func prepare(
        maxDimension: Int, load: @escaping @MainActor () async throws -> [URL]
    ) -> Task<Void, Never> {
        resetIfIdle()
        queueState.beginDropLoad()
        let id = UUID()
        let previous = lastPreparation
        let task = Task {
            defer {
                preparations[id] = nil
                if preparations.isEmpty { lastPreparation = nil }
                finishWorkIfIdle()
            }
            do {
                await previous?.value
                try Task.checkCancellation()
                let urls = try await load()
                try Task.checkCancellation()
                queueState.beginDropScan(itemCount: urls.count)
                let images = try await processorClient.discoverImageFiles(urls)
                try Task.checkCancellation()
                guard !images.isEmpty else {
                    queueState.showNoImagesFound()
                    return
                }
                queueState.enqueueBatch(imageURLs: images, maxDimension: maxDimension)
                startProcessing()
            } catch {
                if !Task.isCancelled { showDropError(error) }
            }
        }
        preparations[id] = task
        lastPreparation = task
        return task
    }

    func cancelProcessing() {
        guard isProcessing else { return }
        isCancelling = true
        queueState.cancelPendingWork()
        for task in preparations.values { task.cancel() }
        processingTask?.cancel()
    }

    private func finishWorkIfIdle() {
        guard !isProcessing else { return }
        processorClient.releaseReservations()
        if isCancelling {
            queueState.cancelPendingWork()
            isCancelling = false
        }
    }

    private func startProcessing() {
        guard processingTask == nil else {
            return
        }

        // Keep the job alive through cleanup even if its window closes immediately.
        processingTask = Task { await runQueue() }
    }

    private func runQueue() async {
        defer {
            queueState.finishIfIdle()
            processingTask = nil
            finishWorkIfIdle()
        }

        while !Task.isCancelled {
            guard let batch = queueState.startNextBatch() else {
                break
            }

            do {
                let summary = try await processorClient.processImages(
                    batch.imageURLs,
                    batch.maxDimension
                ) { [weak self] progress in
                    await MainActor.run {
                        self?.queueState.updateActiveBatch(id: batch.id, progress: progress)
                    }
                }

                queueState.finishActiveBatch(id: batch.id, summary: summary)
                if Task.isCancelled {
                    break
                }
            } catch is CancellationError {
                queueState.cancelActiveBatch(id: batch.id)
                break
            } catch {
                queueState.failActiveBatch(id: batch.id, errorDescription: error.localizedDescription)
            }
        }
    }

    private func resolvedMaxDimension() -> Int {
        if let value = parseMaxDimension(from: maxDimensionText) {
            preferencesClient.saveMaxDimension(value)
            return value
        }

        let fallbackValue = AppPreferencesClient.defaultMaxDimension
        maxDimensionText = String(fallbackValue)
        preferencesClient.saveMaxDimension(fallbackValue)
        return fallbackValue
    }

    private func showDropError(_ error: Error) {
        queueState.setFailure("Resize failed: \(error.localizedDescription)")
    }

    private func persistMaxDimensionIfValid(from text: String) {
        guard let value = parseMaxDimension(from: text) else {
            return
        }

        preferencesClient.saveMaxDimension(value)
    }

    private func parseMaxDimension(from text: String) -> Int? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(cleaned), value > 0 else {
            return nil
        }
        return value
    }

    private func resetIfIdle() {
        guard !isProcessing else { return }
        queueState.resetForNewQueueIfIdle()
    }
}

struct SavedSpaceSummary: Equatable {
    let originalSizeText: String
    let finalSizeText: String
    let savingsPercentText: String
    let savingsSizeText: String
}

extension ResizeActivity {
    var logLine: String {
        switch outcome {
        case let .resized(before, after):
            return "[RESIZED]  \(url.path)  \(DataSizeFormatter.string(for: before)) → \(DataSizeFormatter.string(for: after))"
        case let .skipped(_, reason):
            return "[SKIPPED]  \(url.path)  \(reason)"
        case let .failed(_, _, reason):
            return "[FAILED]  \(url.path)  \(reason)"
        }
    }
}

private enum DataSizeFormatter {
    private static let locale = Locale(identifier: "en_US_POSIX")
    private static let bytesPerMegabyte = 1_000_000.0
    private static let bytesPerGigabyte = 1_000_000_000.0
    private static let wholeMegabyteThreshold: Int64 = 200_000_000
    private static let gigabyteThreshold: Int64 = 1_000_000_000

    static func string(for bytes: Int64) -> String {
        let absoluteBytes = abs(bytes)

        if absoluteBytes >= gigabyteThreshold {
            return String(format: "%.2f GB", locale: locale, Double(bytes) / bytesPerGigabyte)
        }

        let megabytes = Double(bytes) / bytesPerMegabyte
        let format = absoluteBytes >= wholeMegabyteThreshold ? "%.0f MB" : "%.2f MB"
        return String(format: format, locale: locale, megabytes)
    }
}

@MainActor
private extension Array where Element == NSItemProvider {
    func loadFileURLs() async throws -> [URL] {
        var urls: [URL] = []
        for provider in self {
            try Task.checkCancellation()
            urls.append(try await provider.loadFileURL())
        }
        return urls
    }
}

@MainActor
private extension NSItemProvider {
    func loadFileURL() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else {
                    continuation.resume(throwing: CocoaError(.fileReadCorruptFile))
                    return
                }

                continuation.resume(returning: url)
            }
        }
    }
}

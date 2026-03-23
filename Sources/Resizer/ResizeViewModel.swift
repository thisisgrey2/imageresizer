import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ImageBatchProcessorClient: Sendable {
    let discoverImageFiles: @Sendable ([URL]) async throws -> [URL]
    let processImages: @Sendable ([URL], Int, @escaping @Sendable (ResizeProgressUpdate) -> Void) async throws -> ResizeSummary

    static let live = ImageBatchProcessorClient(
        discoverImageFiles: { items in
            try await Task.detached(priority: .userInitiated) {
                try ImageBatchProcessor().discoverImageFiles(in: items)
            }.value
        },
        processImages: { imageURLs, maxDimension, progress in
            try await ImageBatchProcessor().process(
                    imageURLs: imageURLs,
                    maxDimension: maxDimension,
                    progress: progress
                )
        }
    )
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
    private var processingTask: Task<Void, Never>?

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
        queueState.statusMessage
    }

    var isProcessing: Bool {
        queueState.isBusy || processingTask != nil
    }

    var isCancelling: Bool {
        queueState.status == .cancelling
    }

    var displayStats: DisplayStats {
        queueState.displayStats
    }

    var outputPolicyDescription: String {
        preferencesClient.outputPolicy.description
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        let supportedProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !supportedProviders.isEmpty else {
            queueState.markDropFailure("Only files and folders from Finder are supported.")
            return false
        }

        let maxDimension = validatedMaxDimension()
        resetQueueIfCompletelyIdle()
        queueState.markLoadingDrop()

        Task { [weak self] in
            guard let self else {
                return
            }

            do {
                let urls = try await supportedProviders.loadFileURLs()
                await self.enqueueDroppedFileURLs(urls, maxDimension: maxDimension)
            } catch {
                self.markDropFailure(error)
            }
        }

        return true
    }

    func enqueueDroppedFileURLs(_ urls: [URL], maxDimension: Int? = nil) async {
        resetQueueIfCompletelyIdle()
        queueState.markScanningDrop(itemCount: urls.count)

        do {
            let imageURLs = try await processorClient.discoverImageFiles(urls)
            guard !imageURLs.isEmpty else {
                queueState.markNoImagesFound()
                return
            }

            queueState.enqueueBatch(
                imageURLs: imageURLs,
                maxDimension: maxDimension ?? validatedMaxDimension()
            )
            startProcessingIfNeeded()
        } catch {
            markDropFailure(error)
        }
    }

    func cancelProcessing() {
        guard let processingTask else {
            return
        }

        queueState.requestCancellation()
        processingTask.cancel()
    }

    private func startProcessingIfNeeded() {
        guard processingTask == nil else {
            return
        }

        processingTask = Task { [weak self] in
            guard let self else {
                return
            }

            await self.processQueue()
        }
    }

    private func processQueue() async {
        defer {
            queueState.finishQueueIfDrained()
            processingTask = nil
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
                    Task { @MainActor [weak self] in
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

    private func validatedMaxDimension() -> Int {
        let cleaned = maxDimensionText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Int(cleaned), value > 0 {
            preferencesClient.saveMaxDimension(value)
            return value
        }

        let fallbackValue = AppPreferencesClient.defaultMaxDimension
        maxDimensionText = String(fallbackValue)
        preferencesClient.saveMaxDimension(fallbackValue)
        return fallbackValue
    }

    private func markDropFailure(_ error: Error) {
        queueState.markDropFailure("Resize failed: \(error.localizedDescription)")
    }

    private func persistMaxDimensionIfValid(from text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(cleaned), value > 0 else {
            return
        }

        preferencesClient.saveMaxDimension(value)
    }

    private func resetQueueIfCompletelyIdle() {
        guard processingTask == nil else {
            return
        }

        queueState.resetForNewQueueIfIdle()
    }
}

private extension Array where Element == NSItemProvider {
    func loadFileURLs() async throws -> [URL] {
        var urls: [URL] = []
        for provider in self {
            urls.append(try await provider.loadFileURL())
        }
        return urls
    }
}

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

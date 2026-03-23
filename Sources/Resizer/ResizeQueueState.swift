import Foundation

struct DisplayStats {
    let queuedImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int
}

struct ResizeQueueBatch: Identifiable, Sendable {
    enum State: Sendable {
        case queued
        case processing(ResizeBatchProgress)
        case completed(ResizeSummary)
        case cancelled(ResizeBatchProgress)
    }

    let id: UUID
    let imageURLs: [URL]
    let maxDimension: Int
    var state: State

    init(
        id: UUID = UUID(),
        imageURLs: [URL],
        maxDimension: Int,
        state: State = .queued
    ) {
        self.id = id
        self.imageURLs = imageURLs
        self.maxDimension = maxDimension
        self.state = state
    }

    var imageCount: Int {
        imageURLs.count
    }
}

struct ResizeBatchProgress: Sendable, Equatable {
    let processedImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int

    static let zero = ResizeBatchProgress(
        processedImages: 0,
        resizedImages: 0,
        skippedImages: 0,
        failedImages: 0
    )

    init(
        processedImages: Int,
        resizedImages: Int,
        skippedImages: Int,
        failedImages: Int
    ) {
        self.processedImages = processedImages
        self.resizedImages = resizedImages
        self.skippedImages = skippedImages
        self.failedImages = failedImages
    }

    init(_ update: ResizeProgressUpdate) {
        self.init(
            processedImages: update.processedImages,
            resizedImages: update.resizedImages,
            skippedImages: update.skippedImages,
            failedImages: update.failedImages
        )
    }
}

struct ResizeQueueState {
    enum Status: Equatable {
        case idle
        case loadingDrop
        case scanningDrop(itemCount: Int)
        case batchQueued(addedCount: Int)
        case noImagesFound
        case processing
        case cancelling
        case cancelled
        case failed(message: String)
        case completed
    }

    private(set) var batches: [ResizeQueueBatch] = []
    private(set) var activeBatchID: UUID?
    private(set) var status: Status = .idle

    var isBusy: Bool {
        activeBatchID != nil || hasQueuedBatches || isDiscovering || isCancelling
    }

    var displayStats: DisplayStats {
        DisplayStats(
            queuedImages: queuedImages,
            resizedImages: resizedImages,
            skippedImages: skippedImages,
            failedImages: failedImages
        )
    }

    var statusMessage: String {
        switch status {
        case .idle:
            return "Ready for images or folders."
        case .loadingDrop:
            return "Loading dropped items..."
        case let .scanningDrop(itemCount):
            return "Scanning \(itemCount) dropped item(s)..."
        case let .batchQueued(addedCount):
            if processedImages == 0 && totalImages == addedCount {
                return "Queued \(addedCount) image(s)."
            }
            return "Added \(addedCount) image(s). \(queuedImages) queued."
        case .noImagesFound:
            return "No images found in the dropped items."
        case .processing:
            return progressLabel
        case .cancelling:
            return "Cancelling... \(processedImages) processed, \(resizedImages) resized, \(skippedImages) skipped, \(failedImages) failed."
        case .cancelled:
            return "Cancelled. \(processedImages) processed, \(resizedImages) resized, \(skippedImages) skipped, \(failedImages) failed."
        case let .failed(message):
            return message
        case .completed:
            return completionLabel
        }
    }

    mutating func resetForNewQueueIfIdle() {
        guard !isBusy else {
            return
        }

        batches.removeAll()
        activeBatchID = nil
        status = .idle
    }

    mutating func markLoadingDrop() {
        status = .loadingDrop
    }

    mutating func markScanningDrop(itemCount: Int) {
        status = .scanningDrop(itemCount: itemCount)
    }

    mutating func markNoImagesFound() {
        status = .noImagesFound
    }

    mutating func markDropFailure(_ message: String) {
        status = .failed(message: message)
    }

    mutating func requestCancellation() {
        batches.removeAll(where: { batch in
            if case .queued = batch.state {
                return true
            }
            return false
        })

        if activeBatchID != nil {
            status = .cancelling
        } else if totalImages > 0 {
            status = .cancelled
        } else {
            status = .idle
        }
    }

    mutating func enqueueBatch(imageURLs: [URL], maxDimension: Int) {
        batches.append(
            ResizeQueueBatch(
                imageURLs: imageURLs,
                maxDimension: maxDimension
            )
        )
        status = .batchQueued(addedCount: imageURLs.count)
    }

    mutating func startNextBatch() -> ResizeQueueBatch? {
        guard activeBatchID == nil else {
            return nil
        }

        guard let batchIndex = batches.firstIndex(where: { batch in
            if case .queued = batch.state {
                return true
            }
            return false
        }) else {
            return nil
        }

        batches[batchIndex].state = .processing(.zero)
        activeBatchID = batches[batchIndex].id
        status = .processing
        return batches[batchIndex]
    }

    mutating func updateActiveBatch(id: UUID, progress: ResizeProgressUpdate) {
        guard activeBatchID == id, let batchIndex = batches.firstIndex(where: { $0.id == id }) else {
            return
        }

        batches[batchIndex].state = .processing(ResizeBatchProgress(progress))
        status = .processing
    }

    mutating func finishActiveBatch(id: UUID, summary: ResizeSummary) {
        guard activeBatchID == id, let batchIndex = batches.firstIndex(where: { $0.id == id }) else {
            return
        }

        batches[batchIndex].state = .completed(summary)
        activeBatchID = nil
        status = hasQueuedBatches ? .processing : .completed
    }

    mutating func failActiveBatch(id: UUID, errorDescription: String) {
        guard activeBatchID == id, let batchIndex = batches.firstIndex(where: { $0.id == id }) else {
            return
        }

        let imageCount = batches[batchIndex].imageCount
        let progress = currentProgress(for: batches[batchIndex])
        let unresolvedImages = max(imageCount - progress.processedImages, 0)
        batches[batchIndex].state = .completed(
            ResizeSummary(
                discoveredImages: imageCount,
                resizedImages: progress.resizedImages,
                skippedImages: progress.skippedImages,
                failedImages: progress.failedImages + unresolvedImages
            )
        )
        activeBatchID = nil
        status = .failed(message: "Batch failed: \(errorDescription)")
    }

    mutating func cancelActiveBatch(id: UUID) {
        guard activeBatchID == id, let batchIndex = batches.firstIndex(where: { $0.id == id }) else {
            return
        }

        batches[batchIndex].state = .cancelled(currentProgress(for: batches[batchIndex]))
        activeBatchID = nil
        status = totalImages > 0 ? .cancelled : .idle
    }

    mutating func finishQueueIfDrained() {
        guard !isBusy else {
            return
        }

        if case .cancelled = status {
            return
        }

        status = totalImages > 0 ? .completed : .idle
    }

    var totalImages: Int {
        batches.reduce(0) { $0 + $1.imageCount }
    }

    var processedImages: Int {
        batches.reduce(0) { total, batch in
            total + processedCount(for: batch)
        }
    }

    var resizedImages: Int {
        batches.reduce(0) { total, batch in
            total + resizedCount(for: batch)
        }
    }

    var skippedImages: Int {
        batches.reduce(0) { total, batch in
            total + skippedCount(for: batch)
        }
    }

    var failedImages: Int {
        batches.reduce(0) { total, batch in
            total + failedCount(for: batch)
        }
    }

    var queuedImages: Int {
        if case .cancelled = status {
            return 0
        }
        return max(totalImages - processedImages, 0)
    }

    private var hasQueuedBatches: Bool {
        batches.contains { batch in
            if case .queued = batch.state {
                return true
            }
            return false
        }
    }

    private var isDiscovering: Bool {
        switch status {
        case .loadingDrop, .scanningDrop:
            return true
        default:
            return false
        }
    }

    private var isCancelling: Bool {
        if case .cancelling = status {
            return true
        }
        return false
    }

    private var progressLabel: String {
        "\(processedImages) of \(totalImages) processed. Resized \(resizedImages), skipped \(skippedImages), failed \(failedImages)."
    }

    private var completionLabel: String {
        "Finished. \(processedImages) processed, \(resizedImages) resized, \(skippedImages) skipped, \(failedImages) failed."
    }

    private func processedCount(for batch: ResizeQueueBatch) -> Int {
        switch batch.state {
        case .queued:
            return 0
        case let .processing(progress):
            return progress.processedImages
        case let .completed(summary):
            return summary.discoveredImages
        case let .cancelled(progress):
            return progress.processedImages
        }
    }

    private func resizedCount(for batch: ResizeQueueBatch) -> Int {
        switch batch.state {
        case .queued:
            return 0
        case let .processing(progress):
            return progress.resizedImages
        case let .completed(summary):
            return summary.resizedImages
        case let .cancelled(progress):
            return progress.resizedImages
        }
    }

    private func skippedCount(for batch: ResizeQueueBatch) -> Int {
        switch batch.state {
        case .queued:
            return 0
        case let .processing(progress):
            return progress.skippedImages
        case let .completed(summary):
            return summary.skippedImages
        case let .cancelled(progress):
            return progress.skippedImages
        }
    }

    private func failedCount(for batch: ResizeQueueBatch) -> Int {
        switch batch.state {
        case .queued:
            return 0
        case let .processing(progress):
            return progress.failedImages
        case let .completed(summary):
            return summary.failedImages
        case let .cancelled(progress):
            return progress.failedImages
        }
    }

    private func currentProgress(for batch: ResizeQueueBatch) -> ResizeBatchProgress {
        switch batch.state {
        case .queued:
            return .zero
        case let .processing(progress):
            return progress
        case let .completed(summary):
            return ResizeBatchProgress(
                processedImages: summary.discoveredImages,
                resizedImages: summary.resizedImages,
                skippedImages: summary.skippedImages,
                failedImages: summary.failedImages
            )
        case let .cancelled(progress):
            return progress
        }
    }
}

import Foundation

struct DisplayStats {
    let queuedImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int
    let originalTotalBytes: Int64
    let finalTotalBytes: Int64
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

    var isQueued: Bool {
        if case .queued = state {
            return true
        }
        return false
    }

    var progress: ResizeBatchProgress {
        switch state {
        case .queued:
            return .zero
        case let .processing(progress):
            return progress
        case let .completed(summary):
            return ResizeBatchProgress(summary)
        case let .cancelled(progress):
            return progress
        }
    }
}

struct ResizeBatchProgress: Sendable, Equatable {
    let processedImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int
    let originalTotalBytes: Int64
    let finalTotalBytes: Int64

    static let zero = ResizeBatchProgress(
        processedImages: 0,
        resizedImages: 0,
        skippedImages: 0,
        failedImages: 0,
        originalTotalBytes: 0,
        finalTotalBytes: 0
    )

    init(
        processedImages: Int,
        resizedImages: Int,
        skippedImages: Int,
        failedImages: Int,
        originalTotalBytes: Int64,
        finalTotalBytes: Int64
    ) {
        self.processedImages = processedImages
        self.resizedImages = resizedImages
        self.skippedImages = skippedImages
        self.failedImages = failedImages
        self.originalTotalBytes = originalTotalBytes
        self.finalTotalBytes = finalTotalBytes
    }

    init(_ update: ResizeProgressUpdate) {
        self.init(
            processedImages: update.processedImages,
            resizedImages: update.resizedImages,
            skippedImages: update.skippedImages,
            failedImages: update.failedImages,
            originalTotalBytes: update.originalTotalBytes,
            finalTotalBytes: update.finalTotalBytes
        )
    }

    init(_ summary: ResizeSummary) {
        self.init(
            processedImages: summary.discoveredImages,
            resizedImages: summary.resizedImages,
            skippedImages: summary.skippedImages,
            failedImages: summary.failedImages,
            originalTotalBytes: summary.originalTotalBytes,
            finalTotalBytes: summary.finalTotalBytes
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

    private(set) var activityLog: [ResizeActivity] = []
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
            failedImages: failedImages,
            originalTotalBytes: originalTotalBytes,
            finalTotalBytes: finalTotalBytes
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

        activityLog.removeAll()
        batches.removeAll()
        activeBatchID = nil
        status = .idle
    }

    mutating func beginDropLoad() {
        status = .loadingDrop
    }

    mutating func beginDropScan(itemCount: Int) {
        status = .scanningDrop(itemCount: itemCount)
    }

    mutating func showNoImagesFound() {
        status = .noImagesFound
    }

    mutating func setFailure(_ message: String) {
        status = .failed(message: message)
    }

    mutating func cancelPendingWork() {
        batches.removeAll(where: \.isQueued)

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

        guard let batchIndex = batches.firstIndex(where: \.isQueued) else {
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

        if let activity = progress.activity { activityLog.append(activity) }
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
        let progress = batches[batchIndex].progress
        let unresolvedImages = max(imageCount - progress.processedImages, 0)
        batches[batchIndex].state = .completed(
            ResizeSummary(
                discoveredImages: imageCount,
                resizedImages: progress.resizedImages,
                skippedImages: progress.skippedImages,
                failedImages: progress.failedImages + unresolvedImages,
                originalTotalBytes: progress.originalTotalBytes,
                finalTotalBytes: progress.finalTotalBytes
            )
        )
        activeBatchID = nil
        status = .failed(message: "Batch failed: \(errorDescription)")
    }

    mutating func cancelActiveBatch(id: UUID) {
        guard activeBatchID == id, let batchIndex = batches.firstIndex(where: { $0.id == id }) else {
            return
        }

        batches[batchIndex].state = .cancelled(batches[batchIndex].progress)
        activeBatchID = nil
        status = totalImages > 0 ? .cancelled : .idle
    }

    mutating func finishIfIdle() {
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
        batches.reduce(0) { $0 + $1.progress.processedImages }
    }

    var resizedImages: Int {
        batches.reduce(0) { $0 + $1.progress.resizedImages }
    }

    var skippedImages: Int {
        batches.reduce(0) { $0 + $1.progress.skippedImages }
    }

    var failedImages: Int {
        batches.reduce(0) { $0 + $1.progress.failedImages }
    }

    var originalTotalBytes: Int64 {
        batches.reduce(0) { $0 + $1.progress.originalTotalBytes }
    }

    var finalTotalBytes: Int64 {
        batches.reduce(0) { $0 + $1.progress.finalTotalBytes }
    }

    var queuedImages: Int {
        if case .cancelled = status {
            return 0
        }
        return max(totalImages - processedImages, 0)
    }

    private var hasQueuedBatches: Bool {
        batches.contains(where: \.isQueued)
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
        status == .cancelling
    }

    private var progressLabel: String {
        "\(processedImages) of \(totalImages) processed. Resized \(resizedImages), skipped \(skippedImages), failed \(failedImages)."
    }

    private var completionLabel: String {
        "Finished. \(processedImages) processed, \(resizedImages) resized, \(skippedImages) skipped, \(failedImages) failed."
    }
}

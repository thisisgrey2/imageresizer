import Foundation
import ImageIO

struct ResizeSummary: Sendable {
    let discoveredImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int
    let originalTotalBytes: Int64
    let finalTotalBytes: Int64
}

struct ResizeActivity: Sendable, Identifiable {
    let id = UUID()
    let url: URL
    let outcome: ResizeOutcome
}

struct ResizeProgressUpdate: Sendable {
    var activity: ResizeActivity? = nil
    let processedImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int
    let originalTotalBytes: Int64
    let finalTotalBytes: Int64
}

struct ImageBatchProcessor: Sendable {
    private static let systemWritableTypeIdentifiers: Set<String> = {
        let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return Set(identifiers)
    }()

    private static let defaultMaximumConcurrentJobs = max(
        1,
        min(ProcessInfo.processInfo.activeProcessorCount, 4)
    )

    private let writableTypeIdentifiers: Set<String>
    private let maximumConcurrentJobs: Int
    private let resizeOperation: @Sendable (URL, Int) async throws -> ResizeOutcome

    init(
        writableTypeIdentifiers: Set<String> = Self.systemWritableTypeIdentifiers,
        maximumConcurrentJobs: Int = Self.defaultMaximumConcurrentJobs,
        resizeOperation: (@Sendable (URL, Int) async throws -> ResizeOutcome)? = nil
    ) {
        self.writableTypeIdentifiers = writableTypeIdentifiers
        self.maximumConcurrentJobs = max(1, maximumConcurrentJobs)
        self.resizeOperation = resizeOperation ?? { url, maxDimension in
            try Self.liveResizeImageIfNeeded(
                at: url,
                maxDimension: maxDimension,
                writableTypeIdentifiers: writableTypeIdentifiers
            )
        }
    }

    func process(
        items: [URL],
        maxDimension: Int,
        progress: (@Sendable (ResizeProgressUpdate) async -> Void)? = nil
    ) async throws -> ResizeSummary {
        let imageURLs = try discoverImageFiles(in: items)
        return try await process(
            imageURLs: imageURLs,
            maxDimension: maxDimension,
            progress: progress
        )
    }

    func process(
        imageURLs: [URL],
        maxDimension: Int,
        progress: (@Sendable (ResizeProgressUpdate) async -> Void)? = nil
    ) async throws -> ResizeSummary {
        guard maxDimension > 0 else {
            throw ResizeError.invalidMaxDimension
        }

        guard !imageURLs.isEmpty else {
            await progress?(
                ResizeProgressUpdate(
                    processedImages: 0,
                    resizedImages: 0,
                    skippedImages: 0,
                    failedImages: 0,
                    originalTotalBytes: 0,
                    finalTotalBytes: 0
                )
            )
            return ResizeSummary(
                discoveredImages: 0,
                resizedImages: 0,
                skippedImages: 0,
                failedImages: 0,
                originalTotalBytes: 0,
                finalTotalBytes: 0
            )
        }

        let progressTracker = ResizeProgressTracker(totalImages: imageURLs.count)
        await progress?(
            ResizeProgressUpdate(
                processedImages: 0,
                resizedImages: 0,
                skippedImages: 0,
                failedImages: 0,
                originalTotalBytes: 0,
                finalTotalBytes: 0
            )
        )

        let concurrencyLimit = min(maximumConcurrentJobs, imageURLs.count)
        var nextIndex = 0

        await withTaskGroup(of: ResizeActivity?.self) { group in
            for _ in 0..<concurrencyLimit {
                guard nextIndex < imageURLs.count else {
                    break
                }

                let url = imageURLs[nextIndex]
                nextIndex += 1
                addResizeTask(
                    to: &group,
                    url: url,
                    maxDimension: maxDimension
                )
            }

            while let activity = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                }

                guard let activity else { continue }
                let update = await progressTracker.record(activity)
                await progress?(update)

                if !Task.isCancelled, nextIndex < imageURLs.count {
                    let url = imageURLs[nextIndex]
                    nextIndex += 1
                    addResizeTask(
                        to: &group,
                        url: url,
                        maxDimension: maxDimension
                    )
                }
            }
        }

        if Task.isCancelled {
            throw CancellationError()
        }

        return await progressTracker.summary()
    }

    func discoverImageFiles(in items: [URL]) throws -> [URL] {
        let fileManager = FileManager.default
        var uniqueURLs = Set<URL>()

        for item in items {
            try Task.checkCancellation()
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: item.path, isDirectory: &isDirectory) else {
                continue
            }

            if isDirectory.boolValue {
                let enumerator = fileManager.enumerator(
                    at: item,
                    includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isPackageKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                )

                while let child = enumerator?.nextObject() as? URL {
                    try Task.checkCancellation()
                    let values = try child.resourceValues(forKeys: [.isRegularFileKey])
                    guard values.isRegularFile == true, Self.isImageFile(child) else {
                        continue
                    }
                    uniqueURLs.insert(child.standardizedFileURL)
                }
            } else if Self.isImageFile(item) {
                uniqueURLs.insert(item.standardizedFileURL)
            }
        }

        return uniqueURLs.sorted { $0.path < $1.path }
    }

    private func addResizeTask(
        to group: inout TaskGroup<ResizeActivity?>,
        url: URL,
        maxDimension: Int
    ) {
        let resizeOperation = self.resizeOperation
        group.addTask {
            do {
                let outcome = try await resizeOperation(url, maxDimension)
                return ResizeActivity(url: url, outcome: outcome)
            } catch is CancellationError {
                return nil
            } catch let error as ResizeError {
                return ResizeActivity(url: url, outcome: .failed(originalBytes: error.originalBytes, reason: error.localizedDescription))
            } catch {
                let originalBytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
                return ResizeActivity(url: url, outcome: .failed(originalBytes: originalBytes, reason: error.localizedDescription))
            }
        }
    }

    private static func isImageFile(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return false
        }

        return CGImageSourceGetCount(source) > 0
    }

    static func scheduled(job: UUID) -> Self {
        let operation = Self().resizeOperation
        return Self(maximumConcurrentJobs: 1) { url, dimension in
            try await ResizeScheduler.shared.run(job: job) {
                try await operation(url, dimension)
            }
        }
    }

    private static func liveResizeImageIfNeeded(
        at url: URL,
        maxDimension: Int,
        writableTypeIdentifiers: Set<String>
    ) throws -> ResizeOutcome {
        let originalBytes = fileSize(at: url)

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ResizeError.unreadableImage(originalBytes: originalBytes)
        }

        guard CGImageSourceGetCount(source) == 1 else {
            throw ResizeError.multiframeImageUnsupported(originalBytes: originalBytes)
        }

        guard let sourceType = CGImageSourceGetType(source) else {
            throw ResizeError.unsupportedFormat(originalBytes: originalBytes)
        }

        guard writableTypeIdentifiers.contains(sourceType as String) else {
            return .skipped(originalBytes: originalBytes, reason: "This format cannot be written.")
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard
            let width = properties?[kCGImagePropertyPixelWidth] as? CGFloat,
            let height = properties?[kCGImagePropertyPixelHeight] as? CGFloat
        else {
            throw ResizeError.missingDimensions(originalBytes: originalBytes)
        }

        let currentMaxSide = max(width, height)
        guard currentMaxSide > CGFloat(maxDimension) else {
            return .skipped(originalBytes: originalBytes, reason: "Already within the \(maxDimension) px limit.")
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension
        ]

        guard let resizedImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            throw ResizeError.thumbnailCreationFailed(originalBytes: originalBytes)
        }

        let destinationURL = temporaryReplacementURL(for: url)
        let destinationProperties = sanitizedDestinationProperties(from: properties)

        guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, sourceType, 1, nil) else {
            throw ResizeError.destinationCreationFailed(originalBytes: originalBytes)
        }

        CGImageDestinationAddImage(destination, resizedImage, destinationProperties)

        guard CGImageDestinationFinalize(destination) else {
            throw ResizeError.destinationFinalizeFailed(originalBytes: originalBytes)
        }

        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: destinationURL)
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
            throw error
        }

        return .resized(
            originalBytes: originalBytes,
            finalBytes: fileSize(at: url)
        )
    }

    private static func sanitizedDestinationProperties(from properties: [CFString: Any]?) -> CFDictionary? {
        guard let properties else {
            return nil
        }

        let destinationProperties = NSMutableDictionary(dictionary: properties)
        destinationProperties.removeObject(forKey: kCGImagePropertyPixelWidth)
        destinationProperties.removeObject(forKey: kCGImagePropertyPixelHeight)
        destinationProperties.removeObject(forKey: kCGImagePropertyFileSize)
        destinationProperties[kCGImagePropertyOrientation] = 1
        return destinationProperties
    }

    private static func temporaryReplacementURL(for originalURL: URL) -> URL {
        let ext = originalURL.pathExtension
        let temporaryName = ".image-resizer-\(UUID().uuidString)"
        return originalURL.deletingLastPathComponent()
            .appendingPathComponent(temporaryName)
            .appendingPathExtension(ext)
    }

    private static func fileSize(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .totalFileSizeKey])
        if let fileSize = values?.fileSize {
            return Int64(fileSize)
        }
        if let totalFileSize = values?.totalFileSize {
            return Int64(totalFileSize)
        }
        return 0
    }
}

enum ResizeOutcome: Sendable {
    case resized(originalBytes: Int64, finalBytes: Int64)
    case skipped(originalBytes: Int64, reason: String = "Image unchanged.")
    case failed(originalBytes: Int64, finalBytes: Int64, reason: String = "Could not resize image.")

    var originalBytes: Int64 {
        switch self {
        case let .resized(originalBytes, _):
            return originalBytes
        case let .skipped(originalBytes, _):
            return originalBytes
        case let .failed(originalBytes, _, _):
            return originalBytes
        }
    }

    var finalBytes: Int64 {
        switch self {
        case let .resized(_, finalBytes):
            return finalBytes
        case let .skipped(originalBytes, _):
            return originalBytes
        case let .failed(_, finalBytes, _):
            return finalBytes
        }
    }

    static func failed(originalBytes: Int64, reason: String = "Could not resize image.") -> ResizeOutcome {
        .failed(originalBytes: originalBytes, finalBytes: originalBytes, reason: reason)
    }
}

private actor ResizeProgressTracker {
    private let totalImages: Int
    private var processedImages = 0
    private var resizedImages = 0
    private var skippedImages = 0
    private var failedImages = 0
    private var originalTotalBytes: Int64 = 0
    private var finalTotalBytes: Int64 = 0

    init(totalImages: Int) {
        self.totalImages = totalImages
    }

    func record(_ activity: ResizeActivity) -> ResizeProgressUpdate {
        let outcome = activity.outcome
        processedImages += 1
        originalTotalBytes += outcome.originalBytes
        finalTotalBytes += outcome.finalBytes

        switch outcome {
        case .resized:
            resizedImages += 1
        case .skipped:
            skippedImages += 1
        case .failed:
            failedImages += 1
        }

        return ResizeProgressUpdate(
            activity: activity,
            processedImages: processedImages,
            resizedImages: resizedImages,
            skippedImages: skippedImages,
            failedImages: failedImages,
            originalTotalBytes: originalTotalBytes,
            finalTotalBytes: finalTotalBytes
        )
    }

    func summary() -> ResizeSummary {
        ResizeSummary(
            discoveredImages: totalImages,
            resizedImages: resizedImages,
            skippedImages: skippedImages,
            failedImages: failedImages,
            originalTotalBytes: originalTotalBytes,
            finalTotalBytes: finalTotalBytes
        )
    }
}

private enum ResizeError: LocalizedError {
    case invalidMaxDimension
    case unreadableImage(originalBytes: Int64)
    case unsupportedFormat(originalBytes: Int64)
    case multiframeImageUnsupported(originalBytes: Int64)
    case missingDimensions(originalBytes: Int64)
    case thumbnailCreationFailed(originalBytes: Int64)
    case destinationCreationFailed(originalBytes: Int64)
    case destinationFinalizeFailed(originalBytes: Int64)

    var originalBytes: Int64 {
        switch self {
        case .invalidMaxDimension:
            return 0
        case let .unreadableImage(originalBytes),
            let .unsupportedFormat(originalBytes),
            let .multiframeImageUnsupported(originalBytes),
            let .missingDimensions(originalBytes),
            let .thumbnailCreationFailed(originalBytes),
            let .destinationCreationFailed(originalBytes),
            let .destinationFinalizeFailed(originalBytes):
            return originalBytes
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidMaxDimension:
            return "The maximum dimension must be greater than zero."
        case .unreadableImage:
            return "The image could not be opened."
        case .unsupportedFormat:
            return "The image format is not supported for writing."
        case .multiframeImageUnsupported:
            return "Animated or multi-frame images are not currently supported."
        case .missingDimensions:
            return "The image dimensions could not be determined."
        case .thumbnailCreationFailed:
            return "The resized image could not be generated."
        case .destinationCreationFailed:
            return "The output file could not be created."
        case .destinationFinalizeFailed:
            return "The resized file could not be finalized."
        }
    }
}

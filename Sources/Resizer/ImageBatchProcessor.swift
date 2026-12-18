import Foundation
import ImageIO

struct ResizeSummary: Sendable {
    let discoveredImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int
}

struct ResizeProgressUpdate: Sendable {
    let processedImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int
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
        progress: (@Sendable (ResizeProgressUpdate) -> Void)? = nil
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
        progress: (@Sendable (ResizeProgressUpdate) -> Void)? = nil
    ) async throws -> ResizeSummary {
        guard maxDimension > 0 else {
            throw ResizeError.invalidMaxDimension
        }

        guard !imageURLs.isEmpty else {
            progress?(
                ResizeProgressUpdate(
                    processedImages: 0,
                    resizedImages: 0,
                    skippedImages: 0,
                    failedImages: 0
                )
            )
            return ResizeSummary(
                discoveredImages: 0,
                resizedImages: 0,
                skippedImages: 0,
                failedImages: 0
            )
        }

        let progressTracker = ResizeProgressTracker(totalImages: imageURLs.count)
        progress?(
            ResizeProgressUpdate(
                processedImages: 0,
                resizedImages: 0,
                skippedImages: 0,
                failedImages: 0
            )
        )

        let concurrencyLimit = min(maximumConcurrentJobs, imageURLs.count)
        var nextIndex = 0

        await withTaskGroup(of: ResizeOutcome?.self) { group in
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

            while let outcome = await group.next() {
                if Task.isCancelled {
                    group.cancelAll()
                }

                guard let outcome else { continue }
                let update = await progressTracker.record(outcome)
                progress?(update)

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
        to group: inout TaskGroup<ResizeOutcome?>,
        url: URL,
        maxDimension: Int
    ) {
        let resizeOperation = self.resizeOperation
        group.addTask {
            do {
                return try await resizeOperation(url, maxDimension)
            } catch is CancellationError {
                return nil
            } catch {
                return .failed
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
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ResizeError.unreadableImage
        }

        guard CGImageSourceGetCount(source) == 1 else {
            throw ResizeError.multiframeImageUnsupported
        }

        guard let sourceType = CGImageSourceGetType(source) else {
            throw ResizeError.unsupportedFormat
        }

        guard writableTypeIdentifiers.contains(sourceType as String) else {
            return .skipped
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard
            let width = properties?[kCGImagePropertyPixelWidth] as? CGFloat,
            let height = properties?[kCGImagePropertyPixelHeight] as? CGFloat
        else {
            throw ResizeError.missingDimensions
        }

        let currentMaxSide = max(width, height)
        guard currentMaxSide > CGFloat(maxDimension) else {
            return .skipped
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension
        ]

        guard let resizedImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            throw ResizeError.thumbnailCreationFailed
        }

        let destinationURL = temporaryReplacementURL(for: url)
        let destinationProperties = sanitizedDestinationProperties(from: properties)

        guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, sourceType, 1, nil) else {
            throw ResizeError.destinationCreationFailed
        }

        CGImageDestinationAddImage(destination, resizedImage, destinationProperties)

        guard CGImageDestinationFinalize(destination) else {
            throw ResizeError.destinationFinalizeFailed
        }

        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: destinationURL)
        } catch {
            try? FileManager.default.removeItem(at: destinationURL)
            throw error
        }

        return .resized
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
}

enum ResizeOutcome: Sendable {
    case resized
    case skipped
    case failed
}

private actor ResizeProgressTracker {
    private let totalImages: Int
    private var processedImages = 0
    private var resizedImages = 0
    private var skippedImages = 0
    private var failedImages = 0

    init(totalImages: Int) {
        self.totalImages = totalImages
    }

    func record(_ outcome: ResizeOutcome) -> ResizeProgressUpdate {
        processedImages += 1

        switch outcome {
        case .resized:
            resizedImages += 1
        case .skipped:
            skippedImages += 1
        case .failed:
            failedImages += 1
        }

        return ResizeProgressUpdate(
            processedImages: processedImages,
            resizedImages: resizedImages,
            skippedImages: skippedImages,
            failedImages: failedImages
        )
    }

    func summary() -> ResizeSummary {
        ResizeSummary(
            discoveredImages: totalImages,
            resizedImages: resizedImages,
            skippedImages: skippedImages,
            failedImages: failedImages
        )
    }
}

private enum ResizeError: LocalizedError {
    case invalidMaxDimension
    case unreadableImage
    case unsupportedFormat
    case multiframeImageUnsupported
    case missingDimensions
    case thumbnailCreationFailed
    case destinationCreationFailed
    case destinationFinalizeFailed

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

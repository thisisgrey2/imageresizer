import Foundation
import ImageIO

struct ResizeSummary: Sendable {
    let discoveredImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int

    func statusMessage() -> String {
        let processedImages = resizedImages + skippedImages + failedImages
        return "Finished. \(processedImages) processed, \(resizedImages) resized, \(skippedImages) skipped, \(failedImages) failed."
    }
}

struct ResizeProgressUpdate: Sendable {
    let processedImages: Int
    let resizedImages: Int
    let skippedImages: Int
    let failedImages: Int
}

struct ImageBatchProcessor: Sendable {
    func process(
        items: [URL],
        maxDimension: Int,
        progress: (@Sendable (ResizeProgressUpdate) -> Void)? = nil
    ) throws -> ResizeSummary {
        let imageURLs = try discoverImageFiles(in: items)
        return try process(imageURLs: imageURLs, maxDimension: maxDimension, progress: progress)
    }

    func process(
        imageURLs: [URL],
        maxDimension: Int,
        progress: (@Sendable (ResizeProgressUpdate) -> Void)? = nil
    ) throws -> ResizeSummary {
        var resized = 0
        var skipped = 0
        var failed = 0

        progress?(
            ResizeProgressUpdate(
                processedImages: 0,
                resizedImages: 0,
                skippedImages: 0,
                failedImages: 0
            )
        )

        for (index, url) in imageURLs.enumerated() {
            let processed = index + 1
            do {
                switch try resizeImageIfNeeded(at: url, maxDimension: maxDimension) {
                case .resized:
                    resized += 1
                    progress?(
                        ResizeProgressUpdate(
                            processedImages: processed,
                            resizedImages: resized,
                            skippedImages: skipped,
                            failedImages: failed
                        )
                    )
                case .skipped:
                    skipped += 1
                    progress?(
                        ResizeProgressUpdate(
                            processedImages: processed,
                            resizedImages: resized,
                            skippedImages: skipped,
                            failedImages: failed
                        )
                    )
                }
            } catch {
                failed += 1
                progress?(
                    ResizeProgressUpdate(
                        processedImages: processed,
                        resizedImages: resized,
                        skippedImages: skipped,
                        failedImages: failed
                    )
                )
            }
        }

        return ResizeSummary(
            discoveredImages: imageURLs.count,
            resizedImages: resized,
            skippedImages: skipped,
            failedImages: failed
        )
    }

    func discoverImageFiles(in items: [URL]) throws -> [URL] {
        let fileManager = FileManager.default
        var uniqueURLs = Set<URL>()

        for item in items {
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

    private static func isImageFile(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return false
        }

        return CGImageSourceGetCount(source) > 0
    }

    private func resizeImageIfNeeded(at url: URL, maxDimension: Int) throws -> ResizeOutcome {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ResizeError.unreadableImage
        }

        guard let sourceType = CGImageSourceGetType(source) else {
            throw ResizeError.unsupportedFormat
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
        let metadata = NSMutableDictionary(dictionary: properties ?? [:])
        metadata[kCGImagePropertyOrientation] = 1

        guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, sourceType, 1, nil) else {
            throw ResizeError.destinationCreationFailed
        }

        CGImageDestinationAddImage(destination, resizedImage, metadata)

        guard CGImageDestinationFinalize(destination) else {
            throw ResizeError.destinationFinalizeFailed
        }

        _ = try FileManager.default.replaceItemAt(url, withItemAt: destinationURL)
        return .resized
    }

    private func temporaryReplacementURL(for originalURL: URL) -> URL {
        let fileName = originalURL.deletingPathExtension().lastPathComponent
        let ext = originalURL.pathExtension
        return originalURL.deletingLastPathComponent()
            .appendingPathComponent("\(fileName)-resizer-\(UUID().uuidString)")
            .appendingPathExtension(ext)
    }
}

private enum ResizeOutcome: Sendable {
    case resized
    case skipped
}

private enum ResizeError: LocalizedError {
    case unreadableImage
    case unsupportedFormat
    case missingDimensions
    case thumbnailCreationFailed
    case destinationCreationFailed
    case destinationFinalizeFailed

    var errorDescription: String? {
        switch self {
        case .unreadableImage:
            return "The image could not be opened."
        case .unsupportedFormat:
            return "The image format is not supported for writing."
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

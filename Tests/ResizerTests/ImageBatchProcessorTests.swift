import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ImageResizer

struct ImageBatchProcessorTests {
    @Test
    func resizesLargePNGInPlace() async throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let imageURL = tempDirectory.appendingPathComponent("sample.png")
        try Self.writePNG(width: 4000, height: 2000, to: imageURL)

        let summary = try await ImageBatchProcessor().process(items: [imageURL], maxDimension: 2400)

        #expect(summary.discoveredImages == 1)
        #expect(summary.resizedImages == 1)
        #expect(summary.skippedImages == 0)
        #expect(summary.failedImages == 0)
        #expect(summary.originalTotalBytes > summary.finalTotalBytes)

        let source = try #require(CGImageSourceCreateWithURL(imageURL as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)
        let type = try #require(CGImageSourceGetType(source))

        #expect(width == 2400)
        #expect(height == 1200)
        #expect(type as String == UTType.png.identifier)
    }

    @Test
    func skipsImagesAlreadyWithinLimit() async throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let imageURL = tempDirectory.appendingPathComponent("small.png")
        try Self.writePNG(width: 1200, height: 800, to: imageURL)

        let summary = try await ImageBatchProcessor().process(items: [imageURL], maxDimension: 2400)

        #expect(summary.discoveredImages == 1)
        #expect(summary.resizedImages == 0)
        #expect(summary.skippedImages == 1)
        #expect(summary.failedImages == 0)
        #expect(summary.originalTotalBytes == summary.finalTotalBytes)
    }

    @Test
    func preservesJPEGFormatWhenResizing() async throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let imageURL = tempDirectory.appendingPathComponent("sample.jpg")
        try Self.writeJPEG(width: 4000, height: 1000, to: imageURL)

        let summary = try await ImageBatchProcessor().process(items: [imageURL], maxDimension: 2000)

        #expect(summary.discoveredImages == 1)
        #expect(summary.resizedImages == 1)
        #expect(summary.skippedImages == 0)
        #expect(summary.failedImages == 0)
        #expect(summary.originalTotalBytes > summary.finalTotalBytes)

        let source = try #require(CGImageSourceCreateWithURL(imageURL as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)
        let type = try #require(CGImageSourceGetType(source))

        #expect(width == 2000)
        #expect(height == 500)
        #expect(type as String == UTType.jpeg.identifier)
    }

    @Test
    func failsAnimatedGIFsInsteadOfFlatteningThem() async throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let imageURL = tempDirectory.appendingPathComponent("animated.gif")
        try Self.writeAnimatedGIF(width: 3200, height: 1600, to: imageURL)

        let summary = try await ImageBatchProcessor().process(items: [imageURL], maxDimension: 2400)

        #expect(summary.discoveredImages == 1)
        #expect(summary.resizedImages == 0)
        #expect(summary.skippedImages == 0)
        #expect(summary.failedImages == 1)
        #expect(summary.originalTotalBytes == summary.finalTotalBytes)

        let source = try #require(CGImageSourceCreateWithURL(imageURL as CFURL, nil))
        let type = try #require(CGImageSourceGetType(source))

        #expect(CGImageSourceGetCount(source) == 2)
        #expect(type as String == UTType.gif.identifier)
    }

    @Test
    func resizesImageWithNearLimitFilename() async throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let longBaseName = String(repeating: "a", count: 240)
        let imageURL = tempDirectory.appendingPathComponent(longBaseName).appendingPathExtension("png")
        try Self.writePNG(width: 3200, height: 1600, to: imageURL)

        let summary = try await ImageBatchProcessor().process(items: [imageURL], maxDimension: 1600)

        #expect(summary.discoveredImages == 1)
        #expect(summary.resizedImages == 1)
        #expect(summary.skippedImages == 0)
        #expect(summary.failedImages == 0)
        #expect(summary.originalTotalBytes > summary.finalTotalBytes)

        let source = try #require(CGImageSourceCreateWithURL(imageURL as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)

        #expect(width == 1600)
        #expect(height == 800)
        #expect(FileManager.default.fileExists(atPath: imageURL.path))
    }

    @Test
    func skipsReadableButUnwritableFormatsInsteadOfFailing() async throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let imageURL = tempDirectory.appendingPathComponent("sample.png")
        try Self.writePNG(width: 3200, height: 1600, to: imageURL)

        let summary = try await ImageBatchProcessor(writableTypeIdentifiers: []).process(
            items: [imageURL],
            maxDimension: 1600
        )

        #expect(summary.discoveredImages == 1)
        #expect(summary.resizedImages == 0)
        #expect(summary.skippedImages == 1)
        #expect(summary.failedImages == 0)
        #expect(summary.originalTotalBytes == summary.finalTotalBytes)

        let source = try #require(CGImageSourceCreateWithURL(imageURL as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)

        #expect(width == 3200)
        #expect(height == 1600)
    }

    @Test
    func respectsMaximumConcurrentJobsAndReportsMonotonicProgress() async throws {
        let concurrencyTracker = ConcurrencyTracker()
        let progressRecorder = ProgressRecorder()
        let urls = (0..<6).map { index in
            URL(fileURLWithPath: "/tmp/concurrency-\(index).png")
        }

        let processor = ImageBatchProcessor(
            maximumConcurrentJobs: 2,
            resizeOperation: { _, _ in
                await concurrencyTracker.begin()
                try await Task.sleep(nanoseconds: 40_000_000)
                await concurrencyTracker.end()
                return .resized(originalBytes: 5_000_000, finalBytes: 3_000_000)
            }
        )

        let summary = try await processor.process(
            imageURLs: urls,
            maxDimension: 2400,
            progress: { update in
                progressRecorder.record(update)
            }
        )

        #expect(summary.discoveredImages == 6)
        #expect(summary.resizedImages == 6)
        #expect(summary.skippedImages == 0)
        #expect(summary.failedImages == 0)
        #expect(summary.originalTotalBytes == 30_000_000)
        #expect(summary.finalTotalBytes == 18_000_000)
        #expect(await concurrencyTracker.maximumObserved <= 2)

        let updates = progressRecorder.updates()
        #expect(updates.count == 7)
        #expect(updates.first?.processedImages == 0)
        #expect(updates.last?.processedImages == 6)
        #expect(updates.last?.resizedImages == 6)
        #expect(updates.last?.originalTotalBytes == 30_000_000)
        #expect(updates.last?.finalTotalBytes == 18_000_000)
        #expect(updates.map(\.processedImages) == [0, 1, 2, 3, 4, 5, 6])
    }

    @Test
    func reservesOverlappingFoldersAndAliasesUntilRelease() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("inputs")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let image = folder.appendingPathComponent("large.png")
        let link = root.appendingPathComponent("alias.png")
        let hardLink = root.appendingPathComponent("hard.png")
        try Self.writePNG(width: 600, height: 300, to: image)
        try files.createSymbolicLink(at: link, withDestinationURL: image)
        try files.linkItem(at: image, to: hardLink)
        let reservations = ResizeReservations()
        let owner = UUID()
        #expect(try reservations.discover([folder], job: owner).count == 1)
        for item in [root, folder, image, link, hardLink] {
            #expect(throws: ResizeConflict.self) {
                try reservations.discover([item], job: UUID())
            }
        }
        reservations.release(job: owner)
        #expect(try reservations.discover([image], job: UUID()).count == 1)
    }

    @Test
    @MainActor
    func liveWindowsResizeMixedSizesIndependently() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let windows = (0..<5).map { _ in ResizeViewModel() }
        for index in windows.indices {
            let folder = root.appendingPathComponent(String(index))
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try Self.writePNG(width: 1400, height: 800, to: folder.appendingPathComponent("large.png"))
            try Self.writePNG(width: 100, height: 80, to: folder.appendingPathComponent("small.png"))
        }
        await withTaskGroup(of: Void.self) { group in
            for (index, model) in windows.enumerated() {
                group.addTask {
                    await model.enqueueDroppedFileURLs([root.appendingPathComponent(String(index))],
                                                       maxDimension: 300 + index * 100)
                }
            }
        }
        let deadline = ContinuousClock.now + .seconds(5)
        while windows.contains(where: { $0.isProcessing }) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        for (index, model) in windows.enumerated() {
            #expect(!model.isProcessing)
            #expect(model.displayStats.resizedImages == 1)
            #expect(model.displayStats.skippedImages == 1)
            let url = root.appendingPathComponent("\(index)/large.png")
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            #expect(props[kCGImagePropertyPixelWidth] as? Int == 300 + index * 100)
        }
    }

    private static func writePNG(width: Int, height: Int, to url: URL) throws {
        try writeImage(width: width, height: height, color: CGColor(red: 0.15, green: 0.55, blue: 0.9, alpha: 1), to: url, typeIdentifier: UTType.png.identifier)
    }

    private static func writeJPEG(width: Int, height: Int, to url: URL) throws {
        try writeImage(width: width, height: height, color: CGColor(red: 0.75, green: 0.45, blue: 0.2, alpha: 1), to: url, typeIdentifier: UTType.jpeg.identifier)
    }

    private static func writeAnimatedGIF(width: Int, height: Int, to url: URL) throws {
        let destination = try #require(
            CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.gif.identifier as CFString,
                2,
                nil
            )
        )

        let fileProperties = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ] as CFDictionary
        CGImageDestinationSetProperties(destination, fileProperties)

        let frameProperties = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: 0.1
            ]
        ] as CFDictionary

        CGImageDestinationAddImage(destination, try makeImage(width: width, height: height, color: CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1)), frameProperties)
        CGImageDestinationAddImage(destination, try makeImage(width: width, height: height, color: CGColor(red: 0.9, green: 0.3, blue: 0.3, alpha: 1)), frameProperties)

        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func writeImage(
        width: Int,
        height: Int,
        color: CGColor,
        to url: URL,
        typeIdentifier: String
    ) throws {
        let image = try makeImage(width: width, height: height, color: color)

        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, typeIdentifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func makeImage(width: Int, height: Int, color: CGColor) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw CocoaError(.coderInvalidValue)
        }

        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        guard let image = context.makeImage() else {
            throw CocoaError(.coderInvalidValue)
        }

        return image
    }
}

private actor ConcurrencyTracker {
    private(set) var active = 0
    private(set) var maximumObserved = 0

    func begin() {
        active += 1
        maximumObserved = max(maximumObserved, active)
    }

    func end() {
        active -= 1
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedUpdates: [ResizeProgressUpdate] = []

    func record(_ update: ResizeProgressUpdate) {
        lock.lock()
        recordedUpdates.append(update)
        lock.unlock()
    }

    func updates() -> [ResizeProgressUpdate] {
        lock.lock()
        defer { lock.unlock() }
        return recordedUpdates
    }
}

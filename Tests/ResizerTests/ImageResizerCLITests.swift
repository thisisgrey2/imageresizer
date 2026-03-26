import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ImageResizer

struct ImageResizerCLITests {
    @Test
    func entersCLIModeForBundledCommandName() {
        #expect(ImageResizerCLI.shouldRun(from: ["/tmp/imageresizer", "--help"]))
        #expect(ImageResizerCLI.shouldRun(from: ["/tmp/ImageResizer", "--cli", "--help"]))
        #expect(!ImageResizerCLI.shouldRun(from: ["/tmp/ImageResizer"]))
    }

    @Test
    func printsHelpWhenNoInputsAreProvided() {
        let recorder = OutputRecorder()
        let exitCode = ImageResizerCLI.run(
            arguments: ["imageresizer"],
            output: .init(
                standard: { recorder.recordStandard($0) },
                error: { recorder.recordError($0) }
            )
        )

        #expect(exitCode == 0)
        #expect(recorder.standardOutput().contains("Usage:"))
        #expect(recorder.errorOutput().isEmpty)
    }

    @Test
    func resizesSingleImageFromCLI() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let imageURL = tempDirectory.appendingPathComponent("cli-sample.png")
        try Self.writePNG(width: 3200, height: 1600, to: imageURL)

        let recorder = OutputRecorder()
        let exitCode = ImageResizerCLI.run(
            arguments: ["imageresizer", imageURL.path, "--max-dimension", "1600", "--quiet"],
            output: .init(
                standard: { recorder.recordStandard($0) },
                error: { recorder.recordError($0) }
            )
        )

        #expect(exitCode == 0)
        #expect(recorder.errorOutput().isEmpty)
        #expect(recorder.standardOutput().contains("Finished. 1 processed, 1 resized, 0 skipped, 0 failed."))

        let source = try #require(CGImageSourceCreateWithURL(imageURL as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int)
        let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int)

        #expect(width == 1600)
        #expect(height == 800)
    }

    private static func writePNG(width: Int, height: Int, to url: URL) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let bytesPerRow = width * 4
        let data = Data(repeating: 0xCC, count: height * bytesPerRow)

        try data.withUnsafeBytes { bytes in
            guard let context = CGContext(
                data: UnsafeMutableRawPointer(mutating: bytes.baseAddress!),
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                throw CocoaError(.coderInvalidValue)
            }

            guard let image = context.makeImage() else {
                throw CocoaError(.coderInvalidValue)
            }

            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }

            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                throw CocoaError(.fileWriteUnknown)
            }
        }
    }
}

private final class OutputRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var standardMessages: [String] = []
    private var errorMessages: [String] = []

    func recordStandard(_ message: String) {
        lock.lock()
        standardMessages.append(message)
        lock.unlock()
    }

    func recordError(_ message: String) {
        lock.lock()
        errorMessages.append(message)
        lock.unlock()
    }

    func standardOutput() -> String {
        lock.lock()
        defer { lock.unlock() }
        return standardMessages.joined(separator: "\n")
    }

    func errorOutput() -> String {
        lock.lock()
        defer { lock.unlock() }
        return errorMessages.joined(separator: "\n")
    }
}

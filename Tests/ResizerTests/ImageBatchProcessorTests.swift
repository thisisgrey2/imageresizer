import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ImageResizer

struct ImageBatchProcessorTests {
    @Test
    func resizesLargePNGInPlace() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let imageURL = tempDirectory.appendingPathComponent("sample.png")
        try Self.writePNG(width: 4000, height: 2000, to: imageURL)

        let summary = try ImageBatchProcessor().process(items: [imageURL], maxDimension: 2400)

        #expect(summary.discoveredImages == 1)
        #expect(summary.resizedImages == 1)
        #expect(summary.skippedImages == 0)
        #expect(summary.failedImages == 0)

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
    func skipsImagesAlreadyWithinLimit() throws {
        let tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)

        let imageURL = tempDirectory.appendingPathComponent("small.png")
        try Self.writePNG(width: 1200, height: 800, to: imageURL)

        let summary = try ImageBatchProcessor().process(items: [imageURL], maxDimension: 2400)

        #expect(summary.discoveredImages == 1)
        #expect(summary.resizedImages == 0)
        #expect(summary.skippedImages == 1)
        #expect(summary.failedImages == 0)
    }

    private static func writePNG(width: Int, height: Int, to url: URL) throws {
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

        context.setFillColor(CGColor(red: 0.15, green: 0.55, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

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

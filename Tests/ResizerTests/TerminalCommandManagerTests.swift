import Foundation
import Testing
@testable import ImageResizer

struct TerminalCommandManagerTests {
    @Test
    func refreshWritesWrapperAndPersistsBundlePath() throws {
        let tempDirectory = try makeTempDirectory()
        let bundleURL = try makeFakeAppBundle(named: "ImageResizer", in: tempDirectory, marker: "fresh")
        let recorder = SavedPathRecorder()
        let manager = makeManager(in: tempDirectory, recorder: recorder)

        let result = try manager.refresh(bundleURL: bundleURL)

        #expect(result.bundleURL == bundleURL.standardizedFileURL)
        #expect(result.commandURL.path == tempDirectory.appendingPathComponent("bin/imageresizer").path)
        #expect(recorder.value == bundleURL.standardizedFileURL.path)
        #expect(try String(contentsOf: tempDirectory.appendingPathComponent("support/terminal-command-path.txt")).trimmingCharacters(in: .whitespacesAndNewlines) == bundleURL.standardizedFileURL.path)
        #expect(FileManager.default.isExecutableFile(atPath: result.commandURL.path))
    }

    @Test
    func refreshUpdatesWrapperWhenAppMoves() throws {
        let tempDirectory = try makeTempDirectory()
        let firstBundle = try makeFakeAppBundle(named: "ImageResizer-A", in: tempDirectory, marker: "first")
        let secondBundle = try makeFakeAppBundle(named: "ImageResizer-B", in: tempDirectory, marker: "second")
        let recorder = SavedPathRecorder()
        let manager = makeManager(in: tempDirectory, recorder: recorder)

        _ = try manager.refresh(bundleURL: firstBundle)
        #expect(recorder.value == firstBundle.standardizedFileURL.path)
        #expect(try String(contentsOf: tempDirectory.appendingPathComponent("support/terminal-command-path.txt")).trimmingCharacters(in: .whitespacesAndNewlines) == firstBundle.standardizedFileURL.path)

        _ = try manager.refresh(bundleURL: secondBundle)
        #expect(recorder.value == secondBundle.standardizedFileURL.path)
        #expect(try String(contentsOf: tempDirectory.appendingPathComponent("support/terminal-command-path.txt")).trimmingCharacters(in: .whitespacesAndNewlines) == secondBundle.standardizedFileURL.path)
    }

    @Test
    func wrapperDeletesItselfWhenSavedAppNoLongerExists() throws {
        let tempDirectory = try makeTempDirectory()
        let bundleURL = try makeFakeAppBundle(named: "ImageResizer-Gone", in: tempDirectory, marker: "gone")
        let manager = makeManager(in: tempDirectory)
        let wrapperURL = tempDirectory.appendingPathComponent("bin/imageresizer")

        _ = try manager.refresh(bundleURL: bundleURL)
        try FileManager.default.removeItem(at: bundleURL)

        let result = try runProcess(at: wrapperURL, arguments: [])

        #expect(result.exitCode == 1)
        #expect(result.error.contains("removed itself"))
        #expect(!FileManager.default.fileExists(atPath: wrapperURL.path))
    }

    private func makeManager(in tempDirectory: URL, recorder: SavedPathRecorder? = nil) -> TerminalCommandManager {
        TerminalCommandManager(
            fileManager: .default,
            preferencesClient: .test(savedBundlePath: recorder),
            configuration: .init(
                commandURL: tempDirectory.appendingPathComponent("bin/imageresizer"),
                stateFileURL: tempDirectory.appendingPathComponent("support/terminal-command-path.txt"),
                bundledCLIRelativePath: "Contents/Resources/cli/imageresizer"
            )
        )
    }

    private func makeTempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeFakeAppBundle(named name: String, in parentDirectory: URL, marker: String) throws -> URL {
        let bundleURL = parentDirectory.appendingPathComponent("\(name).app", isDirectory: true)
        let cliDirectory = bundleURL
            .appendingPathComponent("Contents/Resources/cli", isDirectory: true)
        try FileManager.default.createDirectory(at: cliDirectory, withIntermediateDirectories: true)

        let cliURL = cliDirectory.appendingPathComponent("imageresizer")
        let script = """
        #!/bin/sh
        echo "\(marker):$0:$#"
        """
        try script.write(to: cliURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o755))],
            ofItemAtPath: cliURL.path
        )

        return bundleURL
    }

    private func runProcess(at executableURL: URL, arguments: [String]) throws -> ProcessResult {
        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        try process.run()
        process.waitUntilExit()

        let output = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let error = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        return ProcessResult(
            exitCode: process.terminationStatus,
            output: output,
            error: error
        )
    }
}

private struct ProcessResult {
    let exitCode: Int32
    let output: String
    let error: String
}

private final class SavedPathRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var value: String?

    func record(_ path: String) {
        lock.lock()
        value = path
        lock.unlock()
    }
}

private extension AppPreferencesClient {
    static func test(savedBundlePath: SavedPathRecorder?) -> AppPreferencesClient {
        AppPreferencesClient(
            loadMaxDimension: { nil },
            saveMaxDimension: { _ in },
            loadBundledCLIAppPath: { nil },
            saveBundledCLIAppPath: { path in
                savedBundlePath?.record(path)
            }
        )
    }
}

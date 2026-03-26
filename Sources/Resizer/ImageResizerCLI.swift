import Foundation

struct ImageResizerCLI {
    struct Output {
        let standard: @Sendable (String) -> Void
        let error: @Sendable (String) -> Void

        static let live = Output(
            standard: { print($0) },
            error: { message in
                FileHandle.standardError.write(Data((message + "\n").utf8))
            }
        )
    }

    struct Command: Equatable {
        let inputPaths: [String]
        let maxDimension: Int
        let quiet: Bool
    }

    private enum ParseResult: Equatable {
        case command(Command)
        case help
    }

    static func shouldRun(from arguments: [String]) -> Bool {
        let executableName = URL(fileURLWithPath: arguments.first ?? "").lastPathComponent
        return executableName == TerminalCommandManager.commandName || arguments.contains("--cli")
    }

    static func run(arguments: [String], output: Output = .live) -> Int32 {
        do {
            switch try parse(arguments: arguments) {
            case .help:
                output.standard(helpText)
                return 0
            case let .command(command):
                return run(command: command, output: output)
            }
        } catch let error as CLIError {
            output.error(error.localizedDescription)
            output.standard(helpText)
            return 2
        } catch {
            output.error("Unexpected CLI error: \(error.localizedDescription)")
            return 1
        }
    }

    private static func run(command: Command, output: Output) -> Int32 {
        let semaphore = DispatchSemaphore(value: 0)
        let resultBox = ResultBox(value: Int32(1))

        Task {
            defer { semaphore.signal() }

            do {
                let processor = ImageBatchProcessor()
                let itemURLs = command.inputPaths.map(expandedFileURL(for:))

                if !command.quiet {
                    output.standard("Scanning \(itemURLs.count) input path(s)...")
                }

                let imageURLs = try processor.discoverImageFiles(in: itemURLs)
                guard !imageURLs.isEmpty else {
                    output.standard("No images found.")
                    resultBox.value = 0
                    return
                }

                if !command.quiet {
                    output.standard("Found \(imageURLs.count) image(s). Resizing to max \(command.maxDimension)px...")
                }

                let summary = try await processor.process(
                    imageURLs: imageURLs,
                    maxDimension: command.maxDimension
                ) { progress in
                    guard !command.quiet else {
                        return
                    }
                    output.standard(
                        "Processed \(progress.processedImages)/\(imageURLs.count) | resized \(progress.resizedImages) | skipped \(progress.skippedImages) | failed \(progress.failedImages)"
                    )
                }

                output.standard(
                    "Finished. \(summary.discoveredImages) processed, \(summary.resizedImages) resized, \(summary.skippedImages) skipped, \(summary.failedImages) failed."
                )
                resultBox.value = summary.failedImages > 0 ? 1 : 0
            } catch {
                output.error("Resize failed: \(error.localizedDescription)")
                resultBox.value = 1
            }
        }

        semaphore.wait()
        return resultBox.value
    }

    private static func parse(arguments: [String]) throws -> ParseResult {
        var inputPaths: [String] = []
        var maxDimension = AppPreferencesClient.defaultMaxDimension
        var quiet = false

        var index = 1
        while index < arguments.count {
            let argument = arguments[index]

            switch argument {
            case "--cli":
                break
            case "--help", "-h":
                return .help
            case "--quiet":
                quiet = true
            case "--max-dimension":
                index += 1
                guard index < arguments.count else {
                    throw CLIError("Missing value for --max-dimension.")
                }
                guard let value = Int(arguments[index]), value > 0 else {
                    throw CLIError("Invalid max dimension: \(arguments[index])")
                }
                maxDimension = value
            default:
                if argument.hasPrefix("-") {
                    throw CLIError("Unknown argument: \(argument)")
                }
                inputPaths.append(argument)
            }

            index += 1
        }

        guard !inputPaths.isEmpty else {
            return .help
        }

        return .command(
            Command(
                inputPaths: inputPaths,
                maxDimension: maxDimension,
                quiet: quiet
            )
        )
    }

    private static func expandedFileURL(for path: String) -> URL {
        let expandedPath = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expandedPath)
    }

    private static let helpText = """
    ImageResizer CLI

    Usage:
      imageresizer INPUT [INPUT ...] [--max-dimension N] [--quiet]

    Arguments:
      INPUT                 One or more image files or folders.

    Options:
      --max-dimension N     Resize images whose longest side exceeds N pixels. Default: 2400
      --quiet               Suppress progress lines and only print the final summary.
      --help, -h            Show this help.
    """

    private struct CLIError: LocalizedError {
        let message: String

        init(_ message: String) {
            self.message = message
        }

        var errorDescription: String? {
            message
        }
    }

    private final class ResultBox: @unchecked Sendable {
        var value: Int32

        init(value: Int32) {
            self.value = value
        }
    }
}

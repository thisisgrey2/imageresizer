import Foundation

struct TerminalCommandManager {
    static let commandName = "imageresizer"
    private static let wrapperMarker = "# ImageResizer terminal wrapper"

    struct Configuration {
        let commandURL: URL
        let stateFileURL: URL
        let bundledCLIRelativePath: String

        static func live(fileManager: FileManager = .default) -> Configuration {
            let appSupportDirectory = fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/ImageResizer", isDirectory: true)

            return Configuration(
                commandURL: URL(fileURLWithPath: "/usr/local/bin/\(TerminalCommandManager.commandName)"),
                stateFileURL: appSupportDirectory.appendingPathComponent("terminal-command-path.txt"),
                bundledCLIRelativePath: "Contents/Resources/cli/\(TerminalCommandManager.commandName)"
            )
        }
    }

    struct RefreshResult {
        let bundleURL: URL
        let commandURL: URL
        let stateFileURL: URL
    }

    private let fileManager: FileManager
    private let preferencesClient: AppPreferencesClient
    private let configuration: Configuration

    init(
        fileManager: FileManager = .default,
        preferencesClient: AppPreferencesClient = .live,
        configuration: Configuration = .live()
    ) {
        self.fileManager = fileManager
        self.preferencesClient = preferencesClient
        self.configuration = configuration
    }

    func refresh(bundleURL: URL = Bundle.main.bundleURL) throws -> RefreshResult {
        guard bundleURL.pathExtension == "app" else {
            throw ManagerError("Automatic terminal command setup is only available from the packaged app bundle.")
        }

        let standardizedBundleURL = bundleURL.standardizedFileURL
        let bundledCLIURL = standardizedBundleURL.appendingPathComponent(configuration.bundledCLIRelativePath)
        guard fileManager.isExecutableFile(atPath: bundledCLIURL.path) else {
            throw ManagerError("The bundled CLI binary could not be found inside the app.")
        }

        try fileManager.createDirectory(
            at: configuration.stateFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fileManager.createDirectory(
            at: configuration.commandURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let bundlePath = standardizedBundleURL.path
        preferencesClient.saveBundledCLIAppPath(bundlePath)
        try bundlePath.write(to: configuration.stateFileURL, atomically: true, encoding: .utf8)

        try writeWrapperScript()

        return RefreshResult(
            bundleURL: standardizedBundleURL,
            commandURL: configuration.commandURL,
            stateFileURL: configuration.stateFileURL
        )
    }

    private func writeWrapperScript() throws {
        if fileManager.fileExists(atPath: configuration.commandURL.path) {
            let attributes = try fileManager.attributesOfItem(atPath: configuration.commandURL.path)
            let fileType = attributes[.type] as? FileAttributeType

            if fileType == .typeDirectory {
                throw ManagerError("Cannot install the terminal command because \(configuration.commandURL.path) is a directory.")
            }

            if fileType == .typeSymbolicLink {
                try fileManager.removeItem(at: configuration.commandURL)
            } else if let existingScript = try? String(contentsOf: configuration.commandURL),
                      existingScript.contains(Self.wrapperMarker) {
                // Safe to refresh our own wrapper in place.
            } else {
                throw ManagerError("Cannot install the terminal command because \(configuration.commandURL.path) already exists and is not managed by ImageResizer.")
            }
        }

        let script = """
        #!/bin/sh
        set -eu
        \(Self.wrapperMarker)

        STATE_FILE="\(shellQuoted(configuration.stateFileURL.path))"
        APP_PATH=""

        if [ -f "$STATE_FILE" ]; then
          APP_PATH=$(cat "$STATE_FILE")
        fi

        if [ -z "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
          rm -f "$0"
          echo "ImageResizer.app could not be found. The terminal command removed itself; launch the app again to reinstall it." >&2
          exit 1
        fi

        CLI_PATH="$APP_PATH/\(configuration.bundledCLIRelativePath)"

        if [ ! -x "$CLI_PATH" ]; then
          echo "The bundled ImageResizer CLI is missing. Launch the app again to refresh the terminal command." >&2
          exit 1
        fi

        exec "$CLI_PATH" "$@"
        """

        try script.write(to: configuration.commandURL, atomically: true, encoding: .utf8)

        let permissions = NSNumber(value: Int16(0o755))
        try fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: configuration.commandURL.path)
    }

    private func shellQuoted(_ path: String) -> String {
        path.replacingOccurrences(of: "\"", with: "\\\"")
    }

    private struct ManagerError: LocalizedError {
        let message: String

        init(_ message: String) {
            self.message = message
        }

        var errorDescription: String? {
            message
        }
    }
}

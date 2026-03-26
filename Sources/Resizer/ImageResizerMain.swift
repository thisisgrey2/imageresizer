import Darwin
import Foundation

@main
enum ImageResizerMain {
    static func main() {
        let arguments = CommandLine.arguments
        if ImageResizerCLI.shouldRun(from: arguments) {
            Darwin.exit(ImageResizerCLI.run(arguments: arguments))
        }

        ImageResizerApp.main()
    }
}

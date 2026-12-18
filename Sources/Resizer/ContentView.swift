import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    private enum Metrics {
        static let stackSpacing: CGFloat = 16
        static let outerPadding: CGFloat = 20
        static let headerSpacing: CGFloat = 8
        static let controlsSpacing: CGFloat = 12
        static let footerSpacing: CGFloat = 10
        static let statsSpacing: CGFloat = 8
        static let dropZoneCornerRadius: CGFloat = 24
        static let dropZoneTextSpacing: CGFloat = 14
        static let dropZonePadding: CGFloat = 32
        static let dropZoneMinHeight: CGFloat = 120
        static let dropZoneIdealHeight: CGFloat = 150
    }

    @ObservedObject var viewModel: ResizeViewModel
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.stackSpacing) {
            header
            controls
            dropZone
            footer
        }
        .padding(Metrics.outerPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(
            width: WindowMetrics.size.width,
            height: WindowMetrics.size.height,
            alignment: .topLeading
        )
        .background(
            LinearGradient(
                colors: [
                    Color(nsColor: .windowBackgroundColor),
                    Color(nsColor: .controlBackgroundColor)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .background(WindowConfigurator(viewModel: viewModel))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Metrics.headerSpacing) {
            Text("Image Resizer")
                .font(.system(size: 28, weight: .semibold))
            Text("Drop images or folders here. Any image whose longest side is bigger than the chosen limit will be resized in place, keeping the original file format.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var controls: some View {
        HStack(alignment: .center, spacing: Metrics.controlsSpacing) {
            Text("Max longest side")
                .font(.system(size: 14, weight: .medium))

            TextField("2400", text: $viewModel.maxDimensionText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 120)

            Text("px")
                .foregroundStyle(.secondary)

            Spacer()

            if viewModel.isProcessing {
                Button(viewModel.isCancelling ? "Cancelling..." : "Cancel") {
                    viewModel.cancelProcessing()
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isCancelling)

                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private var dropZone: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.dropZoneCornerRadius, style: .continuous)
        let strokeColor = isDropTargeted ? activeDropZoneStroke : idleDropZoneStroke

        return shape
            .foregroundColor(.clear)
            .overlay(
                shape.stroke(
                    strokeColor,
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2.5 : 1.5, dash: [10, 8])
                )
            )
            .overlay {
                VStack(spacing: Metrics.dropZoneTextSpacing) {
                    Text("Drag and drop images or folders")
                        .font(.system(size: 20, weight: .medium))

                    Text("The app scans folders recursively and only resizes files that exceed the size limit.")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .padding(Metrics.dropZonePadding)
            }
            .frame(
                maxWidth: .infinity,
                minHeight: Metrics.dropZoneMinHeight,
                idealHeight: Metrics.dropZoneIdealHeight,
                maxHeight: .infinity
            )
            .layoutPriority(0)
            .onDrop(of: [UTType.fileURL.identifier], isTargeted: $isDropTargeted) { providers in
                viewModel.handleDrop(providers: providers)
            }
    }

    private var idleDropZoneStroke: Color {
        Color.secondary.opacity(0.35)
    }

    private var activeDropZoneStroke: Color {
        Color.accentColor.opacity(0.85)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: Metrics.footerSpacing) {
            Text(viewModel.statusMessage)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            statsRow
        }
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
    }

    private var statsRow: some View {
        let stats = viewModel.displayStats

        return HStack(spacing: Metrics.statsSpacing) {
            StatPill(
                label: "Resized",
                value: "\(stats.resizedImages)",
                tone: .success
            )
            StatPill(label: "Queued", value: "\(stats.queuedImages)")
            StatPill(label: "Skipped", value: "\(stats.skippedImages)")
            StatPill(
                label: "Failed",
                value: "\(stats.failedImages)",
                tone: stats.failedImages > 0 ? .danger : .default
            )
        }
    }

}

private struct StatPill: View {
    private enum Metrics {
        static let contentSpacing: CGFloat = 8
        static let horizontalPadding: CGFloat = 16
        static let verticalPadding: CGFloat = 12
    }

    enum Tone {
        case `default`
        case success
        case danger
    }

    let label: String
    let value: String
    var tone: Tone = .default

    var body: some View {
        HStack(spacing: Metrics.contentSpacing) {
            Text(label)
            Text(value)
                .monospacedDigit()
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, Metrics.verticalPadding)
        .background(backgroundColor, in: Capsule())
        .fixedSize()
    }

    private var foregroundColor: Color {
        switch tone {
        case .default:
            return .secondary
        case .success:
            return Color(nsColor: .systemGreen)
        case .danger:
            return Color(nsColor: .systemRed)
        }
    }

    private var backgroundColor: Color {
        switch tone {
        case .default:
            return Color.secondary.opacity(0.12)
        case .success:
            return Color(nsColor: .systemGreen).opacity(0.14)
        case .danger:
            return Color(nsColor: .systemRed).opacity(0.14)
        }
    }
}

private struct WindowConfigurator: NSViewRepresentable {
    let viewModel: ResizeViewModel

    func makeCoordinator() -> CloseDelegate { CloseDelegate(viewModel) }

    @MainActor
    final class CloseDelegate: NSObject, NSWindowDelegate {
        nonisolated(unsafe) weak var original: NSWindowDelegate?
        let model: ResizeViewModel

        init(_ model: ResizeViewModel) { self.model = model }

        override nonisolated func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || original?.responds(to: selector) == true
        }

        override nonisolated func forwardingTarget(for selector: Selector!) -> Any? {
            original
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard model.isProcessing else { return original?.windowShouldClose?(sender) ?? true }
            guard sender.attachedSheet == nil else { return false }
            let alert = NSAlert()
            alert.messageText = "Stop resizing and close this window?"
            alert.informativeText = "The current image may finish. Completed changes will be kept. Other windows will continue."
            alert.addButton(withTitle: "Keep Open")
            alert.addButton(withTitle: "Stop and Close")
            alert.beginSheetModal(for: sender) { response in
                guard response == .alertSecondButtonReturn else { return }
                self.model.cancelProcessing()
                sender.close()
            }
            return false
        }
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            configureWindow(for: view, delegate: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            configureWindow(for: nsView, delegate: context.coordinator)
        }
    }

    private func configureWindow(for view: NSView, delegate: CloseDelegate) {
        guard let window = view.window else {
            return
        }

        if window.delegate !== delegate {
            delegate.original = window.delegate
            window.delegate = delegate
        }
        let fixedSize = NSSize(width: WindowMetrics.size.width, height: WindowMetrics.size.height)

        window.minSize = fixedSize
        window.maxSize = fixedSize
        window.setContentSize(fixedSize)
        window.styleMask.remove(.resizable)
        window.collectionBehavior.remove(.fullScreenPrimary)
        window.collectionBehavior.remove(.fullScreenAuxiliary)
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isEnabled = false
    }
}

import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    private enum Metrics {
        static let stackSpacing: CGFloat = 16
        static let outerPadding: CGFloat = 20
        static let controlsSpacing: CGFloat = 12
        static let logHeight: CGFloat = 160
        static let footerSpacing: CGFloat = 10
        static let statsSpacing: CGFloat = 8
        static let dropZoneCornerRadius: CGFloat = 24
        static let dropZonePadding: CGFloat = 32
        static let dropZoneMinHeight: CGFloat = 120
        static let dropZoneIdealHeight: CGFloat = 150
    }

    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var viewModel: ResizeViewModel
    @State private var isLogExpanded = false
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.stackSpacing) {
            header
            controls
            dropZone
            footer
            activityLog
        }
        .padding(Metrics.outerPadding)
        .frame(minWidth: 500, maxWidth: .infinity, minHeight: 460, maxHeight: .infinity, alignment: .topLeading)
        .background(colorScheme == .light ? Color.white : Color.clear)
        .background(WindowConfigurator(viewModel: viewModel))
    }

    private var header: some View {
        Text("Drop images or folders here. Any image whose longest side is bigger than the chosen limit will be resized in place, keeping the original file format.")
            .font(.system(size: 14, design: .monospaced))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var controls: some View {
        HStack(alignment: .center, spacing: Metrics.controlsSpacing) {
            Text("Max longest side")
                .font(.system(size: 14, weight: .medium, design: .monospaced))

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
                Text("Drag and drop images or folders. The app scans folders recursively and only resizes files that exceed the size limit.")
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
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
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            savedSpaceLine
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            statsRow
        }
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
    }

    private var activityLog: some View {
        VStack(alignment: .leading, spacing: Metrics.footerSpacing) {
            Button {
                isLogExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isLogExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.bold())
                        .frame(width: 12)
                    Text("Activity log")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isLogExpanded ? "Expanded" : "Collapsed")

            if isLogExpanded {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if viewModel.activityLog.isEmpty {
                            Text("No images processed yet.")
                        }
                        ForEach(viewModel.activityLog.reversed()) { entry in
                            Text(verbatim: entry.logLine)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(height: Metrics.logHeight)
            }
        }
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

    private var savedSpaceLine: Text {
        guard let savedSpaceSummary = viewModel.savedSpaceSummary else {
            return bodyText("Original size ") +
                valueText("0") +
                bodyText(", Final size ") +
                valueText("0") +
                bodyText(". Total savings ") +
                valueText("0") +
                bodyText("% (") +
                valueText("0") +
                bodyText(")")
        }

        return bodyText("Original size ") +
            valueText(savedSpaceSummary.originalSizeText) +
            bodyText(", Final size ") +
            valueText(savedSpaceSummary.finalSizeText) +
            bodyText(". Total savings ") +
            valueText(savedSpaceSummary.savingsPercentText) +
            bodyText("% (") +
            valueText(savedSpaceSummary.savingsSizeText) +
            bodyText(")")
    }

    private func bodyText(_ value: String) -> Text {
        Text(value).font(.system(size: 13, design: .monospaced))
    }

    private func valueText(_ value: String) -> Text {
        Text(value).font(.system(size: 13, design: .monospaced)).monospacedDigit()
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
        .font(.body.weight(.semibold).monospaced())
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
    }
}

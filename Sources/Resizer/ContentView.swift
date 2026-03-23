import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    private enum Metrics {
        static let stackSpacing: CGFloat = 16
        static let outerPadding: CGFloat = 20
        static let headerSpacing: CGFloat = 8
        static let controlsSpacing: CGFloat = 12
        static let footerSpacing: CGFloat = 10
        static let statsSpacing: CGFloat = 16
        static let dropZoneCornerRadius: CGFloat = 24
        static let dropZoneTextSpacing: CGFloat = 14
        static let dropZonePadding: CGFloat = 32
        static let dropZoneMinHeight: CGFloat = 120
        static let dropZoneIdealHeight: CGFloat = 150
        static let pillTextSize: CGFloat = 11
        static let pillSpacing: CGFloat = 8
        static let pillHorizontalPadding: CGFloat = 22
        static let pillVerticalPadding: CGFloat = 12
    }

    @StateObject private var viewModel: ResizeViewModel
    @State private var isDropTargeted = false

    init(viewModel: ResizeViewModel = ResizeViewModel()) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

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
        .background(WindowConfigurator())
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
            StatPill(label: "Queued", value: "\(stats.queuedImages)")
            StatPill(
                label: "Resized",
                value: "\(stats.resizedImages)",
                tone: .success
            )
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
        static let textSize: CGFloat = 11
        static let contentSpacing: CGFloat = 8
        static let horizontalPadding: CGFloat = 22
        static let verticalPadding: CGFloat = 12
    }

    @Environment(\.colorScheme) private var colorScheme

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
                .foregroundStyle(labelColor)
            Text(value)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(valueColor)
        }
        .font(.system(size: Metrics.textSize, weight: .semibold))
        .padding(.horizontal, Metrics.horizontalPadding)
        .padding(.vertical, Metrics.verticalPadding)
        .background(backgroundColor, in: Capsule())
    }

    private var backgroundColor: Color {
        switch tone {
        case .default:
            return colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.08)
        case .success:
            return colorScheme == .dark ? Color.green.opacity(0.20) : Color.green.opacity(0.14)
        case .danger:
            return colorScheme == .dark ? Color.red.opacity(0.20) : Color.red.opacity(0.14)
        }
    }

    private var labelColor: Color {
        switch tone {
        case .default:
            return colorScheme == .dark ? Color.white.opacity(0.58) : Color.black.opacity(0.55)
        case .success:
            return colorScheme == .dark ? Color.green.opacity(0.92) : Color.green.opacity(0.88)
        case .danger:
            return colorScheme == .dark ? Color.red.opacity(0.92) : Color.red.opacity(0.88)
        }
    }

    private var valueColor: Color {
        switch tone {
        case .default:
            return colorScheme == .dark ? Color.white.opacity(0.82) : Color.black.opacity(0.82)
        case .success:
            return colorScheme == .dark ? Color.green.opacity(0.96) : Color.green.opacity(0.92)
        case .danger:
            return colorScheme == .dark ? Color.red.opacity(0.96) : Color.red.opacity(0.92)
        }
    }
}

private struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            configureWindow(for: view)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            configureWindow(for: nsView)
        }
    }

    private func configureWindow(for view: NSView) {
        guard let window = view.window else {
            return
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

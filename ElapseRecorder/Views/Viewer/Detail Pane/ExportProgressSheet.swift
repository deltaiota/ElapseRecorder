import Luminare
import SwiftUI

/// Preparation can run on either side of NSSavePanel. Keep it inline so it never
/// competes for the same sheet slot or flashes during a quick export.
struct ExportPreparationView: View {
    var onCancel: () -> Void
    @State private var isVisible = false

    var body: some View {
        ZStack {
            if isVisible {
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("Preparing export…")
                    Button(action: onCancel) { Text("Cancel").padding(.horizontal, 8) }
                        .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(14)
                .background(.regularMaterial, in: .rect(cornerRadius: 12))
            }
        }
        .task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            isVisible = true
        }
    }
}

struct ExportProgressSheet: View {
    let status: TimelapseExportStatus
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Exporting Timelapse…").font(.headline)
                Spacer()
                Text(status.fraction, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .accessibilityHidden(true)
            }

            ProgressView(value: status.fraction)
                .progressViewStyle(.linear)
                .accessibilityLabel("Exporting Timelapse…")

            HStack(alignment: .firstTextBaseline) {
                Text("\(status.emittedFrames) / \(totalFrames)")
                Spacer()
                Text(remainingTime)
            }
            .monospacedDigit()
            .font(.callout)

            HStack {
                Text(verbatim: "\(format.title) · \(frameRate)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onCancel) {
                    Text("Cancel").padding(.horizontal, 12)
                }
                .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 368)
    }

    private var totalFrames: String {
        String(localized: "\(status.totalFrames) frames")
    }

    private var format: ExportFormat {
        ExportFormat(codec: status.options.codec, container: status.options.container)
    }

    private var frameRate: String {
        String(localized: "\(status.options.framesPerSecond) fps")
    }

    private var remainingTime: String {
        if status.emittedFrames == status.totalFrames { return String(localized: "Finishing…") }
        guard let remaining = status.estimatedTimeRemaining(asOf: .now) else {
            return String(localized: "Estimating…")
        }
        let duration = remaining.formatted(.units(maximumUnitCount: 2))
        return String(localized: "About \(duration) left")
    }
}

#Preview {
    ExportProgressSheet(
        status: TimelapseExportStatus(
            options: .default, totalFrames: 10000, emittedFrames: 4200,
            startedAt: .now.addingTimeInterval(-30)
        ),
        onCancel: {}
    )
}

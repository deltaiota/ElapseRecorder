import Luminare
import SFSafeSymbols
import SwiftUI
import TranslateKit

struct AppSidebarRow: View {
    let model: Model

    @State private var isShowingInfo = false
    @State private var isShowingCaptureUnavailableReason = false

    var body: some View {
        let identity = model.identity
        HStack {
            AppIconView(icon: identity.icon)
                .frame(height: 32)
                .opacity(model.isRunning ? 1 : 0.45)
                .fixedSize()
                .accessibilityHidden(true)

            VStack(alignment: .leading) {
                HStack(spacing: 5) {
                    if let indicator = model.captureIndicator {
                        Circle()
                            .fill(indicator.color)
                            .frame(width: 7, height: 7)
                            .accessibilityLabel(Text(indicator.reason?.title ?? String(localized: "Capturing")))
                            .popover(isPresented: $isShowingCaptureUnavailableReason, arrowEdge: .trailing) {
                                Text(indicator.reason?.title ?? "")
                                    .font(.caption)
                                    .padding(8)
                            }
                            .onHover { isHovering in
                                isShowingCaptureUnavailableReason = isHovering && indicator.reason != nil
                            }
                    }

                    Text(identity.localizedName)
                        .lineLimit(1)
                        .foregroundStyle(model.isWhitelisted ? AnyShapeStyle(.primary) : AnyShapeStyle(.placeholder))
                }

                CountSummary(
                    items: countSummaryItems
                )
                .foregroundStyle(model.isWhitelisted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.placeholder))
                .font(.caption)
                .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button {
                isShowingInfo.toggle()
            } label: {
                Image(systemSymbol: .infoCircle)
            }
            .buttonStyle(.luminareIcon(isActive: isShowingInfo))
            .accessibilityLabel("Show app information")
            .help("Show app information")
            .luminarePopover(isPresented: $isShowingInfo, arrowEdge: .trailing) {
                AppInfoView(app: model.app, identity: identity)
            }
        }
    }

    private var countSummaryItems: [CountSummary.Item] {
        var items: [CountSummary.Item] = [
            .init(value: model.app.sessionCount, systemSymbol: .film),
            .init(value: model.app.screenshotCount, systemSymbol: .photo),
        ]

        // Total recorded time across the app's sessions. Hidden when the app has no sessions
        // yet, so an untouched whitelisted app doesn't show a misleading duration.
        if model.app.totalActiveDuration >= 1 {
            items.append(
                .init(
                    text: durationLabel(model.app.totalActiveDuration),
                    systemSymbol: .clock,
                    isMonospaced: true
                )
            )
        }

        return items
    }

    private func durationLabel(_ interval: TimeInterval) -> String {
        let totalSeconds = max(1, Int(interval.rounded()))
        let hours = totalSeconds / 3600
        let minutes = totalSeconds % 3600 / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        if minutes > 0 {
            return seconds > 0 ? "\(minutes)m \(seconds)s" : "\(minutes)m"
        }
        return "\(seconds)s"
    }

    struct Model: Identifiable {
        let app: AppCaptureSummary
        let identity: InstalledAppIdentity
        let command: ViewerView.CaptureCommand?
        let isRunning: Bool
        let isCapturing: Bool
        var unavailableReason: CaptureUnavailableReason?

        var id: String { app.id }
        var isWhitelisted: Bool { command != nil }

        var captureIndicator: CaptureIndicator? {
            if let unavailableReason { return .unavailable(unavailableReason) }
            return isCapturing ? .capturing : nil
        }
    }

    enum CaptureIndicator: Equatable {
        case capturing
        case unavailable(CaptureUnavailableReason)

        var color: Color {
            switch self {
            case .capturing:
                .red
            case .unavailable:
                .yellow
            }
        }

        var reason: CaptureUnavailableReason? {
            switch self {
            case .capturing:
                nil
            case let .unavailable(reason):
                reason
            }
        }
    }
}

#Preview {
    let app = AppCaptureSummary(bundleIdentifier: "com.apple.TextEdit", displayName: "TextEdit", sessionCount: 3, screenshotCount: 128, lastCapturedAt: .now)
    AppSidebarRow(
        model: .init(
            app: app,
            identity: InstalledAppIdentity(app: app),
            command: .pauseAuto,
            isRunning: true,
            isCapturing: false
        )
    )
    .padding()
    .frame(width: 260)
}

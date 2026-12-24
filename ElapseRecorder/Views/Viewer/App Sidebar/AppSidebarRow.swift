import Luminare
import SFSafeSymbols
import SwiftUI

struct AppSidebarRow: View {
    let model: Model

    @State private var isShowingInfo = false

    var body: some View {
        let identity = model.identity
        HStack(spacing: 6) {
            AppIconView(icon: identity.icon)
                .frame(width: 32, height: 32)
                .opacity(model.isRunning ? 1 : 0.45)
                .fixedSize()
                .accessibilityHidden(true)

            VStack(alignment: .leading) {
                HStack(spacing: 5) {
                    if let symbol = model.recordingStatus.systemSymbol {
                        LuminareToolTip(arrowEdge: .trailing) {
                            Text(model.recordingStatus.accessibilityTitle)
                        } label: {
                            Image(systemSymbol: symbol)
                                .font(.caption2)
                                .foregroundStyle(model.recordingStatus.color)
                                .accessibilityLabel(model.recordingStatus.accessibilityTitle)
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
                    text: Duration.seconds(model.app.totalActiveDuration)
                        .formatted(.units(width: .narrow, maximumUnitCount: 2)),
                    systemSymbol: .clock,
                    isMonospaced: true
                )
            )
        }

        return items
    }

    struct Model: Identifiable {
        let app: AppCaptureSummary
        let identity: InstalledAppIdentity
        let command: ViewerView.CaptureCommand?
        let isRunning: Bool
        let recordingStatus: CapturePresentationStatus

        var id: String { app.id }
        var isWhitelisted: Bool { command != nil }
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
            recordingStatus: .pausedByUser
        )
    )
    .padding()
    .frame(width: 260)
}

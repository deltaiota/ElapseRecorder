import AppKit
import Luminare
import SFSafeSymbols
import SwiftUI

struct AppInfoView: View {
    let app: AppCaptureSummary
    let identity: InstalledAppIdentity

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppIconView(icon: identity.icon)
                    .frame(height: 54)

                VStack(alignment: .leading, spacing: 5) {
                    VStack(alignment: .leading, spacing: -4) {
                        Text(identity.localizedName)
                            .font(.title3)
                            .bold()

                        Text(identity.bundleIdentifier)
                            .textSelection(.enabled)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospaced()
                    }

                    if let appURL = identity.appURL {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([appURL])
                        } label: {
                            HStack(spacing: 2) {
                                Text(appURL.path(percentEncoded: false).replacing(/\/$/, with: ""))
                                    .underline()

                                Image(systemSymbol: .arrowRightCircleFill)
                            }
                        }
                        .buttonStyle(.luminareRow)
                        .font(.caption)
                        .lineLimit(3)
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                    }
                }
            }

            LuminareSection {
                LuminareCompose("Sessions") { Text(app.sessionCount, format: .number) }
                LuminareCompose("Screenshots") { Text(app.screenshotCount, format: .number) }
                if app.sizeBytes > 0 {
                    LuminareCompose("Disk Space") { Text(app.sizeBytes.formatted(.byteCount(style: .file))) }
                }
                LuminareCompose("Recorded Name") { Text(identity.recordedName) }
                if let lastCapturedAt = app.lastCapturedAt {
                    LuminareCompose("Last Capture") { Text(lastCapturedAt, format: .dateTime) }
                }
            }
            .monospacedDigit()
            .luminareMinHeight(24)
        }
        .frame(width: 310)
        .padding(12)
    }
}

#Preview {
    AppInfoView(
        app: AppCaptureSummary(bundleIdentifier: "com.apple.Safari", displayName: "Safari", sessionCount: 5, screenshotCount: 210, lastCapturedAt: .now, sizeBytes: 48_500_000),
        identity: InstalledAppIdentity(bundleIdentifier: "com.apple.Safari", recordedName: "Safari")
    )
    .padding()
    .frame(width: 360)
}

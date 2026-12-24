import ComposableArchitecture
import Luminare
import SFSafeSymbols
import SwiftUI

struct TimelineColumn: View {
    let store: StoreOf<ViewerFeature>

    var body: some View {
        LuminarePane {
            Group {
                if store.isShowingFlatGallery {
                    ContentUnavailableView("All Sessions", systemSymbol: .rectangleStack)
                } else if let timeline = store.sessionTimeline {
                    TimelineGraphView(timeline: timeline, store: store)
                        .id(timeline.sessionID)
                } else if store.isLoadingTimeline {
                    LibraryProgress(label: "Loading timeline…")
                } else if store.selectedSessionID != nil {
                    ContentUnavailableView("Timeline unavailable", systemSymbol: .exclamationmarkTriangle)
                } else {
                    ContentUnavailableView("Choose a Session", systemSymbol: .film)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } header: {
            HStack(spacing: 8) {
                Text("Timeline").font(.title2.weight(.semibold))
                Spacer(minLength: 0)
                if store.windowPickerSelection != .session,
                   store.sessionTimeline?.lanes.contains(where: { $0.screenshotCount > 0 }) == true
                {
                    ViewThatFits(in: .horizontal) {
                        Button(action: showSession) {
                            Text("Session Screenshots").padding(.horizontal, 8)
                        }
                        .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
                        Button(action: showSession) { Image(systemSymbol: .photoStack) }
                            .luminareContentSize(aspectRatio: 1, contentMode: .fit, hasFixedHeight: true)
                    }
                    .accessibilityLabel("Session Screenshots")
                    .help("Session Screenshots")
                }
            }
        }
    }

    private func showSession() {
        store.send(.windowPickerSelectionChanged(.session))
    }
}

struct LibraryProgress: View {
    let label: LocalizedStringKey
    @State private var visible = false

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .accessibilityLabel(label)
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { visible = true }
            }
    }
}

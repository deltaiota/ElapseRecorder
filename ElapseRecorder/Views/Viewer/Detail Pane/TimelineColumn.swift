import ComposableArchitecture
import Luminare
import SFSafeSymbols
import SwiftUI

struct TimelineColumn: View {
    let store: StoreOf<ViewerFeature>

    var body: some View {
        LuminarePane {
            Group {
                if let timeline = store.sessionTimeline {
                    TimelineGraphView(timeline: timeline, store: store)
                        .id(timeline.sessionID)
                } else if store.selectedSessionID != nil, store.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    ContentUnavailableView("Choose a Session", systemSymbol: .film)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } header: {
            HStack(spacing: 8) {
                Text("Timeline").font(.title2.weight(.semibold))
                Spacer(minLength: 0)
                if store.sessionTimeline?.lanes.contains(where: { $0.screenshotCount > 0 }) == true {
                    Button {
                        store.send(.windowPickerSelectionChanged(.session))
                    } label: {
                        Text("View All Screenshots").padding(.horizontal, 8)
                    }
                    .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
                }
            }
        }
    }
}

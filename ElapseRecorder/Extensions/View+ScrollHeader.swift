import SwiftUI

extension View {
    @ViewBuilder
    func pinnedScrollHeader<Header: View>(@ViewBuilder _ header: () -> Header) -> some View {
        if #available(macOS 26.0, *) {
            safeAreaBar(edge: .top, spacing: 0, content: header)
                .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            VStack(spacing: 0) {
                header().background(.bar)
                Divider()
                self
            }
        }
    }
}

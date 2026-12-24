import Luminare
import SwiftUI

struct DialogButton: View {
    let title: LocalizedStringKey
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .padding(.horizontal, 10)
                .frame(minWidth: 72)
        }
        .buttonStyle(.luminare(tinted: prominent))
        .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
        .luminareCornerRadius(8)
    }
}

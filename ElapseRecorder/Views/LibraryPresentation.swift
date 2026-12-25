import SwiftUI

@Observable
final class LibraryPresentation {
    enum Dialog { case storage, whitelist }
    enum Column { case apps, sessions, screenshots }

    @ObservationIgnored var focusedColumn: Column? {
        didSet {
            if focusedColumn == focusRequest { focusRequest = nil }
        }
    }

    private(set) var focusRequest: Column?

    /// Tab and Shift-Tab cycle between the sidebar and the one visible list.
    func moveFocus(in viewer: ViewerFeature.State) -> Bool {
        let gallery = viewer.frameQuery != nil
        guard gallery ? !viewer.galleryEntries.isEmpty : !viewer.sessions.isEmpty else { return false }
        focusRequest = focusedColumn == .apps ? (gallery ? .screenshots : .sessions) : .apps
        return true
    }

    var dialog: Dialog?
    var isShowingDialog: Bool { dialog != nil }

    func isPresented(_ target: Dialog) -> Binding<Bool> {
        Binding(
            get: { self.dialog == target },
            set: { shown in
                if shown {
                    self.dialog = target
                } else if self.dialog == target {
                    self.dialog = nil
                }
            }
        )
    }
}

private struct ColumnFocus: ViewModifier {
    @Environment(LibraryPresentation.self) private var presentation: LibraryPresentation?
    let column: LibraryPresentation.Column
    let focused: Bool
    let request: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: focused) { _, active in
                if active {
                    presentation?.focusedColumn = column
                } else if presentation?.focusedColumn == column {
                    presentation?.focusedColumn = nil
                }
            }
            .onDisappear {
                if presentation?.focusedColumn == column { presentation?.focusedColumn = nil }
            }
            .onChange(of: presentation?.focusRequest, initial: true) { _, target in
                if target == column { request() }
            }
    }
}

extension View {
    func libraryFocus(_ column: LibraryPresentation.Column, focused: Bool, request: @escaping () -> Void) -> some View {
        modifier(ColumnFocus(column: column, focused: focused, request: request))
    }

    func libraryBackgroundBlocked(_ blocked: Bool) -> some View {
        disabled(blocked)
            .scrollDisabled(blocked)
            .allowsHitTesting(!blocked)
            .accessibilityHidden(blocked)
    }
}

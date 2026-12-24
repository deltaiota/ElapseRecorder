import SwiftUI

/// Both hosting controllers belong to the same library window, even when the inspector is hidden.
@Observable
final class LibraryPresentation {
    enum Dialog { case storage, whitelist }
    enum Column { case apps, sessions, timeline, screenshots }

    @ObservationIgnored var focusedColumn: Column? {
        didSet {
            if focusedColumn == focusRequest { focusRequest = nil }
        }
    }

    private(set) var focusRequest: Column?

    /// AppKit cannot infer a shared key loop between the separate SwiftUI hosting views.
    func moveFocus(backwards: Bool, among columns: [Column]) -> Bool {
        guard columns.count > 1 else { return false }
        let current = focusedColumn.flatMap(columns.firstIndex)
        let index = current ?? (backwards ? 0 : -1)
        focusRequest = columns[(index + (backwards ? columns.count - 1 : 1)) % columns.count]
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
            .onChange(of: presentation?.focusRequest) { _, target in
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

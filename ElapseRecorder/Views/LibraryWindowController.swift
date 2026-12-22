import AppKit
import ComposableArchitecture
import Luminare
import SwiftUI

/// LuminareWindow sizes itself to its content. The library needs the inverse: the
/// user sizes the window, and the inspector can grow it without squeezing the lists.
final class LibraryWindowController: NSWindowController, NSWindowDelegate {
    private(set) static var current: LibraryWindowController?

    private let split = NSSplitViewController()
    private let viewer: StoreOf<ViewerFeature>

    static func show(store: StoreOf<AppFeature>) {
        if current == nil {
            current = LibraryWindowController(store: store)
        }
        NSApp.activate()
        current?.showWindow(nil)
    }

    private init(store: StoreOf<AppFeature>) {
        let viewer = store.scope(state: \.viewer, action: \.viewer)
        self.viewer = viewer
        let size = NSSize(width: 580, height: 660)
        let window = LuminareStyledWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        super.init(window: window)
        window.delegate = self
        window.title = String(localized: "Elapse Recorder")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.tabbingMode = .disallowed
        window.isRestorable = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentMinSize = NSSize(width: 520, height: 460)

        let detail = Self.item(size: NSSize(width: 600, height: size.height)) {
            DetailPaneView(store: viewer)
        }
        detail.minimumThickness = CGFloat(GridItemSize.maximum) + 32
        detail.canCollapse = true
        detail.collapseBehavior = .preferResizingSplitViewWithFixedSiblings
        detail.isCollapsed = true

        let browser = Self.item(size: size) {
            ContentView(store: store, detail: detail)
        }
        browser.minimumThickness = window.contentMinSize.width
        // Grow the workspace first, but yield to a divider drag (priority 490).
        browser.holdingPriority = .init(251)
        split.splitViewItems = [browser, detail]

        // Keep the traffic lights on the window's content view, outside the split view.
        if let container = window.contentView {
            let view = split.view
            view.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: container.topAnchor),
                view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            ])
        }
        window.center()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { return nil }

    private static func item(size: NSSize, @ViewBuilder content: @escaping () -> some View) -> NSSplitViewItem {
        let host = NSHostingController(rootView: LuminareView(content: content)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .luminareBackground())
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.view.setFrameSize(size)
        return NSSplitViewItem(viewController: host)
    }

    func windowWillClose(_: Notification) {
        if viewer.exportPhase == .preparing { viewer.send(.exportCancelButtonTapped) }
        viewer.send(.quickLookURLChanged(nil))
        Self.current = nil
    }
}

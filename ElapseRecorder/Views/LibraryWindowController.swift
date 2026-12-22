import AppKit
import ComposableArchitecture
import Defaults
import Luminare
import SwiftUI

/// LuminareWindow sizes itself to its content. The library needs the inverse: the
/// user sizes the window, and the inspector can grow it without squeezing the lists.
final class LibraryWindowController: NSWindowController, NSWindowDelegate {
    private(set) static var current: LibraryWindowController?

    private let split: NSSplitViewController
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
        let split = NSSplitViewController()
        self.split = split
        let browserSize = NSSize(width: 580, height: 660)
        let detailSize = NSSize(width: DetailPaneView.minimumWidth + 48, height: browserSize.height)
        let showsDetail = Defaults[.showsLibraryDetails]
        let idealWidth = browserSize.width + (showsDetail ? detailSize.width + split.splitView.dividerThickness : 0)
        let width = min(idealWidth, NSScreen.main?.visibleFrame.width ?? idealWidth)
        let window = LuminareStyledWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: browserSize.height),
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

        // One split item keeps both detail columns mounted and under the same button's control.
        let detail = Self.item(size: detailSize) {
            DetailPaneView(store: viewer)
        }
        detail.minimumThickness = DetailPaneView.minimumWidth
        detail.canCollapseFromWindowResize = false
        detail.collapseBehavior = .preferResizingSplitViewWithFixedSiblings
        detail.isCollapsed = !showsDetail

        let content = ContentView(store: store) { [weak self] visible in
            self?.setDetailsVisible(visible)
        }
        let browser = Self.item(size: browserSize) { content }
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

    private func setDetailsVisible(_ visible: Bool) {
        let detail = split.splitViewItems[1]
        if !visible { viewer.send(.quickLookURLChanged(nil)) }
        let bounds = window?.screen?.visibleFrame

        // An animated split can leave the timeline's outline view in live resize
        // while SwiftUI dismantles it on a subsequent session change.
        detail.isCollapsed = !visible
        guard visible, let window, let bounds, !window.styleMask.contains(.fullScreen) else { return }
        window.layoutIfNeeded()
        var frame = window.frame
        frame.size.width = min(frame.width, bounds.width)
        frame.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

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

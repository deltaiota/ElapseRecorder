import AppKit
import ComposableArchitecture
import Defaults
import Luminare
import QuartzCore
import SwiftUI

/// LuminareWindow sizes itself to its content. The library needs the inverse: the
/// user sizes the window, and the inspector can grow it without squeezing the lists.
final class LibraryWindowController: NSWindowController, NSWindowDelegate {
    private(set) static var current: LibraryWindowController?

    private let split: NSSplitViewController
    private let viewer: StoreOf<ViewerFeature>
    private let trailing: NSLayoutConstraint
    private var detailWidth: CGFloat
    private var slide: Slide?
    private var slideTimer: Timer?

    private struct Slide {
        let compact: NSRect
        let expanded: NSRect
        let width: NSLayoutConstraint
        var start: NSRect
        var startedAt: CFTimeInterval
        var opening: Bool
        var target: NSRect { opening ? expanded : compact }
    }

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
        detailWidth = detailSize.width
        let showsDetail = Defaults[.showsLibraryDetails]
        let idealWidth = browserSize.width + (showsDetail ? detailSize.width + split.splitView.dividerThickness : 0)
        let width = min(idealWidth, NSScreen.main?.visibleFrame.width ?? idealWidth)
        let frame = NSRect(x: 0, y: 0, width: width, height: browserSize.height)
        let window = LuminareStyledWindow(
            contentRect: frame,
            styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        let container = NSView(frame: frame)
        let view = split.view
        trailing = view.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        super.init(window: window)
        window.delegate = self
        window.title = String(localized: "Elapse Recorder")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.tabbingMode = .disallowed
        window.isRestorable = false
        window.contentMinSize = NSSize(width: 520, height: 460)
        window.contentView = container
        container.wantsLayer = true
        container.clipsToBounds = true

        // A single material behind both hosts also covers the native divider's pixel column.
        let background = NSHostingView(rootView: Color.clear.luminareBackground())
        background.sizingOptions = []
        background.safeAreaRegions = []
        background.frame = container.bounds
        background.autoresizingMask = [.width, .height]
        container.addSubview(background, positioned: .below, relativeTo: nil)

        // One split item keeps both detail columns mounted and under the same button's control.
        let detail = Self.item(size: detailSize) {
            DetailPaneView(store: viewer)
        }
        detail.minimumThickness = DetailPaneView.minimumWidth
        detail.canCollapseFromWindowResize = false
        detail.collapseBehavior = .useConstraints
        detail.isCollapsed = !showsDetail

        let content = ContentView(store: store) { [weak self] visible, animated in
            self?.setDetailsVisible(visible, animated: animated)
        }
        let browser = Self.item(size: browserSize) { content }
        browser.minimumThickness = window.contentMinSize.width
        // Grow the workspace first, but yield to a divider drag (priority 490).
        browser.holdingPriority = .init(251)
        split.splitViewItems = [browser, detail]

        // Keep the traffic lights on the window's content view, outside the split view.
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view, positioned: .above, relativeTo: background)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            trailing,
        ])
        window.center()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { return nil }

    private func setDetailsVisible(_ visible: Bool, animated: Bool) {
        guard let window else { return }
        if !visible { viewer.send(.quickLookURLChanged(nil)) }
        let detail = split.splitViewItems[1]
        if window.styleMask.contains(.fullScreen) {
            if animated {
                let fade = CATransition()
                fade.duration = 0.2
                split.view.layer?.add(fade, forKey: "details")
            }
            detail.isCollapsed = !visible
            return
        }

        // Both the split and window animator proxies enter live resize. Dismantling
        // a SwiftUI table mid-resize can ask its destroyed view graph for another row.
        if var slide {
            slide.opening = visible
            slide.start = window.frame
            slide.startedAt = CACurrentMediaTime()
            self.slide = slide
        } else {
            slide = beginSlide(in: window, expanding: visible)
        }
        guard animated else { return finishSlide() }
        // A display link can stop mid-slide when its screen sleeps or disconnects.
        if slideTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60, target: self, selector: #selector(advanceSlide), userInfo: nil, repeats: true)
            slideTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    @objc
    private func advanceSlide(_: Timer) {
        guard let slide else { return }
        let progress = (CACurrentMediaTime() - slide.startedAt) / 0.2
        guard progress < 1 else { return finishSlide() }
        let eased = progress * progress * (3 - 2 * progress)
        var frame = slide.start
        frame.origin.x += ((slide.target.minX - frame.minX) * eased).rounded()
        frame.size.width += ((slide.target.width - frame.width) * eased).rounded()
        if frame != window?.frame { window?.setFrame(frame, display: true) }
    }

    private func finishSlide() {
        guard let slide else { return }
        slideTimer?.invalidate()
        slideTimer = nil
        self.slide = nil
        window?.setFrame(slide.target, display: true)
        split.splitViewItems[1].isCollapsed = !slide.opening
        slide.width.isActive = false
        trailing.isActive = true
    }

    private func beginSlide(in window: NSWindow, expanding: Bool) -> Slide {
        var compact = window.frame
        var expanded = window.frame
        let detail = split.splitViewItems[1]
        if expanding {
            expanded.size.width += detailWidth + split.splitView.dividerThickness
            if let bounds = window.screen?.visibleFrame {
                expanded.size.width = min(expanded.width, bounds.width)
                expanded.origin.x = max(bounds.minX, min(expanded.minX, bounds.maxX - expanded.width))
            }
        } else {
            detailWidth = detail.viewController.view.frame.width
            compact.size.width = split.splitViewItems[0].viewController.view.frame.width
        }
        let width = split.view.widthAnchor.constraint(equalToConstant: expanded.width)
        trailing.isActive = false
        width.isActive = true
        detail.isCollapsed = false
        window.layoutIfNeeded()
        return Slide(compact: compact, expanded: expanded, width: width, start: window.frame, startedAt: CACurrentMediaTime(), opening: expanding)
    }

    private static func item(size: NSSize, @ViewBuilder content: @escaping () -> some View) -> NSSplitViewItem {
        let host = NSHostingController(rootView: LuminareView(content: content)
            .frame(maxWidth: .infinity, maxHeight: .infinity))
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.view.setFrameSize(size)
        return NSSplitViewItem(viewController: host)
    }

    func windowWillStartLiveResize(_: Notification) { finishSlide() }
    func windowWillEnterFullScreen(_: Notification) { finishSlide() }

    func windowWillClose(_: Notification) {
        slideTimer?.invalidate()
        if viewer.export.phase == .preparing { viewer.send(.export(.cancelButtonTapped)) }
        viewer.send(.quickLookURLChanged(nil))
        Self.current = nil
    }
}

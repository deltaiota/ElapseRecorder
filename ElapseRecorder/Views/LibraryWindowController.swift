import AppKit
import ComposableArchitecture
import Defaults
import Luminare
import QuartzCore
import QuickLookUI
import SwiftUI

/// LuminareWindow sizes itself to its content. The library needs the inverse: the
/// user sizes the window, and the inspector can grow it without squeezing the lists.
final class LibraryWindowController: NSWindowController, NSWindowDelegate {
    private(set) static var current: LibraryWindowController?

    private let split: NSSplitViewController
    private var eventMonitor: Any?
    private let viewer: StoreOf<ViewerFeature>
    private let presentation = LibraryPresentation()
    private let trailing: NSLayoutConstraint
    private var detailWidth: CGFloat
    private var slide: Slide?
    private var slideTimer: Timer?
    private var persistenceTimer: Timer?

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

        let showsDetail = Defaults[.showsLibraryDetails]
        let defaultSize = showsDetail ? LibraryLayout.defaultExpandedSize : LibraryLayout.defaultCompactSize
        let proposedSize = CGSize(
            width: CGFloat(showsDetail ? Defaults[.libraryExpandedWindowWidth] : Defaults[.libraryCompactWindowWidth]),
            height: CGFloat(showsDetail ? Defaults[.libraryExpandedWindowHeight] : Defaults[.libraryCompactWindowHeight])
        )
        let availableSize = NSScreen.main?.visibleFrame.size ?? defaultSize
        let minimumSize = showsDetail ? LibraryLayout.expandedMinimumSize : LibraryLayout.compactMinimumSize
        let contentSize = LibraryLayout.constrainedContentSize(
            proposedSize,
            minimum: minimumSize,
            available: availableSize
        )
        let detailAvailableContentWidth = showsDetail ? contentSize.width : LibraryLayout.constrainedContentSize(
            CGSize(
                width: CGFloat(Defaults[.libraryExpandedWindowWidth]),
                height: CGFloat(Defaults[.libraryExpandedWindowHeight])
            ),
            minimum: LibraryLayout.expandedMinimumSize,
            available: availableSize
        ).width
        let detailWidth = LibraryLayout.constrainedDetailWidth(
            CGFloat(Defaults[.libraryDetailWidth]),
            availableContentWidth: detailAvailableContentWidth
        )
        self.detailWidth = detailWidth
        let dividerWidth = split.splitView.dividerThickness
        let browserWidth = showsDetail
            ? max(LibraryLayout.compactMinimumSize.width, contentSize.width - detailWidth - dividerWidth)
            : contentSize.width
        let browserSize = NSSize(width: browserWidth, height: contentSize.height)
        let detailSize = NSSize(width: detailWidth, height: contentSize.height)
        let frame = NSRect(origin: .zero, size: contentSize)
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
        window.autorecalculatesKeyViewLoop = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        ) { [weak self] event in
            self?.handleLibraryEvent(event) == true ? nil : event
        }
        window.title = String(localized: "Elapse Recorder")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.tabbingMode = .disallowed
        window.isRestorable = false
        window.contentMinSize = NSSize(
            width: min(minimumSize.width, availableSize.width),
            height: min(minimumSize.height, availableSize.height)
        )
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

        // One outer split item keeps both detail columns mounted and under the same button's control.
        let detail = Self.item(size: detailSize) { [presentation = self.presentation] in
            DetailPaneView(store: viewer, presentation: presentation)
        }
        detail.minimumThickness = LibraryLayout.detailMinimumWidth
        detail.canCollapseFromWindowResize = false
        detail.collapseBehavior = .useConstraints
        detail.isCollapsed = !showsDetail

        let content = ContentView(store: store, presentation: presentation) { [weak self] visible, animated in
            self?.setDetailsVisible(visible, animated: animated)
        }
        let browser = Self.item(size: browserSize) { content }
        browser.minimumThickness = LibraryLayout.compactMinimumSize.width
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
        container.layoutSubtreeIfNeeded()
        if showsDetail {
            split.splitView.setPosition(browserWidth, ofDividerAt: 0)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(splitViewDidResize(_:)),
            name: NSSplitView.didResizeSubviewsNotification,
            object: split.splitView
        )
        window.center()
        constrainWindowToCurrentScreen()
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { return nil }

    private func handleLibraryEvent(_ event: NSEvent) -> Bool {
        // AppKit dividers and the window controls don't inherit SwiftUI's disabled environment.
        if event.window === window, presentation.isShowingDialog || viewer.export.status != nil { return true }
        if event.window === window, event.type == .keyDown, event.charactersIgnoringModifiers == "\t" || event.charactersIgnoringModifiers == "\u{19}",
           event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
           viewer.export.phase == nil, window?.attachedSheet == nil,
           !(window?.firstResponder is NSText), presentation.focusedColumn != nil || window?.firstResponder === window
        {
            var columns: [LibraryPresentation.Column] = [.apps]
            if !viewer.sessions.isEmpty { columns.append(.sessions) }
            if !split.splitViewItems[1].isCollapsed {
                if viewer.sessionTimeline?.lanes.isEmpty == false { columns.append(.timeline) }
                if !viewer.galleryEntries.isEmpty { columns.append(.screenshots) }
            }
            return presentation.moveFocus(backwards: event.modifierFlags.contains(.shift), among: columns)
        }
        guard event.type == .keyDown, event.window is QLPreviewPanel, viewer.isPreviewing,
              event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
        // Quick Look only has one URL: adjacent frames may still need decoding from a segment.
        switch event.specialKey {
        case .leftArrow, .upArrow: viewer.send(.quickLookMoved(.previous))
        case .rightArrow, .downArrow: viewer.send(.quickLookMoved(.next))
        default: return false
        }
        return true
    }

    private func setDetailsVisible(_ visible: Bool, animated: Bool) {
        guard let window else { return }
        if !visible { viewer.send(.quickLookDismissed) }
        let detail = split.splitViewItems[1]
        if let slide {
            guard slide.opening != visible else { return }
        } else {
            guard detail.isCollapsed == visible else { return }
            persistCurrentLayout()
        }
        if window.styleMask.contains(.fullScreen) {
            if animated {
                let fade = CATransition()
                fade.duration = 0.2
                split.view.layer?.add(fade, forKey: "details")
            }
            detail.isCollapsed = !visible
            updateMinimumContentSize(showingDetails: visible)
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
        updateMinimumContentSize(showingDetails: slide.opening)
        persistCurrentLayout()
    }

    private func beginSlide(in window: NSWindow, expanding: Bool) -> Slide {
        var compact = window.frame
        var expanded = window.frame
        let detail = split.splitViewItems[1]
        if expanding {
            if let bounds = window.screen?.visibleFrame {
                expanded.size.width = LibraryLayout.constrainedContentSize(
                    CGSize(width: CGFloat(Defaults[.libraryExpandedWindowWidth]), height: expanded.height),
                    minimum: LibraryLayout.expandedMinimumSize,
                    available: bounds.size
                ).width
                expanded.origin.x = max(bounds.minX, min(expanded.minX, bounds.maxX - expanded.width))
            } else {
                expanded.size.width += detailWidth + split.splitView.dividerThickness
            }
            detailWidth = LibraryLayout.constrainedDetailWidth(
                CGFloat(Defaults[.libraryDetailWidth]),
                availableContentWidth: expanded.width
            )
        } else {
            let measuredWidth = detail.viewController.view.frame.width
            if measuredWidth > 0 {
                detailWidth = LibraryLayout.constrainedDetailWidth(
                    measuredWidth,
                    availableContentWidth: window.contentView?.bounds.width ?? window.frame.width
                )
            }
            if let bounds = window.screen?.visibleFrame {
                compact.size.width = LibraryLayout.constrainedContentSize(
                    CGSize(width: CGFloat(Defaults[.libraryCompactWindowWidth]), height: compact.height),
                    minimum: LibraryLayout.compactMinimumSize,
                    available: bounds.size
                ).width
                compact.origin.x = max(bounds.minX, min(compact.minX, bounds.maxX - compact.width))
            } else {
                compact.size.width = max(
                    split.splitViewItems[0].viewController.view.frame.width,
                    LibraryLayout.compactMinimumSize.width
                )
            }
            updateMinimumContentSize(showingDetails: false)
        }
        let width = split.view.widthAnchor.constraint(equalToConstant: expanded.width)
        trailing.isActive = false
        width.isActive = true
        detail.isCollapsed = false
        window.layoutIfNeeded()
        if expanding {
            let browserWidth = max(
                LibraryLayout.compactMinimumSize.width,
                expanded.width - detailWidth - split.splitView.dividerThickness
            )
            split.splitView.setPosition(browserWidth, ofDividerAt: 0)
            window.layoutIfNeeded()
        }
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

    private func updateMinimumContentSize(showingDetails: Bool) {
        guard let window else { return }
        let minimum = showingDetails ? LibraryLayout.expandedMinimumSize : LibraryLayout.compactMinimumSize
        let available = window.screen?.visibleFrame.size ?? minimum
        window.contentMinSize = NSSize(
            width: min(minimum.width, available.width),
            height: min(minimum.height, available.height)
        )
    }

    private func persistCurrentLayout() {
        guard
            slide == nil,
            let window,
            !window.styleMask.contains(.fullScreen),
            let contentSize = window.contentView?.bounds.size,
            contentSize.width > 0,
            contentSize.height > 0
        else { return }

        let detail = split.splitViewItems[1]
        if detail.isCollapsed {
            Defaults[.libraryCompactWindowWidth] = Double(contentSize.width)
            Defaults[.libraryCompactWindowHeight] = Double(contentSize.height)
        } else {
            let measuredWidth = detail.viewController.view.frame.width
            if measuredWidth > 0 {
                detailWidth = LibraryLayout.constrainedDetailWidth(
                    measuredWidth,
                    availableContentWidth: contentSize.width
                )
            }
            Defaults[.libraryExpandedWindowWidth] = Double(contentSize.width)
            Defaults[.libraryExpandedWindowHeight] = Double(contentSize.height)
            Defaults[.libraryDetailWidth] = Double(detailWidth)
        }
    }

    private func schedulePersistence() {
        guard slide == nil, window?.styleMask.contains(.fullScreen) == false else { return }
        persistenceTimer?.invalidate()
        let timer = Timer(
            timeInterval: 0.2,
            target: self,
            selector: #selector(flushPersistence(_:)),
            userInfo: nil,
            repeats: false
        )
        persistenceTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc
    private func flushPersistence(_: Timer) {
        persistenceTimer = nil
        persistCurrentLayout()
    }

    @objc
    private func splitViewDidResize(_: Notification) {
        guard
            slide == nil,
            window?.isVisible == true,
            !split.splitViewItems[1].isCollapsed
        else { return }
        let measuredWidth = split.splitViewItems[1].viewController.view.frame.width
        if measuredWidth > 0 {
            detailWidth = LibraryLayout.constrainedDetailWidth(
                measuredWidth,
                availableContentWidth: window?.contentView?.bounds.width ?? measuredWidth
            )
        }
        schedulePersistence()
    }

    private func constrainWindowToCurrentScreen() {
        guard
            let window,
            !window.styleMask.contains(.fullScreen),
            let bounds = window.screen?.visibleFrame
        else { return }
        var frame = window.frame
        frame.size.width = min(frame.width, bounds.width)
        frame.size.height = min(frame.height, bounds.height)
        frame.origin.x = max(bounds.minX, min(frame.minX, bounds.maxX - frame.width))
        frame.origin.y = max(bounds.minY, min(frame.minY, bounds.maxY - frame.height))
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        !presentation.isShowingDialog && viewer.export.status == nil
    }

    func windowWillStartLiveResize(_: Notification) { finishSlide() }
    func windowDidResize(_: Notification) { schedulePersistence() }
    func windowDidEndLiveResize(_: Notification) { persistCurrentLayout() }
    func windowWillEnterFullScreen(_: Notification) { finishSlide() }

    func windowDidExitFullScreen(_: Notification) {
        updateMinimumContentSize(showingDetails: !split.splitViewItems[1].isCollapsed)
        constrainWindowToCurrentScreen()
    }

    func windowDidChangeScreen(_: Notification) {
        updateMinimumContentSize(showingDetails: !split.splitViewItems[1].isCollapsed)
        constrainWindowToCurrentScreen()
    }

    func windowWillClose(_: Notification) {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        persistCurrentLayout()
        slideTimer?.invalidate()
        persistenceTimer?.invalidate()
        NotificationCenter.default.removeObserver(
            self,
            name: NSSplitView.didResizeSubviewsNotification,
            object: split.splitView
        )
        if viewer.export.phase == .preparing { viewer.send(.export(.cancelButtonTapped)) }
        viewer.send(.quickLookDismissed)
        Self.current = nil
    }
}

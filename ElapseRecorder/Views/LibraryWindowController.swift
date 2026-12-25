import AppKit
import ComposableArchitecture
import Luminare
import QuickLookUI
import SwiftUI

/// Unlike a content-sized LuminareWindow, the library keeps the user's frame across pages.
final class LibraryWindowController: NSWindowController, NSWindowDelegate {
    private(set) static var current: LibraryWindowController?

    private let viewer: StoreOf<ViewerFeature>
    private let presentation = LibraryPresentation()
    private var eventMonitor: Any?

    static func show(store: StoreOf<AppFeature>) {
        if current == nil {
            current = LibraryWindowController(store: store)
        }
        NSApp.activate()
        current?.showWindow(nil)
    }

    private init(store: StoreOf<AppFeature>) {
        viewer = store.scope(state: \.viewer, action: \.viewer)
        let frame = NSRect(origin: .zero, size: LibraryLayout.defaultSize)
        let window = LuminareStyledWindow(
            contentRect: frame,
            styleMask: [.titled, .fullSizeContentView, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        super.init(window: window)
        window.delegate = self
        window.autorecalculatesKeyViewLoop = true
        window.title = String(localized: "Elapse Recorder")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.tabbingMode = .disallowed
        window.isRestorable = false

        // Luminare places the traffic lights on the content view, outside SwiftUI's hierarchy.
        let container = NSView(frame: frame)
        let host = NSHostingView(rootView: LuminareView { [presentation] in
            AppView(store: store, presentation: presentation)
        }.luminareBackground())
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        window.contentView = container
        window.center()
        window.setFrameAutosaveName("ElapseRecorderLibrary")
        fitWindowToScreen()

        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        ) { [weak self] event in
            self?.handleLibraryEvent(event) == true ? nil : event
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { return nil }

    private func handleLibraryEvent(_ event: NSEvent) -> Bool {
        // The window controls don't inherit SwiftUI's disabled environment.
        if event.window === window, presentation.isShowingDialog || viewer.export.status != nil { return true }
        if event.window === window, event.type == .keyDown, event.charactersIgnoringModifiers == "\t" || event.charactersIgnoringModifiers == "\u{19}",
           event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
           viewer.export.phase == nil, window?.attachedSheet == nil,
           !(window?.firstResponder is NSText), presentation.focusedColumn != nil || window?.firstResponder === window
        {
            let backwards = event.modifierFlags.contains(.shift) || event.charactersIgnoringModifiers == "\u{19}"
            return presentation.moveFocus(in: viewer.state, backwards: backwards)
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

    private func fitWindowToScreen() {
        guard let window, !window.styleMask.contains(.fullScreen), let bounds = window.screen?.visibleFrame else { return }
        let frame = LibraryLayout.fittedFrame(window.frame, in: bounds)
        window.contentMinSize = LibraryLayout.minimumSize(in: bounds.size)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        !presentation.isShowingDialog && viewer.export.status == nil
    }

    func windowDidExitFullScreen(_: Notification) { fitWindowToScreen() }
    func windowDidChangeScreen(_: Notification) { fitWindowToScreen() }

    func windowWillClose(_: Notification) {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        if viewer.export.phase == .preparing { viewer.send(.export(.cancelButtonTapped)) }
        viewer.send(.sessionListSelectionChanged(nil))
        Self.current = nil
    }
}

enum LibraryLayout {
    static let sidebarWidth: CGFloat = 230
    static let sessionsWidth: CGFloat = 320
    static let defaultSize = CGSize(width: sidebarWidth + sessionsWidth + 630, height: 660)

    static func minimumSize(in screen: CGSize) -> CGSize {
        CGSize(width: min(sidebarWidth + sessionsWidth + 370, screen.width), height: min(460, screen.height))
    }

    static func fittedFrame(_ proposed: CGRect, in screen: CGRect) -> CGRect {
        let minimum = minimumSize(in: screen.size)
        // A saved two-column frame can be too narrow to restore a useful third column.
        let width = min(screen.width, proposed.width < minimum.width ? defaultSize.width : proposed.width)
        let height = min(screen.height, max(minimum.height, proposed.height))
        return CGRect(
            x: max(screen.minX, min(proposed.minX, screen.maxX - width)),
            y: max(screen.minY, min(proposed.minY, screen.maxY - height)),
            width: width, height: height
        )
    }
}

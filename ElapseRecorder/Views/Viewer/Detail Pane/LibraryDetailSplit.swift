import AppKit
import Defaults
import Luminare
import SwiftUI

/// Shared dimensions for the library window and its detail workspace.
///
/// Keeping these outside the generic split view lets AppKit and SwiftUI enforce
/// the same constraints without depending on `DetailPaneView`'s implementation.
enum LibraryLayout {
    static let compactMinimumSize = CGSize(width: 520, height: 460)
    static let defaultCompactSize = CGSize(width: 580, height: 660)

    static let timelineMinimumWidth: CGFloat = 240
    static let timelineDefaultWidth: CGFloat = 288
    static let timelineMaximumWidth: CGFloat = 360
    static let galleryMinimumWidth: CGFloat = 260
    static let detailDividerWidth: CGFloat = 1
    static let detailMinimumWidth = timelineMinimumWidth + detailDividerWidth + galleryMinimumWidth
    static let defaultDetailWidth: CGFloat = 729
    static let outerDividerWidth: CGFloat = 1

    static var expandedMinimumSize: CGSize {
        CGSize(
            width: compactMinimumSize.width + outerDividerWidth + detailMinimumWidth,
            height: compactMinimumSize.height
        )
    }

    static var defaultExpandedSize: CGSize {
        CGSize(
            width: defaultCompactSize.width + outerDividerWidth + defaultDetailWidth,
            height: defaultCompactSize.height
        )
    }

    static func constrainedContentSize(
        _ proposed: CGSize,
        minimum: CGSize,
        available: CGSize
    ) -> CGSize {
        CGSize(
            width: constrainedDimension(
                proposed.width,
                fallback: minimum.width,
                minimum: min(minimum.width, available.width),
                maximum: available.width
            ),
            height: constrainedDimension(
                proposed.height,
                fallback: minimum.height,
                minimum: min(minimum.height, available.height),
                maximum: available.height
            )
        )
    }

    static func constrainedDetailWidth(_ proposed: CGFloat, availableContentWidth: CGFloat) -> CGFloat {
        let maximum = max(
            detailMinimumWidth,
            availableContentWidth - compactMinimumSize.width - outerDividerWidth
        )
        return constrainedDimension(
            proposed,
            fallback: defaultDetailWidth,
            minimum: detailMinimumWidth,
            maximum: maximum
        )
    }

    static func constrainedTimelineWidth(_ proposed: CGFloat) -> CGFloat {
        constrainedDimension(
            proposed,
            fallback: timelineDefaultWidth,
            minimum: timelineMinimumWidth,
            maximum: timelineMaximumWidth
        )
    }

    private static func constrainedDimension(
        _ proposed: CGFloat,
        fallback: CGFloat,
        minimum: CGFloat,
        maximum: CGFloat
    ) -> CGFloat {
        let value = proposed.isFinite && proposed > 0 ? proposed : fallback
        let upperBound = max(minimum, maximum)
        return min(max(value, minimum), upperBound)
    }
}

/// HSplitView redistributes an ideal width on every resize. AppKit lets us distinguish a
/// deliberate divider drag from temporarily making space for the minimum gallery width.
struct LibraryDetailSplit<Timeline: View, Gallery: View>: NSViewRepresentable {
    @ViewBuilder let timeline: Timeline
    @ViewBuilder let gallery: Gallery

    func makeCoordinator() -> Coordinator {
        Coordinator(timeline: timeline, gallery: gallery)
    }

    func makeNSView(context: Context) -> NSSplitView {
        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.addArrangedSubview(context.coordinator.timeline)
        split.addArrangedSubview(context.coordinator.gallery)
        split.delegate = context.coordinator
        return split
    }

    func updateNSView(_: NSSplitView, context: Context) {
        let blocked = !context.environment.isEnabled
        context.coordinator.timeline.rootView = Column(content: timeline, blocked: blocked)
        context.coordinator.gallery.rootView = Column(content: gallery, blocked: blocked)
    }

    struct Column<Content: View>: View {
        let content: Content
        var blocked = false

        var body: some View {
            LuminareView { content.focusSection() }
                .libraryBackgroundBlocked(blocked)
        }
    }

    final class Coordinator: NSObject, NSSplitViewDelegate {
        let timeline: NSHostingView<Column<Timeline>>
        let gallery: NSHostingView<Column<Gallery>>
        private var preferredWidth = LibraryLayout.constrainedTimelineWidth(Defaults[.libraryTimelineWidth])

        init(timeline: Timeline, gallery: Gallery) {
            self.timeline = Self.host(timeline)
            self.gallery = Self.host(gallery)
        }

        private static func host<Content: View>(_ content: Content) -> NSHostingView<Column<Content>> {
            let host = NSHostingView(rootView: Column(content: content))
            host.sizingOptions = []
            host.safeAreaRegions = []
            return host
        }

        func splitView(_: NSSplitView, constrainMinCoordinate proposed: CGFloat, ofSubviewAt _: Int) -> CGFloat {
            max(proposed, LibraryLayout.timelineMinimumWidth)
        }

        func splitView(_: NSSplitView, constrainMaxCoordinate proposed: CGFloat, ofSubviewAt _: Int) -> CGFloat {
            min(proposed - LibraryLayout.galleryMinimumWidth, LibraryLayout.timelineMaximumWidth)
        }

        func splitView(_: NSSplitView, constrainSplitPosition position: CGFloat, ofSubviewAt _: Int) -> CGFloat {
            let width = LibraryLayout.constrainedTimelineWidth(position)
            if width != preferredWidth {
                preferredWidth = width
                Defaults[.libraryTimelineWidth] = width
            }
            return width
        }

        func splitView(_ split: NSSplitView, resizeSubviewsWithOldSize _: NSSize) {
            let width = max(0, split.bounds.width - split.dividerThickness)
            let left = min(preferredWidth, max(0, width - LibraryLayout.galleryMinimumWidth))
            timeline.frame = NSRect(x: 0, y: 0, width: left, height: split.bounds.height)
            gallery.frame = NSRect(x: left + split.dividerThickness, y: 0, width: width - left, height: split.bounds.height)
        }
    }
}

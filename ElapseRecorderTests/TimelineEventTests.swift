@testable import ElapseRecorder
import Foundation
import XCTest

final class TimelineEventTests: XCTestCase {
    func testEventsOrderOverlappingSegmentsByTimestampThenWindowNumber() throws {
        let sessionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let firstWindowID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000101"))
        let secondWindowID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000102"))
        let firstSegmentID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000201"))
        let secondSegmentID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000202"))
        let beforeMidnight = Date(timeIntervalSince1970: 1_735_689_540)
        let afterMidnight = beforeMidnight.addingTimeInterval(120)

        let timeline = SessionTimeline(
            sessionID: sessionID,
            startedAt: beforeMidnight,
            endedAt: afterMidnight.addingTimeInterval(60),
            lanes: [
                WindowLane(
                    windowID: secondWindowID,
                    displayNumber: 2,
                    systemWindowID: 2,
                    bornAt: afterMidnight,
                    diedAt: afterMidnight.addingTimeInterval(50),
                    segments: [
                        WindowTitleSegment(
                            id: secondSegmentID,
                            title: "B",
                            startedAt: afterMidnight,
                            endedAt: afterMidnight.addingTimeInterval(50),
                            screenshotCount: 1
                        ),
                    ],
                    screenshotCount: 1
                ),
                WindowLane(
                    windowID: firstWindowID,
                    displayNumber: 1,
                    systemWindowID: 1,
                    bornAt: afterMidnight,
                    diedAt: afterMidnight.addingTimeInterval(40),
                    segments: [
                        WindowTitleSegment(
                            id: firstSegmentID,
                            title: "A",
                            startedAt: afterMidnight,
                            endedAt: afterMidnight.addingTimeInterval(40),
                            screenshotCount: 1
                        ),
                    ],
                    screenshotCount: 1
                ),
            ],
            unavailableSpans: []
        )

        XCTAssertEqual(
            TimelineEvent.events(in: timeline).map(\.id),
            [
                .segment(windowID: firstWindowID, segmentID: firstSegmentID),
                .segment(windowID: secondWindowID, segmentID: secondSegmentID),
                .sessionEnd(sessionID),
            ]
        )
    }

    func testDocumentTitlesKeepOrdinaryPercentagesAndNamesContainingAtSigns() {
        let canvas = WindowTitleRules(bundleIdentifier: "com.canva.affinity")
        for title in ["Progress 50%", "Art @ 50% off", "100% @ Home", "Studio @ 50%.png", "A @ 50% [Layer 2]", "A @ 50% [Layer 20%]", "A @ 50%（版本 2 草稿）"] {
            XCTAssertEqual(canvas.match(title).label, title)
        }
        XCTAssertEqual(canvas.match("Poster @ Home @ 42.5%").label, "Poster @ Home")
        XCTAssertEqual(canvas.match("Price @ 50% @ 100%").label, "Price @ 50%")
        XCTAssertEqual(canvas.match("Poster　＠ ７５，５％").label, "Poster")
        XCTAssertEqual(canvas.match("Poster（定稿） （75,5％）").label, "Poster（定稿） （75,5％）")
        XCTAssertEqual(canvas.match("Poster @ 25% *").label, "Poster")
        XCTAssertEqual(canvas.match("Poster @ 25%)").label, "Poster @ 25%)")
        XCTAssertEqual(canvas.match("Poster (25%").label, "Poster (25%")
    }

    func testEditorDecorationsAreSpecificToTheirAppAndKeepDocumentDetails() {
        let text = WindowTitleRules(bundleIdentifier: "com.example.TextApp")
        let krita = WindowTitleRules(bundleIdentifier: "org.krita")
        for suffix in [" (513.2 MiB) *", " (1,024.0 MiB)", " (1,1 GiB) *", " (1 024,2 KiB)", "*", " *"] {
            let title = "Drawing (2026).kra" + suffix
            XCTAssertEqual(krita.match(title).label, "Drawing (2026).kra")
            XCTAssertEqual(text.match(title).label, title)
        }
        XCTAssertEqual(krita.match("A.kra (Recovered) (1.2 GiB) *").label, "A.kra (Recovered)")
        XCTAssertEqual(krita.match("Brushes (2026) *").label, "Brushes (2026)")
        XCTAssertEqual(krita.match("[Untitled]  (1.2 MiB) *").label, "[Untitled]")
        XCTAssertEqual(krita.match("Budget (20 MiB).kra").label, "Budget (20 MiB).kra")

        let blender = WindowTitleRules(bundleIdentifier: "org.blenderfoundation.blender")
        XCTAssertEqual(blender.match("* Scene - Blender 5.0").label, "Scene - Blender 5.0")
        XCTAssertEqual(blender.match("*Scene").label, "*Scene")
        XCTAssertEqual(text.match("* Scene - Blender 5.0").label, "* Scene - Blender 5.0")
        XCTAssertEqual(text.match("Rendering: 8/12").label, "Rendering: 8/12")
    }

    func testCanvasMetadataDoesNotHideLayerOrVersionTextInAName() {
        let affinity = WindowTitleRules(bundleIdentifier: "com.seriflabs.affinityphoto2")
        XCTAssertEqual(affinity.match("V2 (75%) @ 200% [Loading 45%]").label, "V2 (75%)")
        XCTAssertEqual(affinity.match("Image @ 50% (Loading 2 documents)").label, "Image")
        XCTAssertEqual(affinity.match("Image (Loading 2 documents)").label, "Image (Loading 2 documents)")
        XCTAssertEqual(affinity.match("Exporting (30%)").label, "Exporting")
        XCTAssertEqual(affinity.match("Export plan (30%)").label, "Export plan (30%)")
        let photoshop = WindowTitleRules(bundleIdentifier: "com.adobe.Photoshop")
        XCTAssertEqual(photoshop.match("Scene (blue).psd @ 25% (Layer 2, RGB/8*)").label, "Scene (blue).psd")
        XCTAssertEqual(photoshop.match("Scene.psd @ 8,3% (CMYK/16) *").label, "Scene.psd")
        XCTAssertEqual(photoshop.match("Scene.psd @ 25% (Layer 2)").label, "Scene.psd @ 25% (Layer 2)")
        let drawing = WindowTitleRules(bundleIdentifier: "com.example.Drawing")
        let title = "Illustration* (2453 x 1433px 72dpi 100.0% RGB/sRGB IEC61966-2.1) - CLIP STUDIO PAINT EX"
        XCTAssertEqual(drawing.match(title).label, "Illustration")
        XCTAssertEqual(drawing.match("Illustration (2025) - CLIP STUDIO PAINT EX").label, "Illustration (2025) - CLIP STUDIO PAINT EX")
    }

    func testTimelineMarksOnlyDateChangesIncludingBeforeTheFirstWindow() {
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_735_689_600))
        let start = midnight.addingTimeInterval(-60)
        let end = midnight.addingTimeInterval(60)
        let window = WindowLane(windowID: UUID(), displayNumber: 1, systemWindowID: 1, bornAt: midnight,
                                diedAt: end, segments: [], screenshotCount: 1)
        var timeline = SessionTimeline(sessionID: UUID(), startedAt: start, endedAt: end, lanes: [window], unavailableSpans: [])

        XCTAssertEqual(TimelineEvent.events(in: timeline).map(\.startsDay), [true, false])
        timeline.unavailableSpans = [.init(startedAt: start, endedAt: midnight)]
        XCTAssertEqual(TimelineEvent.events(in: timeline).map(\.startsDay), [false, true, false])
    }

    func testSimultaneousWindowsStartOnlyAtTheirOwnNodesAndStayConnectedAcrossTiedRows() throws {
        let start = Date(timeIntervalSince1970: 100)
        let end = start.addingTimeInterval(10)
        let lanes = (1 ... 2).map { number in
            WindowLane(windowID: UUID(), displayNumber: number, systemWindowID: number, bornAt: start, diedAt: end,
                       segments: [start, end, end].map { date in
                           WindowTitleSegment(id: UUID(), title: "Draft", startedAt: date, endedAt: end, screenshotCount: 1)
                       }, screenshotCount: 3)
        }
        let timeline = SessionTimeline(sessionID: UUID(), startedAt: start, endedAt: end, lanes: lanes, unavailableSpans: [])
        let events = TimelineEvent.events(in: timeline)
        let tracks = TimelineEvent.tracks(for: lanes, events: events)
        let first = try XCTUnwrap(tracks.first)
        let second = try XCTUnwrap(tracks.last)
        XCTAssertEqual(events.map { $0.visibleRange(of: first) }, [0.5 ... 1, 0 ... 1, 0 ... 1, 0 ... 0.5, nil, nil, nil])
        XCTAssertEqual(events.map { $0.visibleRange(of: second) }, [nil, 0.5 ... 1, 0 ... 1, 0 ... 1, 0 ... 1, 0 ... 0.5, nil])
    }

    func testTrackEndsOnlyOnceWhenAnotherWindowAndAnOutageShareItsEndTime() throws {
        let start = Date(timeIntervalSince1970: 100)
        let change = start.addingTimeInterval(10)
        let end = start.addingTimeInterval(30)
        let lanes = [
            WindowLane(windowID: UUID(), displayNumber: 1, systemWindowID: 1, bornAt: start, diedAt: change, segments: [], screenshotCount: 1),
            WindowLane(windowID: UUID(), displayNumber: 2, systemWindowID: 2, bornAt: change, diedAt: end, segments: [], screenshotCount: 1),
        ]
        let timeline = SessionTimeline(sessionID: UUID(), startedAt: start, endedAt: end, lanes: lanes,
                                       unavailableSpans: [.init(startedAt: change, endedAt: change.addingTimeInterval(10))])
        let events = TimelineEvent.events(in: timeline)
        let tracks = TimelineEvent.tracks(for: lanes, events: events)
        let first = try XCTUnwrap(tracks.first)
        let second = try XCTUnwrap(tracks.last)
        XCTAssertEqual(events.map { $0.visibleRange(of: first) }, [0.5 ... 1, 0 ... 0.5, nil, nil])
        XCTAssertEqual(events.map { $0.visibleRange(of: second) }, [nil, 0.5 ... 1, 0 ... 1, 0 ... 0.5])
        XCTAssertEqual(events.map(\.unavailableFraction), [0, 0, 0.75, 0])
    }

    func testEventsMergeUnavailableSpansAndDiscardEmptySpans() throws {
        let sessionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let start = Date(timeIntervalSince1970: 100)
        let timeline = SessionTimeline(
            sessionID: sessionID,
            startedAt: start,
            endedAt: Date(timeIntervalSince1970: 140),
            lanes: [],
            unavailableSpans: [
                TimeSpan(startedAt: Date(timeIntervalSince1970: 90), endedAt: Date(timeIntervalSince1970: 105)),
                TimeSpan(startedAt: Date(timeIntervalSince1970: 103), endedAt: Date(timeIntervalSince1970: 110)),
                TimeSpan(startedAt: Date(timeIntervalSince1970: 110), endedAt: Date(timeIntervalSince1970: 120)),
                TimeSpan(startedAt: Date(timeIntervalSince1970: 130), endedAt: Date(timeIntervalSince1970: 130)),
            ]
        )

        let events = TimelineEvent.events(in: timeline)

        XCTAssertEqual(events.map(\.id), [
            .gap(startedAt: start),
            .sessionEnd(sessionID),
        ])
        guard case let .gap(startedAt, endedAt) = events[0].kind else {
            return XCTFail("Expected a merged gap event")
        }
        XCTAssertEqual(startedAt, start)
        XCTAssertEqual(endedAt, Date(timeIntervalSince1970: 120))
    }

    func testGapExtendingAcrossTitlesKeepsItsScrollAnchorAndEndsWithinTheRightRow() {
        let start = Date(timeIntervalSince1970: 100)
        let window = UUID()
        let title = WindowTitleSegment(id: UUID(), title: "Draft", startedAt: start.addingTimeInterval(4),
                                       endedAt: start.addingTimeInterval(12), screenshotCount: 2)
        let lane = WindowLane(windowID: window, displayNumber: 1, systemWindowID: 1, bornAt: title.startedAt,
                              diedAt: title.endedAt, segments: [title], screenshotCount: 2)
        var timeline = SessionTimeline(sessionID: UUID(), startedAt: start, endedAt: nil, lanes: [lane],
                                       unavailableSpans: [.init(startedAt: start, endedAt: start.addingTimeInterval(3))])
        let before = TimelineEvent.events(in: timeline)
        XCTAssertNil(before[1].unavailableUntil)
        timeline.unavailableSpans[0].endedAt = start.addingTimeInterval(7)
        let after = TimelineEvent.events(in: timeline)
        XCTAssertEqual(before[0].id, after[0].id)
        XCTAssertEqual(after[0].intervalEnd, title.startedAt)
        XCTAssertEqual(after[1].unavailableUntil, start.addingTimeInterval(7))
        XCTAssertEqual(after[1].intervalEnd, title.endedAt)
    }

    func testEventsKeepUntitledSegmentAndWindowWithoutSegmentsAddressable() throws {
        let sessionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000003"))
        let untitledWindowID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000301"))
        let emptyWindowID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000302"))
        let segmentID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000401"))
        let start = Date(timeIntervalSince1970: 200)
        let segment = WindowTitleSegment(
            id: segmentID,
            title: nil,
            startedAt: start,
            endedAt: start.addingTimeInterval(0.1),
            screenshotCount: 1
        )
        let timeline = SessionTimeline(
            sessionID: sessionID,
            startedAt: start,
            endedAt: nil,
            lanes: [
                WindowLane(
                    windowID: untitledWindowID,
                    displayNumber: 1,
                    systemWindowID: 1,
                    bornAt: start,
                    diedAt: segment.endedAt,
                    segments: [segment],
                    screenshotCount: 1
                ),
                WindowLane(
                    windowID: emptyWindowID,
                    displayNumber: 2,
                    systemWindowID: 2,
                    bornAt: start.addingTimeInterval(1),
                    diedAt: start.addingTimeInterval(2),
                    segments: [],
                    screenshotCount: 0
                ),
            ],
            unavailableSpans: []
        )

        let events = TimelineEvent.events(in: timeline)

        XCTAssertEqual(events.map(\.id), [
            .segment(windowID: untitledWindowID, segmentID: segmentID),
            .window(emptyWindowID),
        ])
        guard case let .segment(windowID, _, projectedSegment) = events[0].kind else {
            return XCTFail("Expected an untitled segment event")
        }
        XCTAssertEqual(windowID, untitledWindowID)
        XCTAssertNil(projectedSegment.title)
    }
}

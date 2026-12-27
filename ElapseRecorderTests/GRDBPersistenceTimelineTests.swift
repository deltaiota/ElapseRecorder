@testable import ElapseRecorder
import Foundation
import XCTest

final class GRDBPersistenceTimelineTests: GRDBPersistenceTestCase {
    @MainActor
    func testSessionTimelineAssemblesLanesSegmentsAndUnavailableSpans() async throws {
        let client = try temporaryClient()

        let session = try CaptureSession(
            id: uuid("00000000-0000-0000-0000-000000000601"),
            bundleIdentifier: "com.example.TextApp",
            displayName: "Text App",
            processIdentifier: 601,
            startedAt: Date(timeIntervalSince1970: 100)
        )
        try await client.openSession(session)

        let firstObservation = try WindowTitleObservation(
            id: uuid("00000000-0000-0000-0000-000000000701"),
            title: "Untitled",
            observedAt: Date(timeIntervalSince1970: 110)
        )
        let secondObservation = try WindowTitleObservation(
            id: uuid("00000000-0000-0000-0000-000000000702"),
            title: "Notes.txt",
            observedAt: Date(timeIntervalSince1970: 150)
        )
        let window = try MonitoredWindow(
            id: uuid("00000000-0000-0000-0000-000000000603"),
            sessionID: session.id,
            systemWindowID: 700,
            displayNumber: 1,
            label: "Untitled",
            firstSeenAt: Date(timeIntervalSince1970: 110),
            lastSeenAt: Date(timeIntervalSince1970: 200),
            titleHistory: [firstObservation, secondObservation]
        )
        try await client.upsertWindow(window)

        // The frame at the title change belongs only to the new title. The final frame
        // completed after the last window enumeration and must remain in the segment.
        for (index, capturedAt) in [110, 130, 150, 160, 201].enumerated() {
            let screenshot = try ScreenshotRecord(
                id: uuid("00000000-0000-0000-0000-00000000080\(index)"),
                windowID: window.id,
                sessionID: session.id,
                capturedAt: Date(timeIntervalSince1970: TimeInterval(capturedAt)),
                fileURL: URL(filePath: "/tmp/shot-\(index).heic"),
                fileSizeBytes: 10
            )
            try await client.recordScreenshot(screenshot)
        }

        let unavailable = try CaptureUnavailableRecord(
            id: uuid("00000000-0000-0000-0000-000000000901"),
            sessionID: session.id,
            startedAt: Date(timeIntervalSince1970: 200),
            endedAt: Date(timeIntervalSince1970: 210),
            reason: .windowMinimized
        )
        try await client.recordCaptureUnavailable(unavailable)

        let timeline = try await client.sessionTimeline(session.id)

        XCTAssertEqual(timeline.startedAt, Date(timeIntervalSince1970: 100))
        XCTAssertNil(timeline.endedAt)
        XCTAssertEqual(timeline.unavailableSpans, [
            TimeSpan(startedAt: Date(timeIntervalSince1970: 200), endedAt: Date(timeIntervalSince1970: 210)),
        ])

        let lane = try XCTUnwrap(timeline.lanes.first)
        XCTAssertEqual(timeline.lanes.count, 1)
        XCTAssertEqual(lane.windowID, window.id)
        XCTAssertEqual(lane.displayNumber, 1)
        XCTAssertEqual(lane.bornAt, Date(timeIntervalSince1970: 110))
        XCTAssertEqual(lane.diedAt, Date(timeIntervalSince1970: 201))
        XCTAssertEqual(lane.screenshotCount, 5)

        XCTAssertEqual(lane.segments.map(\.title), ["Untitled", "Notes.txt"])
        XCTAssertEqual(lane.segments.map(\.id), [firstObservation.id, secondObservation.id])
        XCTAssertEqual(
            lane.segments.map(\.startedAt),
            [Date(timeIntervalSince1970: 110), Date(timeIntervalSince1970: 150)]
        )
        XCTAssertEqual(
            lane.segments.map(\.endedAt),
            [Date(timeIntervalSince1970: 150), Date(timeIntervalSince1970: 201)]
        )
        XCTAssertEqual(lane.segments.map(\.screenshotCount), [2, 3])
        for segment in lane.segments {
            let query = FrameQuery(scope: .window(sessionID: session.id, windowID: window.id),
                                   capturedAt: segment.startedAt ... segment.endedAt, includesEnd: segment.includesEnd)
            let page = try await client.framePage(query, .first, 10)
            let snapshot = try await client.frameQuerySnapshot(query)
            XCTAssertEqual(page.frames.count, segment.screenshotCount)
            XCTAssertEqual(snapshot.count, segment.screenshotCount)
            XCTAssertTrue(page.frames.allSatisfy { query.matches($0, bundleIdentifier: session.bundleIdentifier) })
        }
    }

    func testContinuousZoomChangesExportTogetherWithoutCrossingDocumentsOrWindows() async throws {
        let client = try temporaryClient()
        let start = Date(timeIntervalSince1970: 100)
        let session = CaptureSession(id: UUID(), bundleIdentifier: "com.canva.affinity", displayName: "Affinity",
                                     processIdentifier: 7, startedAt: start)
        try await client.openSession(session)
        let changes = [
            (0, "Affinity - Poster @ 25%"), (1, "Affinity - Poster @ 66.7%"),
            (3, "Affinity - Poster @ 90% [正在加载 40%]"), (4, "Affinity - Poster @ 90%（正在加载 2 个文档）"),
            (5, "Affinity - Cover @ 90%"), (6, "Affinity - Poster @ 100%"), (7, "Affinity - Poster @ 75,5%"),
        ].map { offset, title in
            WindowTitleObservation(id: UUID(), title: title, observedAt: start.addingTimeInterval(Double(offset)))
        }
        let window = MonitoredWindow(id: UUID(), sessionID: session.id, systemWindowID: 1, displayNumber: 1,
                                     label: changes[0].title, firstSeenAt: start, lastSeenAt: start.addingTimeInterval(7), titleHistory: changes)
        try await client.upsertWindow(window)
        let other = MonitoredWindow(id: UUID(), sessionID: session.id, systemWindowID: 2, displayNumber: 2,
                                    label: changes[0].title, firstSeenAt: start, lastSeenAt: start.addingTimeInterval(3))
        try await client.upsertWindow(other)
        for index in 0 ... 9 {
            try await client.recordScreenshot(.init(
                id: UUID(), windowID: index == 9 ? other.id : window.id, sessionID: session.id,
                capturedAt: start.addingTimeInterval(index == 9 ? 3 : Double(index)),
                fileURL: URL(filePath: "/tmp/zoom-\(index).heic"), fileSizeBytes: 1
            ))
        }

        let timeline = try await client.sessionTimeline(session.id)
        let lane = try XCTUnwrap(timeline.lanes.first)
        XCTAssertEqual(lane.segments.map(\.title), ["Affinity - Poster", "Affinity - Cover", "Affinity - Poster"])
        XCTAssertEqual(lane.segments.map(\.id), [changes[0].id, changes[4].id, changes[5].id])
        XCTAssertEqual(lane.segments.map(\.screenshotCount), [5, 1, 3])
        XCTAssertEqual(lane.segments.map(\.includesEnd), [false, false, true])
        XCTAssertEqual(timeline.lanes.last?.segments.first?.title, "Affinity - Poster")
        let windows = try await client.windows(session.id)
        XCTAssertEqual(windows.map(\.label), ["Affinity - Poster", "Affinity - Poster"])

        let loader = FramePageLoader(persistence: client)
        let scope = FrameQuery.Scope.window(sessionID: session.id, windowID: window.id)
        for (segment, expected) in zip(lane.segments, [0 ... 4, 5 ... 5, 6 ... 8]) {
            let query = FrameQuery(scope: scope, capturedAt: segment.startedAt ... segment.endedAt, includesEnd: segment.includesEnd)
            let snapshot = try await client.frameQuerySnapshot(query)
            var exported: [URL] = []
            for try await frame in loader.exportFrames(for: snapshot.selection, pageSize: 2) { exported.append(frame.url) }
            XCTAssertEqual(exported, expected.map { URL(filePath: "/tmp/zoom-\($0).heic") })
        }
        let entireWindow = try await client.frameIDs(FrameQuery(scope: scope))
        XCTAssertEqual(entireWindow.count, 9)
    }

    func testMemoryUsageAndDirtyMarkersKeepTheOriginalKritaFrameRange() async throws {
        try await assertSegments(
            app: "org.krita",
            titles: [nil, "Drawing.kra (530.1 MiB)", "Drawing.kra (1,023.1 MiB) *", "Drawing.kra*", "Cover.kra (1.2 GiB) *", "Drawing.kra (312.4 MiB)"],
            expected: [(0, nil), (1, "Drawing.kra"), (4, "Cover.kra"), (5, "Drawing.kra")], label: "Drawing.kra"
        )
    }

    func testLoadingDoesNotJoinDifferentDocumentsOrAbsorbAnEmbeddedDocument() async throws {
        try await assertSegments(
            app: "com.canva.affinity",
            titles: [
                "Affinity - 正在加载 2 个文档", "Affinity - Poster @ 50%", "Affinity - 正在加载 1 个文档", "Affinity - Poster @ 100%",
                "Affinity - <嵌入式> @ 75%", "Affinity - Poster @ 75%", "Affinity - <未命名> @ 100%", "Affinity - Poster @ 200%",
                "Affinity - 正在加载 2 个文档", "Affinity - Cover @ 50%",
            ],
            expected: [
                (0, "Affinity - 正在加载"), (1, "Affinity - Poster"), (4, "Affinity - <嵌入式>"), (5, "Affinity - Poster"),
                (6, "Affinity - <未命名>"), (7, "Affinity - Poster"), (8, "Affinity - 正在加载"), (9, "Affinity - Cover"),
            ], label: "Affinity - Poster"
        )
    }

    func testAffinityExportProgressDoesNotMakeOtherParenthesizedNamesAmbiguous() async throws {
        try await assertSegments(
            app: "com.canva.affinity", titles: ["导出", "导出 (30%)", "导出 (100%)"], expected: [(0, "导出")], label: "导出"
        )
        try await assertSegments(
            app: "com.canva.affinity",
            titles: ["Poster", "Poster (50%)", "Poster", "Cover （75,5％）", "Cover （125％）"],
            expected: [(0, "Poster"), (1, "Poster (50%)"), (2, "Poster"), (3, "Cover")], label: "Poster"
        )
    }

    func testRenderingBelongsToOneProjectOnlyWhenItResumes() async throws {
        try await assertSegments(
            app: "com.image-line.flstudio",
            titles: [
                "Intro.flp - FL Studio 25", "Rendering: 1/2", "Rendering: 2/2", "Intro*.flp - FL Studio 25",
                "Rendering: 1/5", "Other.flp - FL Studio 25", "Rendering: 1/3", "Rendering: 2/3",
            ],
            expected: [
                (0, "Intro.flp - FL Studio 25"), (4, "Rendering"), (5, "Other.flp - FL Studio 25"), (6, "Rendering"),
            ], label: "Intro.flp - FL Studio 25"
        )
    }

    func testUnrecognizedAppsNeedAdjacentChangesOfTheSameZoomSuffix() async throws {
        try await assertSegments(
            app: "com.example.Editor",
            titles: ["V1 (50%)", "V1 (75%)", "V1 (125%)", "V2 (75%)", "V1 (50%)", "V1 @ 50%", "V1 @ 75%", "V1 @ 100%", "V2 @ 50%"],
            expected: [(0, "V1"), (3, "V2 (75%)"), (4, "V1 (50%)"), (5, "V1"), (8, "V2 @ 50%")], label: "V1"
        )
        try await assertSegments(
            app: "com.example.Notes",
            titles: ["Plan @ 50%", nil, "Plan @ 75%", "Plan (25%)", "Notes (25%)", "Notes (25%)"],
            expected: [(0, "Plan @ 50%"), (1, nil), (2, "Plan @ 75%"), (3, "Plan (25%)"), (4, "Notes (25%)")], label: "Plan @ 50%"
        )
    }

    func testMissingTitlesDoNotConnectProjectsOrBecomeTheWindowName() async throws {
        try await assertSegments(
            app: "com.image-line.flstudio",
            titles: [nil, "Rendering: 1/3", nil, "A.flp - FL Studio 25", "Rendering: 2/3", nil, "A.flp - FL Studio 25"],
            expected: [(0, nil), (1, "Rendering"), (2, nil), (3, "A.flp - FL Studio 25"), (4, "Rendering"), (5, nil), (6, "A.flp - FL Studio 25")],
            label: "A.flp - FL Studio 25"
        )
        try await assertSegments(app: "org.krita", titles: [nil, nil], expected: [(0, nil)], label: nil)
    }

    func testAdapterChangesKeepSingleFrameSwitchesAndExportBoundaries() async throws {
        func check(_ app: String, _ edited: String, _ saved: String, _ other: String) async throws {
            try await assertSegments(
                app: app, titles: [edited, saved, other, edited, saved],
                expected: [(0, saved), (2, other), (3, saved)], label: saved
            )
        }
        try await check("com.microsoft.Word", "Plan.docx - Saving…", "Plan.docx", "Plan (1).docx")
        try await check("com.microsoft.Excel", "Model.xlsx:2 *", "Model.xlsx:2", "Model.xlsx:1")
        try await check("com.microsoft.Powerpoint", "Talk.pptx - Autosaved to My Mac", "Talk.pptx", "Talk.pdf")
        try await check("com.apple.iWork.Pages", "企划 — 已编辑", "企划", "企划 2")
        try await check("com.apple.Numbers", "Q1 – Edited", "Q1", "Q2")
        try await check("com.apple.Keynote", "Talk – Edited", "Talk", "Talk - Copy")
        try await check("com.kingsoft.wpsoffice.mac", "稿件.wps* - WPS 文字", "稿件.wps", "稿件.docx")
        try await check("com.autodesk.AutoCAD2026", "/North/Plan.dwg*", "/North/Plan.dwg", "/South/Plan.dwg")
        try await check("org.freecadweb.FreeCAD", "* Part : 1 - FreeCAD 1.0.0", "Part : 1", "Part : 2")
        try await check("com.sketchup.SketchUp.2025", "A.1.skp* - SketchUp 2025", "A.1.skp", "A.2.skp")
        try await check("org.qgis.qgis3", "*Map — QGIS [A]", "Map — QGIS [A]", "Map — QGIS [B]")
        try await check("com.ableton.live", "Take* [Live]", "Take [Live]", "Take [Studio]")
        try await check("com.yamaha.VOCALOID6-Editor", "VOCALOID6 Editor - Intro.vpr*", "Intro.vpr", "Intro.vsqx")
        try await check("com.dreamtonics.svstudio2.pro", "Synthesizer V Studio 2 Pro - Mix.svp*", "Mix.svp", "Mix v2.svp")
        try await check("com.stakira.openutau", "*OpenUtau v0.1.2 [/A/Mix.ustx]", "/A/Mix.ustx", "/B/Mix.ustx")
        try await check("com.cockos.reaper", "Demo [modified] - REAPER v7.77", "Demo", "Demo v2")
        try await check("com.adobe.Photoshop", "A.psd @ 50% (Layer 2, RGB/8*)", "A.psd", "A.psb")
        try await check("com.adobe.illustrator", "Page.ai* @ 66.67% (CMYK/CPU Preview)", "Page.ai", "Page 2.ai")
        try await check("com.adobe.PremierePro.25", "Rough Cut.prproj*", "Rough Cut.prproj", "Final Cut.prproj")
        try await check("com.adobe.InDesign", "*A.indd @ 71%", "A.indd", "B.indd")
        try await check("com.adobe.AfterEffects", "Comp.aep*", "Comp.aep", "Comp (1).aep")
        try await check("com.adobe.Audition", "Track.sesx*", "Track.sesx", "Beat.sesx")
        try await check("com.adobe.Acrobat.Pro", "Form.pdf* - Adobe Acrobat Pro", "Form.pdf", "Form 2.pdf")
        try await check("jp.co.celsys.CLIPSTUDIOPAINT", "Page 1* (210 x 297mm 350dpi 66% RGB) - CLIP STUDIO PAINT EX", "Page 1", "Page 2")
        try await check("org.inkscape.Inkscape", "*Logo.svg: 2 (outline) - Inkscape", "Logo.svg: 2", "Logo.svg: 3")
        try await check("org.gimp.gimp", "*A-4.1 (RGB, 3 layers) 60x40 – GIMP", "A-4.1", "A-4.2")
        try await check("com.apple.Preview", "Notes.pdf (Page 2 of 8)", "Notes.pdf", "Notes 2.pdf")
        try await check("com.microsoft.VSCode", "\u{25CF} main.swift — A", "main.swift — A", "main.swift — B")
        try await check("org.blenderfoundation.blender", "* Scene 1 - Blender 5.0", "Scene 1 - Blender 5.0", "Scene 2 - Blender 5.0")
    }

    func testKnownEditorNamesDoNotUseAnotherAppsRules() async throws {
        try await assertSegments(
            app: "com.ableton.live",
            titles: ["Mix @ 25%", "Mix @ 50%", "Rendering: 1/2", "Rendering: 2/2", "Mix @ 50%"],
            expected: [(0, "Mix @ 25%"), (1, "Mix @ 50%"), (2, "Rendering: 1/2"), (3, "Rendering: 2/2"), (4, "Mix @ 50%")],
            label: "Mix @ 25%"
        )
        try await assertSegments(
            app: "com.example.unsupported", titles: [nil, "Draft.docx*", "Draft.docx", "Draft.docx*"],
            expected: [(0, nil), (1, "Draft.docx*"), (2, "Draft.docx"), (3, "Draft.docx*")], label: "Draft.docx*"
        )
    }

    private func assertSegments(app: String, titles: [String?], expected: [(Int, String?)], label: String?) async throws {
        let client = try temporaryClient()
        let start = Date(timeIntervalSince1970: 100)
        let session = CaptureSession(id: UUID(), bundleIdentifier: app, displayName: "Editor", processIdentifier: 7, startedAt: start)
        try await client.openSession(session)
        let observations = titles.enumerated().map { index, title in
            WindowTitleObservation(id: UUID(), title: title, observedAt: start.addingTimeInterval(Double(index)))
        }
        let last = try XCTUnwrap(observations.last)
        let window = MonitoredWindow(id: UUID(), sessionID: session.id, systemWindowID: 1, displayNumber: 1,
                                     label: titles[0], firstSeenAt: start, lastSeenAt: last.observedAt, titleHistory: observations)
        try await client.upsertWindow(window)
        let frameIDs = observations.map { _ in UUID() }
        for (item, id) in zip(observations, frameIDs) {
            try await client.recordScreenshot(.init(id: id, windowID: window.id, sessionID: session.id, capturedAt: item.observedAt,
                                                    fileURL: URL(filePath: "/tmp/\(id).heic"), fileSizeBytes: 1))
        }

        let windows = try await client.windows(session.id)
        XCTAssertEqual(windows.first?.label, label, app)
        let timeline = try await client.sessionTimeline(session.id)
        let segments = try XCTUnwrap(timeline.lanes.first).segments
        guard segments.count == expected.count else {
            return XCTFail("\(app) returned \(segments.map(\.title)) instead of \(expected.map(\.1))")
        }
        XCTAssertEqual(segments.map(\.id), expected.map { observations[$0.0].id }, app)
        XCTAssertEqual(segments.map(\.title), expected.map(\.1), app)
        for (index, segment) in segments.enumerated() {
            let end = index + 1 < expected.count ? expected[index + 1].0 : observations.count
            let ids = Array(frameIDs[expected[index].0 ..< end])
            let query = FrameQuery(scope: .window(sessionID: session.id, windowID: window.id),
                                   capturedAt: segment.startedAt ... segment.endedAt, includesEnd: segment.includesEnd)
            let exported = try await client.frameIDs(query)
            XCTAssertEqual(segment.screenshotCount, ids.count, app)
            XCTAssertEqual(exported, ids, app)
        }
    }

    @MainActor
    func testScreenshotDimensionsAndPerceptualHashRoundTrip() async throws {
        let client = try temporaryClient()

        let session = try CaptureSession(
            id: uuid("00000000-0000-0000-0000-000000000801"),
            bundleIdentifier: "com.example.HashApp",
            displayName: "Hash App",
            processIdentifier: 301,
            startedAt: Date(timeIntervalSince1970: 100)
        )
        try await client.openSession(session)

        let window = try MonitoredWindow(
            id: uuid("00000000-0000-0000-0000-000000000802"),
            sessionID: session.id,
            systemWindowID: 900,
            displayNumber: 1,
            label: "Canvas",
            firstSeenAt: Date(timeIntervalSince1970: 110),
            lastSeenAt: Date(timeIntervalSince1970: 110)
        )
        try await client.upsertWindow(window)

        // A hash with the high bit set exercises the UInt64<->Int bit-pattern conversion.
        let hash: UInt64 = 0x8000_0000_0000_00FF
        let screenshot = try ScreenshotRecord(
            id: uuid("00000000-0000-0000-0000-000000000803"),
            windowID: window.id,
            sessionID: session.id,
            capturedAt: Date(timeIntervalSince1970: 120),
            fileURL: URL(filePath: "/tmp/hash.heic"),
            fileSizeBytes: 42,
            pixelWidth: 1920,
            pixelHeight: 1080,
            perceptualHash: hash
        )
        try await client.recordScreenshot(screenshot)

        let stored = try await client.screenshotsForWindow(window.id).first
        XCTAssertEqual(stored?.pixelWidth, 1920)
        XCTAssertEqual(stored?.pixelHeight, 1080)
        XCTAssertEqual(stored?.perceptualHash, hash)
    }

    @MainActor
    func testStorageAggregatesAndMaintenanceQueries() async throws {
        let client = try temporaryClient()

        let oldSession = try CaptureSession(
            id: uuid("00000000-0000-0000-0000-000000000901"),
            bundleIdentifier: "com.example.SizeApp",
            displayName: "Size App",
            processIdentifier: 401,
            startedAt: Date(timeIntervalSince1970: 100)
        )
        let newSession = try CaptureSession(
            id: uuid("00000000-0000-0000-0000-000000000902"),
            bundleIdentifier: "com.example.SizeApp",
            displayName: "Size App",
            processIdentifier: 402,
            startedAt: Date(timeIntervalSince1970: 5000)
        )
        try await client.openSession(oldSession)
        try await client.openSession(newSession)

        let oldWindow = try MonitoredWindow(
            id: uuid("00000000-0000-0000-0000-000000000903"),
            sessionID: oldSession.id,
            systemWindowID: 1,
            displayNumber: 1,
            label: "W",
            firstSeenAt: Date(timeIntervalSince1970: 100),
            lastSeenAt: Date(timeIntervalSince1970: 100)
        )
        let newWindow = try MonitoredWindow(
            id: uuid("00000000-0000-0000-0000-000000000904"),
            sessionID: newSession.id,
            systemWindowID: 2,
            displayNumber: 1,
            label: "W",
            firstSeenAt: Date(timeIntervalSince1970: 5000),
            lastSeenAt: Date(timeIntervalSince1970: 5000)
        )
        try await client.upsertWindow(oldWindow)
        try await client.upsertWindow(newWindow)

        let oldShot = try ScreenshotRecord(
            id: uuid("00000000-0000-0000-0000-000000000905"),
            windowID: oldWindow.id,
            sessionID: oldSession.id,
            capturedAt: Date(timeIntervalSince1970: 110),
            fileURL: URL(filePath: "/tmp/old.heic"),
            fileSizeBytes: 100
        )
        let newShot = try ScreenshotRecord(
            id: uuid("00000000-0000-0000-0000-000000000906"),
            windowID: newWindow.id,
            sessionID: newSession.id,
            capturedAt: Date(timeIntervalSince1970: 5010),
            fileURL: URL(filePath: "/tmp/new.heic"),
            fileSizeBytes: 250
        )
        try await client.recordScreenshot(oldShot)
        try await client.recordScreenshot(newShot)

        // Aggregates.
        let app = try await client.apps().first
        XCTAssertEqual(app?.sizeBytes, 350)
        XCTAssertEqual(app?.screenshotCount, 2)
        let sessions = try await client.sessions("com.example.SizeApp")
        XCTAssertEqual(sessions.first(where: { $0.id == oldSession.id })?.sizeBytes, 100)

        // File index + paths.
        let index = try await client.screenshotFileIndex()
        XCTAssertEqual(Set(index.map(\.path)), ["/tmp/old.heic", "/tmp/new.heic"])
        let oldPaths = try await client.screenshotPathsForSession(oldSession.id)
        XCTAssertEqual(oldPaths, ["/tmp/old.heic"])

        let cutoff = Date(timeIntervalSince1970: 1000)
        let scope: Set<String> = [oldSession.bundleIdentifier]
        let active = try await client.closedSessionIDsBefore(cutoff, scope)
        XCTAssertTrue(active.isEmpty)
        try await client.closeSession(oldSession.id, Date(timeIntervalSince1970: 120))
        let older = try await client.closedSessionIDsBefore(cutoff, scope)
        XCTAssertEqual(older, [oldSession.id])

        _ = try await client.discardMissingAssets([oldShot.id])
        let remaining = try await client.screenshotFileIndex()
        XCTAssertEqual(remaining.map(\.path), ["/tmp/new.heic"])
    }

    @MainActor
    func testAppSummaryTotalActiveDurationSumsSessionSpans() async throws {
        let client = try temporaryClient()
        let bundleID = "com.example.ArtApp"

        // Ended session: explicit 140s span (100...240).
        let endedID = try uuid("00000000-0000-0000-0000-0000000000E1")
        try await client.openSession(CaptureSession(
            id: endedID, bundleIdentifier: bundleID, displayName: "Art App",
            processIdentifier: 1, startedAt: Date(timeIntervalSince1970: 100)
        ))
        let endedWindow = try uuid("00000000-0000-0000-0000-0000000000E2")
        try await client.upsertWindow(MonitoredWindow(
            id: endedWindow, sessionID: endedID, systemWindowID: 1, displayNumber: 1,
            label: nil, firstSeenAt: Date(timeIntervalSince1970: 100), lastSeenAt: Date(timeIntervalSince1970: 240)
        ))
        try await client.recordScreenshot(ScreenshotRecord(
            id: UUID(), windowID: endedWindow, sessionID: endedID,
            capturedAt: Date(timeIntervalSince1970: 150),
            fileURL: URL(filePath: "/tmp/e1.heic"), fileSizeBytes: 10
        ))
        try await client.closeSession(endedID, Date(timeIntervalSince1970: 240))

        // Open session: no end, last screenshot at 520 -> 20s span from start 500.
        let openID = try uuid("00000000-0000-0000-0000-0000000000F1")
        try await client.openSession(CaptureSession(
            id: openID, bundleIdentifier: bundleID, displayName: "Art App",
            processIdentifier: 2, startedAt: Date(timeIntervalSince1970: 500)
        ))
        let openWindow = try uuid("00000000-0000-0000-0000-0000000000F2")
        try await client.upsertWindow(MonitoredWindow(
            id: openWindow, sessionID: openID, systemWindowID: 2, displayNumber: 1,
            label: nil, firstSeenAt: Date(timeIntervalSince1970: 500), lastSeenAt: Date(timeIntervalSince1970: 520)
        ))
        try await client.recordScreenshot(ScreenshotRecord(
            id: UUID(), windowID: openWindow, sessionID: openID,
            capturedAt: Date(timeIntervalSince1970: 520),
            fileURL: URL(filePath: "/tmp/o1.heic"), fileSizeBytes: 10
        ))

        let apps = try await client.apps()
        let app = try XCTUnwrap(apps.first { $0.bundleIdentifier == bundleID })
        // 140 (ended span) + 20 (open session up to last screenshot) = 160.
        XCTAssertEqual(app.totalActiveDuration, 160, accuracy: 0.001)
    }
}

import ComposableArchitecture
import CoreGraphics
@testable import ElapseRecorder
import Foundation
import XCTest

final class CaptureEngineFeatureWindowsTests: CaptureEngineFeatureTestCase {
    func testWindowRegistryKeepsStableNumbersAndTitleHistory() async throws {
        let clock = TestClock<Duration>()
        let cycles = Locked([
            [
                Self.window(id: 10, title: "Untitled"),
                Self.window(id: 20, title: "Second"),
            ],
            [
                Self.window(id: 10, title: "Notes.txt"),
                Self.window(id: 20, title: "Second"),
                Self.window(id: 30, title: "Third"),
            ],
            [Self.window(id: 40, title: "Fourth")],
        ])
        let persisted = Locked<[Int: MonitoredWindow]>([:])
        let harness = makeHarness(
            clock: clock,
            upsertWindow: { window in persisted.withValue { $0[window.systemWindowID] = window } },
            windows: { _ in cycles.withValue { $0.removeFirst() } }
        )
        let collector = EventCollector()
        let stream = await harness.service.start()
        let task = Task { for await event in stream {
            collector.append(event)
        } }
        defer { task.cancel() }
        await harness.service.applyWhitelist([harness.config])
        try await eventually { collector.completedCycleCount == 1 }
        let firstID = try XCTUnwrap(persisted.value[10]?.id)
        await clock.advance(by: .seconds(10))
        try await eventually { collector.completedCycleCount == 2 }
        await clock.advance(by: .seconds(10))
        try await eventually { collector.completedCycleCount == 3 }

        let windows = persisted.value
        XCTAssertEqual(windows[10]?.id, firstID)
        XCTAssertEqual(windows.mapValues(\.displayNumber), [10: 1, 20: 2, 30: 3, 40: 4])
        XCTAssertEqual(windows[10]?.titleHistory.map(\.title), ["Untitled", "Notes.txt"] as [String?])
    }

    func testWindowFilteringExcludesAttachedSheetsAndStageManagerWindows() async throws {
        let clock = TestClock<Duration>()
        let main = Self.window(id: 1, title: "Document", frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let sheet = Self.window(id: 2, title: "Open", frame: CGRect(x: 100, y: 100, width: 400, height: 300))
        var stowed = Self.window(id: 3, title: "Stowed", frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        stowed.isStageManagerStowed = true
        var offscreen = Self.window(id: 4, title: "Hidden")
        offscreen.isOnScreen = false
        let stowedWindow = stowed
        let offscreenWindow = offscreen
        let other = Self.window(id: 5, title: "Other", frame: CGRect(x: 1100, y: 0, width: 500, height: 500))
        let persisted = Locked<[Int: Int]>([:])
        let harness = makeHarness(
            clock: clock,
            upsertWindow: { window in persisted.withValue { $0[window.systemWindowID] = window.displayNumber } },
            windows: { _ in [main, sheet, stowedWindow, offscreenWindow, other] }
        )
        let collector = EventCollector()
        let stream = await harness.service.start()
        let task = Task { for await event in stream {
            collector.append(event)
        } }
        defer { task.cancel() }
        await harness.service.applyWhitelist([harness.config])
        try await eventually { collector.completedCycleCount == 1 }
        XCTAssertEqual(persisted.value, [1: 1, 5: 2])
    }

    func testUnavailableSpanExtendsOneStableRecordAcrossCycles() async throws {
        let clock = TestClock<Duration>()
        let cycles = Locked([
            [Self.window(id: 1, title: "Document")],
            [],
            [],
        ])
        let records = Locked<[CaptureUnavailableRecord]>([])
        let harness = makeHarness(
            clock: clock,
            recordUnavailable: { record in records.withValue { $0.append(record) } },
            windows: { _ in cycles.withValue { $0.removeFirst() } }
        )
        let collector = EventCollector()
        let stream = await harness.service.start()
        let task = Task { for await event in stream {
            collector.append(event)
        } }
        defer { task.cancel() }
        await harness.service.applyWhitelist([harness.config])
        try await eventually { collector.completedCycleCount == 1 }

        await clock.advance(by: .seconds(10))
        try await eventually { collector.completedCycleCount == 2 }
        await clock.advance(by: .seconds(10))
        try await eventually { collector.completedCycleCount == 3 }
        let spans = records.value
        guard spans.count == 2 else { return XCTFail("Expected updates for two unavailable cycles, got \(spans.count)") }
        let first = spans[0]
        let second = spans[1]
        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(first.startedAt, second.startedAt)
        XCTAssertEqual(first.startedAt, Date(timeIntervalSince1970: 10))
        XCTAssertEqual(first.endedAt, Date(timeIntervalSince1970: 10))
        XCTAssertEqual(second.endedAt, Date(timeIntervalSince1970: 20))
        XCTAssertEqual(first.reason, .windowMinimized)
        XCTAssertEqual(second.reason, .windowMinimized)
    }

    @MainActor
    func testReducerIgnoresStaleGenerationSnapshotForReplacementSession() async {
        let config = WhitelistedAppConfig(bundleIdentifier: "editor", displayName: "Editor", captureInterval: 10, isEnabled: true)
        func snapshot(pid: pid_t, generation: UInt64) -> RecordingSessionSnapshot {
            RecordingSessionSnapshot(
                handle: .init(sessionID: UUID(), bundleIdentifier: config.id, processIdentifier: pid, generation: generation),
                application: .init(bundleIdentifier: config.id, displayName: config.displayName, processIdentifier: pid),
                config: config,
                isCaptureInFlight: false,
                captureUnavailableReason: nil,
                pauseReason: nil
            )
        }
        let previous = snapshot(pid: 1, generation: 1)
        let replacement = snapshot(pid: 2, generation: 2)
        let store = TestStore(initialState: CaptureEngineFeature.State()) { CaptureEngineFeature() }
        await store.send(.recordingServiceEvent(.sessionOpened(replacement))) {
            $0.activeSessions[config.id] = replacement
        }
        await store.send(.recordingServiceEvent(.sessionUpdated(previous)))
        await store.send(.recordingServiceEvent(.sessionClosed(previous.handle, endedAt: .distantPast)))
        XCTAssertEqual(store.state.activeSessions[config.id], replacement)
    }
}

private extension EventCollector {
    var completedCycleCount: Int {
        events.count { event in
            guard case let .sessionUpdated(snapshot) = event else { return false }
            return !snapshot.isCaptureInFlight
        }
    }
}

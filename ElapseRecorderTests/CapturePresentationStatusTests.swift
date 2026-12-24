@testable import ElapseRecorder
import Foundation
import XCTest

final class CapturePresentationStatusTests: XCTestCase {
    func testRequiresMatchingProcessAndSessionIdentities() {
        let fixture = fixture()

        XCTAssertEqual(
            CapturePresentationStatus(
                snapshot: fixture.snapshot,
                config: fixture.config,
                bundleIdentifier: fixture.config.id,
                processIdentifier: fixture.application.processIdentifier,
                sessionID: fixture.snapshot.handle.sessionID
            ),
            .capturing
        )
        XCTAssertEqual(
            CapturePresentationStatus(
                snapshot: fixture.snapshot,
                config: fixture.config,
                bundleIdentifier: fixture.config.id,
                processIdentifier: fixture.application.processIdentifier + 1
            ),
            .idle
        )
        XCTAssertEqual(
            CapturePresentationStatus(
                snapshot: fixture.snapshot,
                config: fixture.config,
                bundleIdentifier: fixture.config.id,
                sessionID: UUID()
            ),
            .idle
        )
    }

    func testPauseTakesPrecedenceOverWindowAvailability() {
        let userPause = fixture(
            unavailableReason: .windowMinimized,
            pauseReason: .user
        )
        XCTAssertEqual(
            status(for: userPause),
            .pausedByUser
        )

        let storagePause = fixture(
            unavailableReason: .windowMinimized,
            pauseReason: .storageUnavailable(.maintenanceInProgress)
        )
        XCTAssertEqual(
            status(for: storagePause),
            .pausedForStorage(.maintenanceInProgress)
        )
    }

    func testAutoPauseAfterRunClosureDoesNotMarkHistoricalSessionsOrPreventManualStart() {
        let fixture = fixture()
        var config = fixture.config
        config.isEnabled = false
        let paused = CapturePresentationStatus(snapshot: nil, config: config, bundleIdentifier: config.id)
        XCTAssertEqual(paused, .autoCaptureDisabled)
        XCTAssertFalse(paused.hasLiveSession)
        XCTAssertEqual(CapturePresentationStatus(snapshot: nil, config: config, bundleIdentifier: config.id, sessionID: UUID()), .idle)
        config.captureMode = .manual
        XCTAssertEqual(CapturePresentationStatus(snapshot: nil, config: config, bundleIdentifier: config.id), .idle)
    }

    func testWindowUnavailableRemainsALiveSession() {
        let fixture = fixture(unavailableReason: .windowMinimized)
        let status = status(for: fixture)

        XCTAssertEqual(status, .windowUnavailable(.windowMinimized))
        XCTAssertTrue(status.hasLiveSession)
        XCTAssertFalse(status.isCapturing)
    }

    private func status(for fixture: Fixture) -> CapturePresentationStatus {
        CapturePresentationStatus(
            snapshot: fixture.snapshot,
            config: fixture.config,
            bundleIdentifier: fixture.config.id,
            processIdentifier: fixture.application.processIdentifier,
            sessionID: fixture.snapshot.handle.sessionID
        )
    }

    private func fixture(
        unavailableReason: CaptureUnavailableReason? = nil,
        pauseReason: RecordingPauseReason? = nil
    ) -> Fixture {
        let application = RunningApplication(
            bundleIdentifier: "com.example.Editor",
            displayName: "Editor",
            processIdentifier: 42
        )
        let config = WhitelistedAppConfig(
            bundleIdentifier: application.id,
            displayName: application.displayName,
            captureInterval: 5,
            isEnabled: true
        )
        let snapshot = RecordingSessionSnapshot(
            handle: RecordingSessionHandle(
                sessionID: UUID(uuidString: "00000000-0000-0000-0000-000000000042")!,
                bundleIdentifier: application.id,
                processIdentifier: application.processIdentifier,
                generation: 1
            ),
            application: application,
            config: config,
            isCaptureInFlight: false,
            captureUnavailableReason: unavailableReason,
            pauseReason: pauseReason
        )
        return Fixture(application: application, config: config, snapshot: snapshot)
    }

    private struct Fixture {
        var application: RunningApplication
        var config: WhitelistedAppConfig
        var snapshot: RecordingSessionSnapshot
    }
}

import Foundation

extension CaptureEngineFeature.State {
    mutating func apply(_ event: RecordingServiceEvent) {
        switch event {
        case let .permissionChanged(status):
            permissionStatus = status
            if status == .denied { recordDiagnostic(.permissionRequired) }

        case let .runningApplicationsChanged(applications):
            runningApplications = applications

        case let .workspaceEvent(event):
            lastWorkspaceEvent = event

        case let .sessionOpened(snapshot):
            activeSessions[snapshot.handle.bundleIdentifier] = snapshot

        case let .sessionUpdated(snapshot):
            let handle = snapshot.handle
            guard activeSessions[handle.bundleIdentifier]?.handle == handle else { return }
            activeSessions[handle.bundleIdentifier] = snapshot

        case let .sessionClosed(handle, _):
            guard activeSessions[handle.bundleIdentifier]?.handle == handle else { return }
            activeSessions[handle.bundleIdentifier] = nil

        case let .diagnostic(diagnostic):
            recordDiagnostic(diagnostic)

        case let .storageDegraded(degradation):
            storageDegradation = degradation

        case .storageResumed:
            storageDegradation = nil

        case .schedulerDeadlineMissed:
            schedulerDeadlineMissCount += 1

        case .frameCommitted, .segmentCommitted, .captureUnavailableRecorded:
            // Persisted media can arrive after a session ends. Only live snapshots describe its current status.
            break
        }
    }

    private mutating func recordDiagnostic(_ diagnostic: CaptureDiagnostic) {
        guard recentDiagnostics.last != diagnostic else { return }
        recentDiagnostics.append(diagnostic)
        if recentDiagnostics.count > 6 { recentDiagnostics.removeFirst() }
    }
}

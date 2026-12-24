import ComposableArchitecture
import Foundation

struct ExportFeature: Reducer {
    enum Phase: Equatable {
        case preparing
        case choosingDestination
        case encoding(TimelapseExportStatus)
    }

    @ObservableState
    struct State: Equatable {
        var phase: Phase?

        var status: TimelapseExportStatus? {
            guard case let .encoding(status) = phase else { return nil }
            return status
        }
    }

    @CasePathable
    enum Action: Equatable {
        case cancelButtonTapped
        case panelOpened
        case panelConfirmed
        case started(options: ExportOptions, totalFrames: Int)
        case progressed(TimelapseExportProgress)
        case finished
        case failed(String)
    }

    @Dependency(\.persistenceClient) private var persistence
    @Dependency(\.maintenanceServiceClient) private var maintenance
    @Dependency(\.exportPanelClient) private var panel
    @Dependency(\.timelapseExportClient) private var exporter
    @Dependency(\.fileRevealClient) private var fileReveal
    @Dependency(\.thumbnailClient) private var thumbnail
    @Dependency(\.perceptualHashClient) private var perceptualHash
    @Dependency(\.date) private var date

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .cancelButtonTapped:
                state.phase = nil
                return .cancel(id: ExportCancellationID())

            case .panelOpened:
                state.phase = .choosingDestination

            case .panelConfirmed:
                state.phase = .preparing

            case let .started(options, totalFrames):
                state.phase = .encoding(TimelapseExportStatus(
                    options: options, totalFrames: totalFrames, emittedFrames: 0, startedAt: date.now
                ))

            case let .progressed(progress):
                guard var status = state.status else { return .none }
                status.emittedFrames = progress.emittedFrames
                state.phase = .encoding(status)

            case .finished, .failed:
                state.phase = nil
            }
            return .none
        }
    }

    func start(_ selection: FrameSelection, suggestedName: String, state: inout State) -> Effect<Action> {
        state.phase = .preparing
        let loader = FramePageLoader(persistence: persistence)
        let maintenance = maintenance
        let panel = panel
        let exporter = exporter
        let fileReveal = fileReveal
        let thumbnail = thumbnail
        let perceptualHash = perceptualHash

        return .run { send in
            // The hash pass, save panel and encoder must all see the same files and query boundary.
            await maintenance.withExportAccess {
                do {
                    let snapshot = try await loader.snapshot(for: selection)
                    try Task.checkCancellation()
                    guard snapshot.count > 0 else {
                        await send(.finished)
                        return
                    }
                    let source = ExportFrameStream(selection: snapshot.selection, count: snapshot.count) {
                        loader.exportFrames(for: snapshot.selection)
                    }
                    let hashes = try await ExportFrameStreams.storedHashes(in: source)
                    await send(.panelOpened)
                    guard let destination = await panel.present(suggestedName, hashes, source.selection.isExplicit) else {
                        await send(.finished)
                        return
                    }
                    try Task.checkCancellation()
                    await send(.panelConfirmed)
                    let filtered = try await ExportFrameStreams.filtered(
                        source: source, storedHashes: hashes, options: destination.options
                    ) { frame in
                        let image = try await thumbnail.thumbnail(frame.frameSource, 64)
                        return perceptualHash.hash(CapturedImage(cgImage: image))
                    }
                    try Task.checkCancellation()
                    guard filtered.count > 0 else {
                        await send(.finished)
                        return
                    }

                    var options = destination.options
                    let outputFrames = TimelapseExportRequest.outputFrameCount(
                        sourceFrames: filtered.count, interpolationFrames: options.interpolationFrames
                    )
                    if let seconds = destination.targetDurationSeconds {
                        options.framesPerSecond = ExportSelection.frameRate(outputFrames: outputFrames, targetSeconds: seconds)
                    }
                    let request = TimelapseExportRequest(
                        source: filtered,
                        destinationURL: destination.destinationURL,
                        codec: options.codec,
                        container: options.container,
                        framesPerSecond: options.framesPerSecond,
                        interpolationFrames: options.interpolationFrames,
                        maxOutputDimension: options.maxOutputDimension,
                        timestampOverlay: options.timestampOverlay
                    )
                    await send(.started(options: options, totalFrames: outputFrames))
                    try await exporter.export(request) { progress in
                        await send(.progressed(progress))
                    }
                    try Task.checkCancellation()
                    panel.remember(ExportPreset(options: options, targetDurationSeconds: destination.targetDurationSeconds))
                    await send(.finished)
                    await fileReveal.reveal(destination.destinationURL)
                } catch is CancellationError {
                    await send(.finished)
                } catch {
                    await send(.failed(error.localizedDescription))
                }
            }
        }
        .cancellable(id: ExportCancellationID())
    }
}

private nonisolated struct ExportCancellationID: Hashable {}

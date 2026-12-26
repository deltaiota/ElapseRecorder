import ComposableArchitecture
import Foundation

struct FramePreview: Equatable {
    enum Item: Equatable {
        case file(URL)
        case extracted(QuickLookImage)

        var url: URL {
            switch self {
            case let .file(url): url
            case let .extracted(image): image.url
            }
        }
    }

    var frameID: UUID
    var item: Item?
    var waitingForPage: FrameStep?
}

enum FrameStep: Int {
    case previous = -1
    case next = 1
}

extension ViewerFeature {
    func loadNextPage(state: inout State) -> Effect<Action> {
        guard let query = state.frameQuery, let position = state.nextFramePage, !state.isLoadingFrames else { return .none }
        state.isLoadingFrames = true
        return loadFramePage(query: query, position: position)
    }

    func movePreview(_ step: FrameStep, state: inout State) -> Effect<Action> {
        guard let id = state.preview?.frameID else { return .none }
        let entries = state.galleryEntries
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return .none }
        if let next = entries.screenshot(from: index, offset: step.rawValue) {
            return showPreview(next, state: &state)
        }
        guard let page = state.nextFramePage, page.backwards == (step == .previous) else { return .none }
        state.preview?.waitingForPage = step
        return loadNextPage(state: &state)
    }

    func showPreview(_ frame: ScreenshotRecord, state: inout State) -> Effect<Action> {
        guard state.frameQuery != nil, !state.isMediaBusy else { return .none }
        switch frame.frameSource {
        case let .file(url):
            state.preview = FramePreview(frameID: frame.id, item: .file(url))
            return .cancel(id: CancelID.preview)

        case let .videoFrame(video, time):
            // Keep the last image alive until its replacement is ready. A nil URL closes Quick Look.
            state.preview = FramePreview(frameID: frame.id, item: state.preview?.item)
            let extractor = videoFrameExtractor
            return .run { send in
                do {
                    let image = try await extractor.temporaryImageFileAtTime(video, time)
                    await send(.previewReady(frameID: frame.id, image: image))
                } catch {
                    await send(.previewFailed(frameID: frame.id, message: error.localizedDescription))
                }
            }
            .cancellable(id: CancelID.preview, cancelInFlight: true)
        }
    }

    func selectAllScreenshots(state: inout State) -> Effect<Action> {
        guard let query = state.frameQuery, state.frameTotalCount > 0 else { return .none }
        if state.nextFramePage == nil {
            return applySelection(state.galleryEntries.compactMap { $0.screenshot?.id }, state: &state)
        }
        return resolveSelection(nil, query: query, state: &state)
    }

    func selectScreenshots(_ ids: Set<UUID>, state: inout State) -> Effect<Action> {
        guard let query = state.frameQuery else { return .none }
        if ids.count < 2 { return applySelection(Array(ids), state: &state) }
        if case let .ids(previous) = state.cadenceSelection, ids.isSubset(of: state.selectedScreenshotIDs) {
            return applySelection(previous.filter(ids.contains), state: &state)
        }
        let ordered = state.galleryEntries.compactMap { entry in
            ids.contains(entry.id) ? entry.screenshot?.id : nil
        }
        if ordered.count != ids.count {
            // Jump to Latest can leave an earlier part of the selection outside the loaded pages.
            return resolveSelection(ids, query: query, state: &state)
        }
        return applySelection(ordered, state: &state)
    }

    private func resolveSelection(_ ids: Set<UUID>?, query: FrameQuery, state: inout State) -> Effect<Action> {
        state.isResolvingSelection = true
        return .run { [persistence] send in
            do {
                let ordered = try await persistence.frameIDs(query)
                await send(.selectionResolved(query, ids.map { ordered.filter($0.contains) } ?? ordered))
            } catch {
                await send(.selectionFailed(query, error.localizedDescription))
            }
        }
        .cancellable(id: CancelID.selection, cancelInFlight: true)
    }

    func applySelection(_ ordered: [UUID], state: inout State) -> Effect<Action> {
        state.isResolvingSelection = false
        state.selectedScreenshotIDs = Set(ordered)
        state.cadenceSelection = ordered.count >= 2 ? .ids(ordered) : state.frameQuery.map(FrameSelection.query)
        guard ordered.count >= 2, ordered.count != state.frameTotalCount else {
            state.averageScreenshotInterval = state.scopeAverageInterval
            return .cancel(id: CancelID.cadence)
        }
        state.averageScreenshotInterval = nil
        return loadCadence(selection: .ids(ordered))
    }
}

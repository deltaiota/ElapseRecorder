/// Consumes one window's observations in order. Only a new run needs an id and timestamp.
nonisolated struct WindowTitleHistory {
    private(set) var changes: [WindowTitleObservation] = []
    private var previous: WindowTitleMatch?
    private var penultimate: WindowTitleMatch?

    mutating func append(_ next: WindowTitleMatch, observation: (String?) -> WindowTitleObservation?) {
        guard previous != next else { return }
        if let name = previous?.confirmedZoom(with: next) {
            if let last = changes.last?.title, last != name { changes[changes.count - 1].title = String(name) }
        } else if case .progress = previous, next.documentName != nil, penultimate == next {
            // Bridge only a return to the same document, keeping its first id and time.
            changes.removeLast()
        } else {
            guard let change = observation(next.label) else { return }
            changes.append(change)
        }
        penultimate = previous
        previous = next
    }

    /// The picker can use a later name without assigning earlier screenshots to it.
    static func windowLabel(startingWith first: WindowTitleMatch, readNext: () throws -> WindowTitleMatch?) rethrows -> String? {
        var candidate = first
        while let next = try readNext() {
            if candidate == next { continue }
            if case .possibleZoom = candidate { return candidate.confirmedZoom(with: next).map(String.init) ?? candidate.label }
            if case .document(nil) = next { continue }
            if case .document = next { return next.label }
            candidate = next
        }
        return candidate.label
    }
}

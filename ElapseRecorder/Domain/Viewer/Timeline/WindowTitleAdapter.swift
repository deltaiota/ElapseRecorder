/// Resolved once per session query, never per screenshot. The identifier is lowercase.
/// Return nil for unrecognized titles: the caller keeps the original text.
nonisolated protocol WindowTitleAdapter: Sendable {
    init?(bundleIdentifier: String)
    func match(_ title: Substring) -> WindowTitleMatch?
}

nonisolated extension WindowTitleAdapter where Self: RawRepresentable, RawValue == String {
    init?(bundleIdentifier: String) {
        self.init(rawValue: bundleIdentifier)
    }
}

/// Opt in only if a complete title identifies the product even without a known bundle ID.
nonisolated protocol SelfIdentifyingTitleAdapter: WindowTitleAdapter {
    static func identify(_ title: Substring) -> WindowTitleMatch?
}

nonisolated enum WindowTitleMatch: Equatable, Sendable {
    case document(Substring?)
    case progress(Substring)
    case possibleZoom(Substring, marker: Substring, value: Substring)

    var label: String? {
        switch self {
        case let .document(name): name.map(String.init)
        case let .progress(status): String(status)
        case let .possibleZoom(stem, _, _): stem.base
        }
    }

    var documentName: Substring? {
        guard case let .document(name) = self else { return nil }
        return name
    }

    /// A single parenthesized percentage can be part of a filename even in a drawing app.
    static func zoom(in title: Substring, confirmed: Bool) -> Self? {
        guard let last = title.last, "%％)）".contains(last),
              let suffix = title.firstMatch(of: #/\h+([@＠(（])\h*(\d+(?:[.,，．]\d+)?)\h*[%％]\h*([)）]?)\z/#),
              suffix.range.lowerBound > title.startIndex else { return nil }
        let stem = title[..<suffix.range.lowerBound]
        switch (suffix.1, suffix.3) {
        case ("@", ""), ("＠", ""):
            if confirmed { return .document(stem) }
        case ("(", ")"), ("（", "）"): break
        default: return nil
        }
        return .possibleZoom(stem, marker: suffix.1, value: suffix.2)
    }

    func confirmedZoom(with next: Self) -> Substring? {
        guard case let .possibleZoom(stem, marker, value) = self,
              case let .possibleZoom(other, nextMarker, nextValue) = next,
              stem == other, marker == nextMarker, value != nextValue else { return nil }
        return stem
    }

    /// A marker alone isn't evidence of an edit. Match the entire file extension.
    static func modifiedFile(_ title: Substring, extensions: Regex<Substring>) -> Self? {
        let name = title.last == "*" ? title.removingTrailingAsterisk() : title.removingEditedStatus()
        guard name.endIndex != title.endIndex, name.hasFileExtension(extensions) else { return nil }
        return .document(name)
    }
}

nonisolated extension Substring {
    func hasFileExtension(_ extensions: Regex<Substring>) -> Bool {
        guard let dot = lastIndex(of: "."), dot > startIndex else { return false }
        return self[index(after: dot)...].wholeMatch(of: extensions) != nil
    }

    func removingEditedStatus() -> Substring {
        guard let suffix = firstMatch(of: #/\h+[-–—]\h+(?:Edited|已编辑|已編輯|編集済み)\z/#),
              suffix.range.lowerBound > startIndex else { return self }
        return self[..<suffix.range.lowerBound]
    }

    func removingTrailingAsterisk() -> Substring {
        guard last == "*", let end = dropLast().lastIndex(where: { !$0.isWhitespace || $0.isNewline }) else { return self }
        return self[...end]
    }
}

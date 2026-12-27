nonisolated enum AbletonLiveTitles: String, WindowTitleAdapter {
    case live = "com.ableton.live"

    func match(_ title: Substring) -> WindowTitleMatch? {
        // Live 12 on macOS normally exposes just the Set. Earlier releases include the
        // project in brackets; two projects can legitimately contain identically named Sets.
        let product = title.firstMatch(of: #/ - Ableton Live \d+(?:\.\d+)*(?: Suite| Standard| Intro| Lite)?(?: Beta| Trial)?\z/#)
        let name = title[..<(product?.range.lowerBound ?? title.endIndex)]
        guard !name.isEmpty else { return nil }
        let clean = name.removingTrailingAsterisk()
        if let project = clean.firstMatch(of: #/\h+\[[^\[\]]+\]\z/#), project.range.lowerBound > clean.startIndex {
            let set = clean[..<project.range.lowerBound]
            guard set.last == "*" else { return .document(clean) }
            var result = String(set.removingTrailingAsterisk())
            result.append(contentsOf: clean[project.range])
            return .document(result[...])
        }
        if product != nil { return .document(clean) }
        return .modifiedFile(title, extensions: #/(?i:als)/#)
    }
}

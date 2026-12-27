nonisolated enum InkscapeTitles: String, WindowTitleAdapter {
    case inkscape = "org.inkscape.inkscape"

    func match(_ title: Substring) -> WindowTitleMatch? {
        guard let product = title.firstMatch(of: #/ - Inkscape(?: \d+(?:\.\d+)+(?: \([^)]+\))?)?\z/#) else { return nil }
        var name = title[..<product.range.lowerBound]
        if name.first == "*" { name = name.dropFirst() }
        if let mode = name.firstMatch(of: #/ \((?:(?:outline(?: overlay)?|no filters|enhance thin lines)(?:, (?:grayscale|print colors preview))?|grayscale|print colors preview)\)\z/#) {
            name = name[..<mode.range.lowerBound]
        }
        return name.isEmpty ? nil : .document(name)
    }
}

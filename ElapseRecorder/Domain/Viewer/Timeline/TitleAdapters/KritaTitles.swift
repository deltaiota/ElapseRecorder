nonisolated enum KritaTitles: String, WindowTitleAdapter {
    case krita = "org.krita"

    func match(_ title: Substring) -> WindowTitleMatch? {
        // KisView appends KFormat's localized image size, then Qt's modified marker.
        guard let suffix = title.firstMatch(of: #/(?:\h+\(\d+(?:[.,\h]\d+)*\h+(?:[KMGT]i?B|B)\)(?:\h*\*)?|\h*\*)\z/#),
              suffix.range.lowerBound > title.startIndex else { return nil }
        return .document(title[..<suffix.range.lowerBound])
    }
}

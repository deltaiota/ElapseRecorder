nonisolated enum ClipStudioTitles: String, SelfIdentifyingTitleAdapter {
    case paint = "jp.co.celsys.clipstudiopaint"

    func match(_ title: Substring) -> WindowTitleMatch? {
        let name = Self.withoutProduct(title) ?? title
        if name.last == ")" { return Self.canvas(name) }
        let file = name.removingTrailingAsterisk()
        return file.hasFileExtension(#/(?i:clip|cmc|lip)/#) ? .document(file) : nil
    }

    static func identify(_ title: Substring) -> WindowTitleMatch? {
        withoutProduct(title).flatMap(canvas)
    }

    private static func withoutProduct(_ title: Substring) -> Substring? {
        guard title.contains("CLIP STUDIO PAINT"),
              let product = title.firstMatch(of: #/\h+[-–—]\h+CLIP STUDIO PAINT(?: EX| PRO| DEBUT)?\z/#) else { return nil }
        return title[..<product.range.lowerBound]
    }

    private static func canvas(_ title: Substring) -> WindowTitleMatch? {
        guard let metadata = title.firstMatch(of: #/\h+\(([^()\r\n]+)\)\z/#), metadata.range.lowerBound > title.startIndex,
              let size = metadata.1.prefixMatch(of: #/\d+(?:[.,，．]\d+)?\h*[xｘ×]\h*\d+(?:[.,，．]\d+)?\h*(?:px|mm|cm|in|pt)\h+/#) else { return nil }
        let view = metadata.1[size.range.upperBound...]
        guard view.wholeMatch(of: #/\d+(?:[.,，．]\d+)?\h*dpi\h+\d+(?:[.,，．]\d+)?\h*[%％](?:\h+(?:RGB|CMYK|Gray|Grayscale|Monochrome|グレー|モノクロ|灰度|黑白)(?:/[^()\r\n]+)?)?/#) != nil else { return nil }
        return .document(title[..<metadata.range.lowerBound].removingTrailingAsterisk())
    }
}

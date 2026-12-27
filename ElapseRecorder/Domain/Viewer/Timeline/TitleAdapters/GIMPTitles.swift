nonisolated enum GIMPTitles: String, WindowTitleAdapter {
    case gimp = "org.gimp.gimp"
    case gimp210 = "org.gimp.gimp-2.10"
    case gimp30 = "org.gimp.gimp-3.0"
    case gimp32 = "org.gimp.gimp-3.2"

    func match(_ title: Substring) -> WindowTitleMatch? {
        // GIMP's default %D*%f-%p.%i (%t, %o, %L) %wx%h: keep both image and view IDs.
        guard let metadata = title.firstMatch(of: #/(-\d+\.\d+) \((?:[^()\r\n]|\([^()\r\n]*\))+, \d+\h*(?:layers?|个图层|圖層|レイヤー)\) \d+[x×]\d+ [–-] GIMP\z/#),
              metadata.range.lowerBound > title.startIndex else { return nil }
        let name = title[..<metadata.1.endIndex]
        return .document(name.first == "*" ? name.dropFirst() : name)
    }
}

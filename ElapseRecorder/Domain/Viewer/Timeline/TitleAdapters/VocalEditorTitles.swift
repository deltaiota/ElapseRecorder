nonisolated enum VocalEditorTitles: WindowTitleAdapter {
    case vocaloid
    case synthesizerV

    init?(bundleIdentifier: String) {
        switch bundleIdentifier {
        case "com.yamaha.vocaloid5-editor", "com.yamaha.vocaloid6-editor", "com.yamaha.vocaloid7-editor": self = .vocaloid
        case "com.dreamtonics.svstudio.pro", "com.dreamtonics.svstudio.basic", "com.dreamtonics.svstudio2.pro": self = .synthesizerV
        default: return nil
        }
    }

    func match(_ title: Substring) -> WindowTitleMatch? {
        switch self {
        case .vocaloid:
            project(in: title, editor: #/VOCALOID[567] Editor/#, extensions: #/(?i:vprx?|vsqx|ppsf)/#)
        case .synthesizerV:
            project(in: title, editor: #/Synthesizer V Studio(?: 2)?(?: Pro| Basic)?/#, extensions: #/(?i:svp|s5p)/#)
        }
    }

    private func project(in title: Substring, editor: Regex<Substring>, extensions: Regex<Substring>) -> WindowTitleMatch? {
        let name: Substring
        if let product = title.prefixMatch(of: editor),
           let separator = title[product.range.upperBound...].prefixMatch(of: #/\h+[-–—]\h+/#),
           separator.range.upperBound < title.endIndex
        {
            name = title[separator.range.upperBound...]
        } else if let separator = title.lastIndex(where: { "-–—".contains($0) }),
                  let leading = title[..<separator].last, leading.isWhitespace,
                  let tail = title[separator...].dropFirst().first, tail.isWhitespace,
                  title[separator...].dropFirst(2).wholeMatch(of: editor) != nil
        {
            name = title[..<separator].dropLast()
            guard !name.isEmpty else { return nil }
        } else {
            return .modifiedFile(title, extensions: extensions)
        }
        return .document(name.removingEditedStatus().removingTrailingAsterisk())
    }
}

import Foundation

/// Interpret the title only when reading the library. Capture history stays verbatim.
nonisolated enum WindowTitleRules {
    case affinity, photoshop, krita, blender, flStudio, other

    init(bundleIdentifier: String) {
        switch bundleIdentifier.lowercased() {
        case "com.canva.affinity", "com.seriflabs.affinitydesigner", "com.seriflabs.affinitydesigner2",
             "com.seriflabs.affinityphoto", "com.seriflabs.affinityphoto2",
             "com.seriflabs.affinitypublisher", "com.seriflabs.affinitypublisher2": self = .affinity
        case "com.adobe.photoshop": self = .photoshop
        case "org.krita": self = .krita
        case "org.blenderfoundation.blender": self = .blender
        case "com.image-line.flstudio": self = .flStudio
        default: self = .other
        }
    }

    nonisolated enum Match: Equatable {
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

        /// Without a known editor format, a single percentage may be part of the filename.
        func confirmedZoom(with next: Self) -> Substring? {
            guard case let .possibleZoom(stem, marker, value) = self,
                  case let .possibleZoom(other, nextMarker, nextValue) = next,
                  stem == other, marker == nextMarker, value != nextValue else { return nil }
            return stem
        }
    }

    func match(_ raw: String?) -> Match {
        guard let raw, !raw.isEmpty else { return .document(nil) }
        let title = raw[...]
        switch self {
        case .krita:
            // KisView appends KFormat's localized image size, then Qt's modified marker.
            let suffix = title.firstMatch(of: #/(?:\h+\(\d+(?:[.,\h]\d+)*\h+(?:[KMGT]i?B|B)\)(?:\h*\*)?|\h*\*)\z/#)
            if let suffix, suffix.range.lowerBound > title.startIndex { return .document(title[..<suffix.range.lowerBound]) }
        case .blender:
            return .document(title.hasPrefix("* ") ? title.dropFirst(2) : title)
        case .flStudio: return studioTitle(title)
        case .affinity: return affinityTitle(title)
        case .photoshop:
            let status = title.firstMatch(of: #/\h*\((?:[^()]*,\h*)?(?:RGB|CMYK|Lab|Gray|Grayscale)\/(?:8|16|32)[*#]?\)\h*\*?\z/#)
            return zoom(in: title[..<(status?.range.lowerBound ?? title.endIndex)]) ?? .document(title)
        case .other: return otherTitle(title)
        }
        return .document(title)
    }

    private func studioTitle(_ title: Substring) -> Match {
        if let render = title.wholeMatch(of: #/(Rendering):\h*\d+\/\d+/#) { return .progress(render.1) }
        guard let dirty = title.firstMatch(of: #/\*\.flp - FL Studio \d+(?:\.\d+)*\z/#) else { return .document(title) }
        var name = title.base
        name.remove(at: dirty.range.lowerBound)
        return .document(name[...])
    }

    private func affinityTitle(_ title: Substring) -> Match {
        if title.last == "%" || title.last == "％" { return zoom(in: title) ?? .document(title) }
        if let loading = title.wholeMatch(of: #/(Affinity - (?:正在加载|Loading))\h*\d+\h*(?:个文档|documents?)/#) {
            return .progress(loading.1)
        }
        if let exporting = title.wholeMatch(of: #/((?:正在)?导出|Export(?:ing)?)(?:\h+\(\d+%\))?/#) {
            return .progress(exporting.1)
        }
        let status = title.firstMatch(of: #/\h*(?:\[(?:正在加载|Loading)\h*\d+\h*[%％]\]|[（(](?:正在加载|Loading)\h*\d+\h*(?:个文档|documents?)[)）]|\*)\z/#)
        return zoom(in: title[..<(status?.range.lowerBound ?? title.endIndex)]) ?? .document(title)
    }

    private func otherTitle(_ title: Substring) -> Match {
        if title.contains("CLIP STUDIO PAINT"),
           let info = title.firstMatch(of: #/\*?\h+\(\d+\h*[x×]\h*\d+px\h+\d+dpi\h+\d+(?:[.,]\d+)?%[^)]*\) - CLIP STUDIO PAINT(?: EX| PRO| DEBUT)?\z/#)
        { return .document(title[..<info.range.lowerBound]) }
        return zoom(in: title) ?? .document(title)
    }

    private func zoom(in title: Substring) -> Match? {
        guard let last = title.last, "%％)）".contains(last),
              let suffix = title.firstMatch(of: #/\h+([@＠(（])\h*(\d+(?:[.,，．]\d+)?)\h*[%％]\h*([)）]?)\z/#),
              suffix.range.lowerBound > title.startIndex else { return nil }
        let stem = title[..<suffix.range.lowerBound]
        switch (suffix.1, suffix.3) {
        case ("@", ""), ("＠", ""):
            if self != .other { return .document(stem) }
        case ("(", ")"), ("（", "）"): break
        default: return nil
        }
        return .possibleZoom(stem, marker: suffix.1, value: suffix.2)
    }
}

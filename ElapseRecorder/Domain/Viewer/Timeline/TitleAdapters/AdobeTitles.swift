nonisolated enum AdobeTitles: WindowTitleAdapter {
    case photoshop, illustrator, inDesign, afterEffects, premierePro, audition, acrobat

    init?(bundleIdentifier: String) {
        switch bundleIdentifier {
        case "com.adobe.photoshop": self = .photoshop
        case "com.adobe.illustrator": self = .illustrator
        case "com.adobe.indesign": self = .inDesign
        case "com.adobe.aftereffects", "com.adobe.aftereffects.application": self = .afterEffects
        case "com.adobe.audition": self = .audition
        case "com.adobe.acrobat.pro", "com.adobe.reader": self = .acrobat
        default:
            guard bundleIdentifier.wholeMatch(of: #/com\.adobe\.premierepro(?:\.(?:cc13|1[4-9]|[2-9][0-9]))?/#) != nil else { return nil }
            self = .premierePro
        }
    }

    func match(_ title: Substring) -> WindowTitleMatch? {
        switch self {
        case .photoshop:
            // A layer can contain parentheses too. Don't start the match in the filename.
            let status = title.firstMatch(of: #/\h*\((?:(?:[^()\r\n]|\([^()\r\n]*\))*[,，]\h*)?(?:RGB|CMYK|Lab|Gray|Grayscale)/(?:8|16|32)[*#]?\)\h*\*?\z/#)
            return canvas(title, before: status?.range.lowerBound, extensions: #/(?i:psd|psb)/#)
        case .illustrator:
            let status = title.firstMatch(of: #/\h*\((?:RGB|CMYK)\h*\/\h*(?:(?:CPU|GPU)\h+)?(?:Preview|Outline|Pixel Preview|Overprint Preview|预览|轮廓|像素预览|叠印预览)\)\h*\*?\z/#)
            return canvas(title, before: status?.range.lowerBound, extensions: #/(?i:ai|ait|eps)/#)
        case .inDesign:
            let status = title.firstMatch(of: #/\h+\[(?:(?:CPU|GPU|Overprint) Preview|Preview)\]\z/#)
            return canvas(title, before: status?.range.lowerBound, extensions: #/(?i:indd|indt|idml)/#)
        case .afterEffects:
            return project(title, editor: #/Adobe After Effects(?: 20[0-9]{2})? - /#, extensions: #/(?i:aep|aepx|aet)/#)
        case .premierePro:
            return project(title, editor: #/Adobe Premiere Pro(?: 20[0-9]{2})? - /#, extensions: #/(?i:prproj)/#)
        case .audition:
            return project(title, editor: #/Adobe Audition(?: 20[0-9]{2})? - /#, extensions: #/(?i:sesx|ses)/#)
        case .acrobat:
            // A PDF can expose an arbitrary metadata title rather than a filename.
            let product = title.firstMatch(of: #/ - Adobe Acrobat(?: Reader| Pro)?(?: DC)?\z/#)
            let name = title[..<(product?.range.lowerBound ?? title.endIndex)].removingTrailingAsterisk()
            return name.hasFileExtension(#/(?i:pdf)/#) ? .document(name) : nil
        }
    }

    private func canvas(_ title: Substring, before status: String.Index?, extensions: Regex<Substring>) -> WindowTitleMatch? {
        let view = title[..<(status ?? title.endIndex)]
        if let zoom = WindowTitleMatch.zoom(in: view, confirmed: true) {
            guard case let .document(name?) = zoom else { return zoom }
            return .document(removingChangeMark(name))
        }
        // A layer or view mode is only a decoration in a known zoom signature.
        guard status == nil else { return nil }
        let name = removingChangeMark(title)
        return name.hasFileExtension(extensions) ? .document(name) : nil
    }

    private func removingChangeMark(_ title: Substring) -> Substring {
        if self == .inDesign, title.first == "*", title != "*" { return title.dropFirst() }
        return title.removingTrailingAsterisk()
    }

    private func project(_ title: Substring, editor: Regex<Substring>, extensions: Regex<Substring>) -> WindowTitleMatch? {
        let start = title.prefixMatch(of: editor)?.range.upperBound ?? title.startIndex
        let file = title[start...].removingTrailingAsterisk()
        return file.hasFileExtension(extensions) ? .document(file) : nil
    }
}

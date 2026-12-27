nonisolated enum CADTitles: WindowTitleAdapter {
    case autoCAD
    case freeCAD
    case sketchUp(year: Substring)

    init?(bundleIdentifier: String) {
        switch bundleIdentifier {
        case "org.freecadteam.freecad", "org.freecadweb.freecad": self = .freeCAD
        default:
            if bundleIdentifier.wholeMatch(of: #/com\.autodesk\.autocad(?:lt)?(?:20[0-9]{2}(?:_standalone)?)?/#) != nil {
                self = .autoCAD
            } else if let version = bundleIdentifier.wholeMatch(of: #/com\.sketchup\.sketchup\.(20[0-9]{2})/#) {
                self = .sketchUp(year: version.1)
            } else {
                return nil
            }
        }
    }

    func match(_ title: Substring) -> WindowTitleMatch? {
        switch self {
        case .autoCAD:
            let product = title.prefixMatch(of: #/(?:Autodesk )?AutoCAD(?: LT)?(?: 20[0-9]{2})? - /#)
            let drawing = title[(product?.range.upperBound ?? title.startIndex)...].removingTrailingAsterisk()
            guard drawing.hasFileExtension(#/(?i:dwg|dws|dwt|dxf)/#) || drawing.wholeMatch(of: #/Drawing\d+/#) != nil else { return nil }
            return .document(drawing)
        case .freeCAD:
            return freeCADTitle(title)
        case let .sketchUp(year):
            guard let product = title.firstMatch(of: #/ - SketchUp(?: Pro)? (20[0-9]{2})\z/#), product.1 == year,
                  product.range.lowerBound > title.startIndex else { return .modifiedFile(title, extensions: #/(?i:skp)/#) }
            return .document(title[..<product.range.lowerBound].removingTrailingAsterisk())
        }
    }

    private func freeCADTitle(_ title: Substring) -> WindowTitleMatch? {
        guard let app = title.firstMatch(of: #/ - FreeCAD(?: \d+\.\d+\.\d+[^\h]*)?(?: \(Safe Mode\))?\z/#) else {
            return .modifiedFile(title, extensions: #/(?i:fcstd)/#)
        }
        var document = title[..<app.range.lowerBound]
        // Qt replaces [*] in "[*] <name> - FreeCAD" and can leave a leading space.
        if document.hasPrefix("* ") {
            document = document.dropFirst(2)
        } else if document.first == " " {
            document = document.dropFirst()
        }
        if document.firstMatch(of: #/ : \d+\*\z/#) != nil { document = document.dropLast() }
        return document.isEmpty ? nil : .document(document)
    }
}

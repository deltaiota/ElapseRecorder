nonisolated enum AffinityTitles: String, WindowTitleAdapter {
    case affinity = "com.canva.affinity"
    case designer = "com.seriflabs.affinitydesigner"
    case designer2 = "com.seriflabs.affinitydesigner2"
    case photo = "com.seriflabs.affinityphoto"
    case photo2 = "com.seriflabs.affinityphoto2"
    case publisher = "com.seriflabs.affinitypublisher"
    case publisher2 = "com.seriflabs.affinitypublisher2"

    func match(_ title: Substring) -> WindowTitleMatch? {
        if title.last == "%" || title.last == "％" { return .zoom(in: title, confirmed: true) }
        if let loading = title.wholeMatch(of: #/(Affinity - (?:正在加载|Loading))\h*\d+\h*(?:个文档|documents?)/#) {
            return .progress(loading.1)
        }
        if let exporting = title.wholeMatch(of: #/((?:正在)?导出|Export(?:ing)?)(?:\h+\(\d+%\))?/#) {
            return .progress(exporting.1)
        }
        let status = title.firstMatch(of: #/\h*(?:\[(?:正在加载|Loading)\h*\d+\h*[%％]\]|[（(](?:正在加载|Loading)\h*\d+\h*(?:个文档|documents?)[)）]|\*)\z/#)
        return .zoom(in: title[..<(status?.range.lowerBound ?? title.endIndex)], confirmed: true)
    }
}

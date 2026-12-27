nonisolated enum WPSTitles: String, WindowTitleAdapter {
    case office = "com.kingsoft.wpsoffice.mac"

    func match(_ title: Substring) -> WindowTitleMatch? {
        let product = title.firstMatch(of: #/ - WPS(?: (?:Office|Writer|Spreadsheets|Presentation)|\h?(?:文字|表格|演示))\z/#)
        guard product != nil || title.last == "*" else { return nil }
        let document = title[..<(product?.range.lowerBound ?? title.endIndex)].removingTrailingAsterisk()
        guard document.hasFileExtension(#/(?i:wps|wpt|et|ett|dps|dpt|doc[xm]?|xls[xm]?|ppt[xm]?|csv|pdf)/#) else { return nil }
        return .document(document)
    }
}

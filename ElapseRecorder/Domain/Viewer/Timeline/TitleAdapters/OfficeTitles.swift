nonisolated enum OfficeTitles: String, WindowTitleAdapter {
    case word = "com.microsoft.word"
    case excel = "com.microsoft.excel"
    case powerPoint = "com.microsoft.powerpoint"

    func match(_ title: Substring) -> WindowTitleMatch? {
        let product = title.firstMatch(of: #/\h+[-–—]\h+(?:Microsoft )?(Word|Excel|PowerPoint)\z/#)
        var document = title[..<(product?.range.lowerBound ?? title.endIndex)]
        if let status = document.firstMatch(of: #/\h+[-–—·•]\h+(?i:(?:auto)?saved(?:\h+to\h+(?:my\h+mac|onedrive|sharepoint))?|saving(?:\.{3}|…)|已(?:自动)?保存(?:到\h*(?:我的\h*Mac|本机|OneDrive|SharePoint))?|正在保存(?:\.{3}|…))\z/#),
           status.range.lowerBound > title.startIndex
        {
            document = title[..<status.range.lowerBound]
        }
        if let mode = document.firstMatch(of: #/\h+\[(?:Compatibility Mode|兼容模式|Read-Only|只读)\]\z/#),
           mode.range.lowerBound > document.startIndex
        {
            document = document[..<mode.range.lowerBound]
        }
        if let product, product.1 != productName { return nil }
        if let file = WindowTitleMatch.modifiedFile(document, extensions: extensions) { return file }
        if product != nil, !document.hasFileExtension(extensions) { return nil }
        return document.endIndex == title.endIndex ? nil : .document(document)
    }

    private var productName: Substring {
        switch self {
        case .word: "Word"
        case .excel: "Excel"
        case .powerPoint: "PowerPoint"
        }
    }

    private var extensions: Regex<Substring> {
        switch self {
        case .word: #/(?i:doc[xm]?|dot[xm]?|rtf|txt|odt)/#
        // Excel can show more than one view of a workbook. Keep the view number.
        case .excel: #/(?i:(?:xls[xmb]?|xlt[xm]?|csv|ods)(?::[1-9]\d*)?)/#
        case .powerPoint: #/(?i:ppt[xm]?|pps[xm]?|pot[xm]?|odp)/#
        }
    }
}

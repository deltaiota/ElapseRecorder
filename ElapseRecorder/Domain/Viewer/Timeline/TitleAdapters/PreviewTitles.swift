nonisolated enum PreviewTitles: String, WindowTitleAdapter {
    case preview = "com.apple.preview"

    func match(_ title: Substring) -> WindowTitleMatch? {
        let document = title.removingEditedStatus()
        if let page = document.firstMatch(of: #/\h*(?:\((?:[Pp]age \d+ of \d+|(?:页码：|頁面)\d+/\d+|\d+\h*/\h*\d+ページ)\)|（(?:页码：|頁面)\d+/\d+）)\z/#),
           page.range.lowerBound > document.startIndex
        {
            return .document(document[..<page.range.lowerBound])
        }
        return document.endIndex == title.endIndex ? nil : .document(document)
    }
}

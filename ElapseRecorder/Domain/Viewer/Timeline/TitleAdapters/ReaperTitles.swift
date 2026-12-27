nonisolated enum ReaperTitles: String, WindowTitleAdapter {
    case reaper = "com.cockos.reaper"

    func match(_ title: Substring) -> WindowTitleMatch? {
        if let product = title.firstMatch(of: #/(?: \[modified\])? - REAPER v\d+\.\d+(?:/\w+)?(?: - (?:Registered to .+|EVALUATION LICENSE))?\z/#),
           product.range.lowerBound > title.startIndex
        {
            return .document(title[..<product.range.lowerBound])
        }
        if let project = title.wholeMatch(of: #/(.+\.(?i:rpp)) \[modified\]/#) { return .document(project.1) }
        return nil
    }
}

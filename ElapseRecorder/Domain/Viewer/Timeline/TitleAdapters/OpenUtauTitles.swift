nonisolated enum OpenUtauTitles: String, WindowTitleAdapter {
    case openUtau = "com.stakira.openutau"

    func match(_ title: Substring) -> WindowTitleMatch? {
        // MainWindowViewModel wraps the full path, including any brackets in the filename.
        guard let project = title.wholeMatch(of: #/\*?OpenUtau v\d+(?:\.\d+)+(?: \([^)]+\))? \[(.+)\]/#) else { return nil }
        return .document(project.1)
    }
}

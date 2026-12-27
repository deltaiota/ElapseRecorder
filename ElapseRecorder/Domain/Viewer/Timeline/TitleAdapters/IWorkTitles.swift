nonisolated enum IWorkTitles: String, WindowTitleAdapter {
    case pages = "com.apple.pages"
    case classicPages = "com.apple.iwork.pages"
    case numbers = "com.apple.numbers"
    case classicNumbers = "com.apple.iwork.numbers"
    case keynote = "com.apple.keynote"
    case classicKeynote = "com.apple.iwork.keynote"

    func match(_ title: Substring) -> WindowTitleMatch? {
        let name = title.removingEditedStatus()
        return name.endIndex == title.endIndex ? nil : .document(name)
    }
}

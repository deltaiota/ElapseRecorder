nonisolated enum QGISTitles: String, WindowTitleAdapter {
    case qgis = "org.qgis.qgis3"
    case classic = "org.qgis.qgis2"

    func match(_ title: Substring) -> WindowTitleMatch? {
        guard title.first == "*", title.firstMatch(of: #/ — QGIS(?: \[[^\]]+\])?\z/#) != nil else { return nil }
        return .document(title.dropFirst())
    }
}

nonisolated enum FLStudioTitles: String, WindowTitleAdapter {
    case studio = "com.image-line.flstudio"

    func match(_ title: Substring) -> WindowTitleMatch? {
        if let render = title.wholeMatch(of: #/(Rendering):\h*\d+\/\d+/#) { return .progress(render.1) }
        guard let dirty = title.firstMatch(of: #/\*\.flp - FL Studio \d+(?:\.\d+)*\z/#) else { return nil }
        var name = title.base
        name.remove(at: dirty.range.lowerBound)
        return .document(name[...])
    }
}

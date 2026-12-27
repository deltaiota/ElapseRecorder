nonisolated enum BlenderTitles: String, WindowTitleAdapter {
    case blender = "org.blenderfoundation.blender"

    func match(_ title: Substring) -> WindowTitleMatch? {
        guard title.hasPrefix("* ") else { return nil }
        let name = title.dropFirst(2)
        return name.isEmpty ? nil : .document(name)
    }
}

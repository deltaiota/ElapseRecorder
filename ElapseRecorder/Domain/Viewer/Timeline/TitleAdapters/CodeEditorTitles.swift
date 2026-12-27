nonisolated enum CodeEditorTitles: String, WindowTitleAdapter {
    case code = "com.microsoft.vscode"
    case insiders = "com.microsoft.vscodeinsiders"
    case oss = "com.visualstudio.code.oss"
    case codium = "com.vscodium"
    case cursor = "com.todesktop.230313mzl4w4u92"

    func match(_ title: Substring) -> WindowTitleMatch? {
        // VS Code's ${dirty} token, when enabled. Preserve workspace and remote host.
        guard title.hasPrefix("\u{25CF} ") else { return nil }
        let name = title.dropFirst(2)
        return name.isEmpty ? nil : .document(name)
    }
}

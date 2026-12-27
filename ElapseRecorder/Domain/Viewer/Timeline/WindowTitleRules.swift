/// Interpret titles only when reading the library. Capture history stays verbatim.
nonisolated struct WindowTitleRules: Sendable {
    private static let adapters: [any WindowTitleAdapter.Type] = [
        AffinityTitles.self,
        KritaTitles.self,
        BlenderTitles.self,
        FLStudioTitles.self,
        AdobeTitles.self,
        ClipStudioTitles.self,
        GIMPTitles.self,
        InkscapeTitles.self,
        OfficeTitles.self,
        IWorkTitles.self,
        WPSTitles.self,
        PreviewTitles.self,
        CodeEditorTitles.self,
        AbletonLiveTitles.self,
        VocalEditorTitles.self,
        OpenUtauTitles.self,
        ReaperTitles.self,
        CADTitles.self,
        QGISTitles.self,
    ]

    private static let signatures = adapters.compactMap { $0 as? any SelfIdentifyingTitleAdapter.Type }

    private let adapter: (any WindowTitleAdapter)?

    init(bundleIdentifier: String) {
        let identifier = bundleIdentifier.lowercased()
        for type in Self.adapters {
            if let match = type.init(bundleIdentifier: identifier) {
                adapter = match
                return
            }
        }
        adapter = nil
    }

    func match(_ raw: String?) -> WindowTitleMatch {
        guard let raw, !raw.isEmpty else { return .document(nil) }
        let title = raw[...]
        if let adapter { return adapter.match(title) ?? .document(title) }
        for type in Self.signatures {
            if let match = type.identify(title) { return match }
        }
        return .zoom(in: title, confirmed: false) ?? .document(title)
    }
}

import Defaults

nonisolated extension GridItemSize: Defaults.Serializable {}
nonisolated extension ExportPreset: Defaults.Serializable {}

nonisolated extension Defaults.Keys {
    static let showsLibraryDetails = Key<Bool>("showsLibraryDetails", default: false)
    static let screenshotGridItemSize = Key<GridItemSize>("screenshotGridItemSize", default: .default)
    static let lastExportPreset = Key<ExportPreset>("lastExportPreset", default: .default)
}

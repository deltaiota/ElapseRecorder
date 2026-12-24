import ComposableArchitecture

extension DependencyValues {
    var capturePreferencesClient: CapturePreferencesClient {
        get { self[CapturePreferencesClient.self] }
        set { self[CapturePreferencesClient.self] = newValue }
    }

    var perceptualHashClient: PerceptualHashClient {
        get { self[PerceptualHashClient.self] }
        set { self[PerceptualHashClient.self] = newValue }
    }

    var whitelistConfigurationClient: WhitelistConfigurationClient {
        get { self[WhitelistConfigurationClient.self] }
        set { self[WhitelistConfigurationClient.self] = newValue }
    }

    var fileStorageClient: FileStorageClient {
        get { self[FileStorageClient.self] }
        set { self[FileStorageClient.self] = newValue }
    }

    var persistenceClient: PersistenceClient {
        get { self[PersistenceClient.self] }
        set { self[PersistenceClient.self] = newValue }
    }

    var thumbnailClient: ThumbnailClient {
        get { self[ThumbnailClient.self] }
        set { self[ThumbnailClient.self] = newValue }
    }

    var fileRevealClient: FileRevealClient {
        get { self[FileRevealClient.self] }
        set { self[FileRevealClient.self] = newValue }
    }
}

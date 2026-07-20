import Foundation
import Observation

@MainActor
@Observable
final class AppSession {
    private let repository: any CatalogRepository
    private let preferences: PreferencesStore
    private let credentials: CredentialStore
    private var profileSelectionGeneration = 0
    private var pendingDeepLink: DeepLink?
    private var isStarting = false
    private var isSigningOut = false

    let library: LibraryModel
    let playback: PlaybackModel

    private(set) var phase = SessionPhase.launching
    private(set) var catalog: Catalog?
    private(set) var activeProfile: Profile?
    private(set) var activePlayback: CatalogTitle?
    var deepLinkedTitle: CatalogTitle?

    init(
        repository: any CatalogRepository = MockCatalogRepository(),
        preferences: PreferencesStore = PreferencesStore(),
        credentials: CredentialStore = CredentialStore()
    ) {
        self.repository = repository
        self.preferences = preferences
        self.credentials = credentials

        let library = LibraryModel(preferences: preferences)
        self.library = library
        playback = PlaybackModel(library: library)
    }

    func start() async {
        guard isStarting == false else { return }
        isStarting = true
        defer { isStarting = false }
        phase = .launching

        do {
            async let loadedCatalog = repository.fetchCatalog()
            async let hasCredential = credentials.hasCredential()
            async let activeProfileID = preferences.activeProfileID()
            let (catalog, isAuthenticated, storedProfileID) = try await (
                loadedCatalog,
                hasCredential,
                activeProfileID
            )
            self.catalog = catalog
            activeProfile = Profile.samples.first { $0.id == storedProfileID }
            resolvePendingDeepLink(in: catalog)

            if isAuthenticated, activeProfile != nil {
                if let storedProfileID {
                    await library.load(profileID: storedProfileID)
                }
                phase = .ready
            } else {
                phase = .choosingProfile
            }
        } catch is CancellationError {
            return
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func selectProfile(_ profile: Profile) async {
        guard phase == .choosingProfile else { return }
        profileSelectionGeneration += 1
        let generation = profileSelectionGeneration
        phase = .selectingProfile
        activeProfile = profile

        do {
            await library.load(profileID: profile.id)
            guard generation == profileSelectionGeneration else { return }
            await preferences.setActiveProfileID(profile.id)
            try await credentials.saveDemoCredential()
            guard generation == profileSelectionGeneration else { return }
            phase = .ready
        } catch is CancellationError {
            return
        } catch {
            guard generation == profileSelectionGeneration else { return }
            phase = .failed(error.localizedDescription)
        }
    }

    func chooseAnotherProfile() {
        profileSelectionGeneration += 1
        phase = .choosingProfile
    }

    func signOut() async {
        guard isSigningOut == false else { return }
        isSigningOut = true
        defer { isSigningOut = false }
        profileSelectionGeneration += 1
        await stopPlayback()
        let credentialError: Error?
        do {
            try await credentials.deleteCredential()
            credentialError = nil
        } catch {
            credentialError = error
        }
        await library.clear()
        activeProfile = nil
        phase = credentialError.map { .failed($0.localizedDescription) } ?? .choosingProfile
    }

    func play(_ title: CatalogTitle) {
        guard activePlayback == nil else { return }
        activePlayback = title
        playback.prepare(title)
    }

    func stopPlayback() async {
        await playback.stop()
        activePlayback = nil
    }

    func checkpointPlayback() async {
        await playback.checkpoint()
    }

    func handleURL(_ url: URL) {
        guard let deepLink = DeepLink(url: url) else { return }
        guard let catalog else {
            pendingDeepLink = deepLink
            return
        }
        deepLinkedTitle = catalog.title(id: deepLink.titleID)
    }

    private func resolvePendingDeepLink(in catalog: Catalog) {
        guard let pendingDeepLink else { return }
        deepLinkedTitle = catalog.title(id: pendingDeepLink.titleID)
        self.pendingDeepLink = nil
    }
}

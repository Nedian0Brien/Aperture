import Foundation
import Testing
@testable import NetflixVision

@MainActor
struct LibraryModelTests {
    @Test func togglingTitleUpdatesAndPersistsMyList() async throws {
        let suiteName = "NetflixVisionTests-\(UUID().uuidString)"
        let store = PreferencesStore(suiteName: suiteName)
        let library = LibraryModel(preferences: store)
        let catalog = try await MockCatalogRepository().fetchCatalog()
        let title = try #require(catalog.title(id: "northstar"))
        await library.load(profileID: "boris")

        await library.toggle(title)
        #expect(library.contains(title))
        #expect(await store.myListIDs(profileID: "boris").contains(title.id))

        await library.toggle(title)
        #expect(library.contains(title) == false)
        await store.removePersistentDomain()
    }

    @Test func playbackCheckpointUpdatesObservableState() async throws {
        let suiteName = "NetflixVisionTests-\(UUID().uuidString)"
        let store = PreferencesStore(suiteName: suiteName)
        let library = LibraryModel(preferences: store)
        let catalog = try await MockCatalogRepository().fetchCatalog()
        let title = try #require(catalog.title(id: "blue-hour"))
        await library.load(profileID: "boris")

        await library.saveProgress(position: 25, duration: 100, for: title)

        #expect(library.progress(for: title)?.fraction == 0.25)
        #expect(await store.allProgress(profileID: "boris")[title.id]?.position == 25)
        await store.removePersistentDomain()
    }
}

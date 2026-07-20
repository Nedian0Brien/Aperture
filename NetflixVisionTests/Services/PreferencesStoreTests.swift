import Foundation
import Testing
@testable import NetflixVision

struct PreferencesStoreTests {
    @Test func profileListAndProgressRoundTrip() async throws {
        let suiteName = "NetflixVisionTests-\(UUID().uuidString)"
        let store = PreferencesStore(suiteName: suiteName)

        await store.setActiveProfileID("boris")
        await store.setMyListIDs(["northstar", "blue-hour"], profileID: "boris")
        await store.saveProgress(
            PlaybackProgress(position: 44, duration: 100, updatedAt: 123),
            for: "northstar",
            profileID: "boris"
        )

        #expect(await store.activeProfileID() == "boris")
        #expect(await store.myListIDs(profileID: "boris") == ["northstar", "blue-hour"])
        #expect(await store.allProgress(profileID: "boris")["northstar"]?.position == 44)
        await store.removePersistentDomain()
    }

    @Test func clearRemovesSessionData() async throws {
        let suiteName = "NetflixVisionTests-\(UUID().uuidString)"
        let store = PreferencesStore(suiteName: suiteName)

        await store.setActiveProfileID("guest")
        await store.setMyListIDs(["northstar"], profileID: "guest")
        await store.clearSessionData(profileID: "guest")

        #expect(await store.activeProfileID() == nil)
        #expect(await store.myListIDs(profileID: "guest").isEmpty)
        #expect(await store.allProgress(profileID: "guest").isEmpty)
        await store.removePersistentDomain()
    }

    @Test func profileDataRemainsIsolated() async {
        let suiteName = "NetflixVisionTests-\(UUID().uuidString)"
        let store = PreferencesStore(suiteName: suiteName)

        await store.setMyListIDs(["northstar"], profileID: "boris")
        await store.setMyListIDs(["blue-hour"], profileID: "guest")

        #expect(await store.myListIDs(profileID: "boris") == ["northstar"])
        #expect(await store.myListIDs(profileID: "guest") == ["blue-hour"])
        await store.removePersistentDomain()
    }
}

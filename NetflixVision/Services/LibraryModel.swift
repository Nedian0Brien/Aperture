import Foundation
import Observation

@MainActor
@Observable
final class LibraryModel {
    private let preferences: PreferencesStore
    private(set) var profileID: String?

    private(set) var myListIDs = Set<String>()
    private(set) var progressByTitleID = [String: PlaybackProgress]()

    init(preferences: PreferencesStore) {
        self.preferences = preferences
    }

    func load(profileID: String) async {
        self.profileID = profileID
        async let storedList = preferences.myListIDs(profileID: profileID)
        async let storedProgress = preferences.allProgress(profileID: profileID)
        let (list, progress) = await (storedList, storedProgress)
        guard self.profileID == profileID else { return }
        myListIDs = list
        progressByTitleID = progress
    }

    func contains(_ title: CatalogTitle) -> Bool {
        myListIDs.contains(title.id)
    }

    func toggle(_ title: CatalogTitle) async {
        guard let profileID else { return }
        let updatedIdentifiers = await preferences.toggleMyListID(title.id, profileID: profileID)
        guard self.profileID == profileID else { return }
        myListIDs = updatedIdentifiers
    }

    func progress(for title: CatalogTitle) -> PlaybackProgress? {
        progressByTitleID[title.id]
    }

    func saveProgress(position: Double, duration: Double, for title: CatalogTitle) async {
        guard let profileID else { return }
        let progress = PlaybackProgress.checkpoint(
            position: position,
            duration: duration,
            timestamp: Date.now.timeIntervalSince1970
        )
        await saveProgress(progress, for: title, expectedProfileID: profileID)
    }

    func saveProgress(
        _ progress: PlaybackProgress,
        for title: CatalogTitle,
        expectedProfileID: String
    ) async {
        guard profileID == expectedProfileID else { return }
        if let existing = progressByTitleID[title.id], existing.updatedAt > progress.updatedAt {
            return
        }
        progressByTitleID[title.id] = progress
        await preferences.saveProgress(progress, for: title.id, profileID: expectedProfileID)
    }

    func clear() async {
        let currentProfileID = profileID
        profileID = nil
        myListIDs.removeAll()
        progressByTitleID.removeAll()
        await preferences.clearSessionData(profileID: currentProfileID)
    }
}

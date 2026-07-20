import Foundation

actor PreferencesStore {
    private enum Key {
        static let activeProfileID = "session.activeProfileID"

        static func myListIDs(profileID: String) -> String {
            "profile.\(profileID).library.myListIDs"
        }

        static func playbackProgress(profileID: String) -> String {
            "profile.\(profileID).playback.progress"
        }
    }

    private let defaults: UserDefaults
    private let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
        defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    func activeProfileID() -> String? {
        defaults.string(forKey: Key.activeProfileID)
    }

    func setActiveProfileID(_ profileID: String?) {
        if let profileID {
            defaults.set(profileID, forKey: Key.activeProfileID)
        } else {
            defaults.removeObject(forKey: Key.activeProfileID)
        }
    }

    func myListIDs(profileID: String) -> Set<String> {
        Set(defaults.stringArray(forKey: Key.myListIDs(profileID: profileID)) ?? [])
    }

    func setMyListIDs(_ identifiers: Set<String>, profileID: String) {
        defaults.set(identifiers.sorted(), forKey: Key.myListIDs(profileID: profileID))
    }

    func toggleMyListID(_ titleID: String, profileID: String) -> Set<String> {
        var identifiers = myListIDs(profileID: profileID)
        if identifiers.remove(titleID) == nil {
            identifiers.insert(titleID)
        }
        setMyListIDs(identifiers, profileID: profileID)
        return identifiers
    }

    func allProgress(profileID: String) -> [String: PlaybackProgress] {
        guard let data = defaults.data(forKey: Key.playbackProgress(profileID: profileID)) else { return [:] }
        return (try? JSONDecoder().decode([String: PlaybackProgress].self, from: data)) ?? [:]
    }

    func saveProgress(_ progress: PlaybackProgress, for titleID: String, profileID: String) {
        var storedProgress = allProgress(profileID: profileID)
        if let existing = storedProgress[titleID], existing.updatedAt > progress.updatedAt {
            return
        }
        storedProgress[titleID] = progress

        if let data = try? JSONEncoder().encode(storedProgress) {
            defaults.set(data, forKey: Key.playbackProgress(profileID: profileID))
        }
    }

    func clearSessionData(profileID: String?) {
        defaults.removeObject(forKey: Key.activeProfileID)
        guard let profileID else { return }
        defaults.removeObject(forKey: Key.myListIDs(profileID: profileID))
        defaults.removeObject(forKey: Key.playbackProgress(profileID: profileID))
    }

    func removePersistentDomain() {
        guard let suiteName else { return }
        defaults.removePersistentDomain(forName: suiteName)
    }
}

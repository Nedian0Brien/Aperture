struct PlaybackProgress: Codable, Equatable, Sendable {
    let position: Double
    let duration: Double
    let updatedAt: Double

    var fraction: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    var isCompleted: Bool {
        fraction >= 0.95
    }

    static func checkpoint(position: Double, duration: Double, timestamp: Double) -> PlaybackProgress {
        PlaybackProgress(
            position: max(position, 0),
            duration: max(duration, 0),
            updatedAt: timestamp
        )
    }
}

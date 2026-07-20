import Testing
@testable import NetflixVision

struct PlaybackProgressTests {
    @Test(arguments: [
        (position: -10.0, duration: 100.0, expected: 0.0),
        (position: 50.0, duration: 100.0, expected: 0.5),
        (position: 150.0, duration: 100.0, expected: 1.0),
        (position: 20.0, duration: 0.0, expected: 0.0)
    ])
    func fractionIsClamped(values: (position: Double, duration: Double, expected: Double)) {
        let progress = PlaybackProgress.checkpoint(
            position: values.position,
            duration: values.duration,
            timestamp: 100
        )

        #expect(progress.fraction == values.expected)
    }

    @Test func completionBeginsAtNinetyFivePercent() {
        let incomplete = PlaybackProgress(position: 94, duration: 100, updatedAt: 1)
        let complete = PlaybackProgress(position: 95, duration: 100, updatedAt: 1)

        #expect(incomplete.isCompleted == false)
        #expect(complete.isCompleted)
    }
}

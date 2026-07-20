import AVFoundation
import AVKit
import Observation
import OSLog
import SwiftUI

@MainActor
@Observable
final class PlaybackModel: NSObject, AVExperienceController.Delegate, AVPlayerViewControllerDelegate {
    private(set) var title: CatalogTitle?
    private(set) var currentTime = 0.0
    private(set) var duration = 0.0
    private(set) var isPlaying = false
    private(set) var errorMessage: String?
    private(set) var didReturnFromExpandedExperience = false
    private(set) var didRequestDismissal = false
    private(set) var needsFallbackDismissButton = false
    private(set) var isPictureInPictureActive = false

    private let player = AVPlayer()
    private let library: LibraryModel
    private let logger = Logger(
        subsystem: "com.supersimpleapps.netflixvision",
        category: "Playback"
    )
    private var playerViewController: AVPlayerViewController?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var persistenceTask: Task<Void, Never>?
    private var interruptionTask: Task<Void, Never>?
    private var routeChangeTask: Task<Void, Never>?
    private var completionTask: Task<Void, Never>?
    private var failureTask: Task<Void, Never>?
    private var playbackProfileID: String?
    private var lastCheckpointPosition: Double?
    private var wasPlayingBeforeInterruption = false
    private var interruptedItem: AVPlayerItem?
    private var wasShowingIntroAction = false
    private var isStopping = false

    init(library: LibraryModel) {
        self.library = library
        super.init()
        observePlaybackStatus()
        observeAudioSession()
        observePlaybackNotifications()
        addTimeObserver()
    }

    isolated deinit {
        persistenceTask?.cancel()
        interruptionTask?.cancel()
        routeChangeTask?.cancel()
        completionTask?.cancel()
        failureTask?.cancel()
        removeTimeObserver()
        statusObservation?.invalidate()
    }

    func makePlayerViewController() -> AVPlayerViewController {
        if let playerViewController {
            return playerViewController
        }

        let controller = AVPlayerViewController()
        controller.player = player
        controller.delegate = self
        controller.allowsPictureInPicturePlayback = title?.playbackFeatures.supportsPictureInPicture ?? false
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = true
        controller.contextualActions = contextualActions
        controller.customInfoViewControllers = infoViewControllers

        let experienceController = controller.experienceController
        experienceController.delegate = self
        experienceController.allowedExperiences = .recommended(excluding: [.multiview])
        var configuration = experienceController.configuration
        configuration.expanded.automaticTransitionToImmersive = .none
        experienceController.configuration = configuration

        playerViewController = controller
        wasShowingIntroAction = shouldShowIntroAction
        return controller
    }

    func prepare(_ title: CatalogTitle) {
        self.title = title
        playbackProfileID = library.profileID
        currentTime = 0
        duration = 0
        errorMessage = nil
        didReturnFromExpandedExperience = false
        didRequestDismissal = false
        needsFallbackDismissButton = false
        isPictureInPictureActive = false
        lastCheckpointPosition = nil
        wasShowingIntroAction = false

        configureAudioSession()

        let item = AVPlayerItem(url: title.streamURL)
        item.externalMetadata = metadataItems(for: title)
        player.replaceCurrentItem(with: item)

        if let saved = library.progress(for: title), saved.isCompleted == false, saved.position > 5 {
            let resumeTime = CMTime(seconds: saved.position, preferredTimescale: 600)
            player.seek(to: resumeTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }

        player.play()
    }

    func enterExpandedExperience() async {
        let experienceController = makePlayerViewController().experienceController
        guard experienceController.experience == .embedded else { return }

        let result = await experienceController.transition(to: .expanded)
        if case .reversed(let reason) = result {
            needsFallbackDismissButton = true
            logger.error("Expanded playback transition was reversed: \(String(describing: reason), privacy: .public)")
        }
    }

    func checkpoint() async {
        guard let snapshot = progressSnapshot() else { return }
        await save(snapshot)
    }

    func handleBackgrounding() async {
        if isPictureInPictureActive {
            await checkpoint()
            return
        }

        player.pause()
        await checkpoint()
        deactivateAudioSession()
    }

    func stop() async {
        guard isStopping == false else { return }
        isStopping = true
        defer { isStopping = false }

        player.pause()
        let finalSnapshot = progressSnapshot()

        if let experienceController = playerViewController?.experienceController,
           experienceController.experience != .embedded {
            _ = await experienceController.transition(to: .embedded)
        }

        let pendingTask = persistenceTask
        persistenceTask = nil
        pendingTask?.cancel()
        await pendingTask?.value

        if let finalSnapshot {
            await save(finalSnapshot)
        }

        player.replaceCurrentItem(with: nil)
        deactivateAudioSession()
        playerViewController = nil
        title = nil
        playbackProfileID = nil
        currentTime = 0
        duration = 0
        isPlaying = false
        didReturnFromExpandedExperience = false
        didRequestDismissal = false
        needsFallbackDismissButton = false
        isPictureInPictureActive = false
        lastCheckpointPosition = nil
        interruptedItem = nil
        wasPlayingBeforeInterruption = false
    }

    var contextualActions: [UIAction] {
        let dismiss = UIAction(
            title: String(localized: "Back to Details"),
            image: UIImage(systemName: "chevron.backward")
        ) { [weak self] _ in
            Task { @MainActor in
                self?.didRequestDismissal = true
            }
        }

        guard let introEndSeconds = title?.playbackFeatures.introEndSeconds,
              currentTime < introEndSeconds
        else { return [dismiss] }

        let player = player
        let skipIntro = UIAction(
            title: String(localized: "Skip Intro"),
            image: UIImage(systemName: "forward.fill")
        ) { _ in
            player.seek(to: CMTime(seconds: introEndSeconds, preferredTimescale: 600))
        }
        return [skipIntro, dismiss]
    }

    var infoViewControllers: [UIViewController] {
        guard let title else { return [] }
        let view = PlaybackInfoView(title: title)
        let controller = UIHostingController(rootView: view)
        controller.title = String(localized: "Details")
        controller.preferredContentSize = CGSize(width: 700, height: 250)
        return [controller]
    }

    private var shouldShowIntroAction: Bool {
        guard let introEndSeconds = title?.playbackFeatures.introEndSeconds else { return false }
        return currentTime < introEndSeconds
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()

        do {
            try session.setCategory(.playback, mode: .moviePlayback)
            try session.setIntendedSpatialExperience(
                .headTracked(soundStageSize: .large, anchoringStrategy: .automatic)
            )
            try session.setActive(true)
        } catch {
            errorMessage = String(localized: "Audio could not be configured. Playback will continue with the available output.")
            logger.error("Audio-session setup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func deactivateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            logger.error("Audio-session deactivation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func observePlaybackStatus() {
        statusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                self?.isPlaying = player.timeControlStatus == .playing
            }
        }
    }

    private func observeAudioSession() {
        let center = NotificationCenter.default

        interruptionTask = Task { [weak self] in
            for await notification in center.notifications(named: AVAudioSession.interruptionNotification) {
                guard let self,
                      let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: rawType)
                else { continue }

                switch type {
                case .began:
                    interruptedItem = player.currentItem
                    wasPlayingBeforeInterruption = player.timeControlStatus == .playing
                    player.pause()
                case .ended:
                    let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                    let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
                    let shouldResume = wasPlayingBeforeInterruption
                        && interruptedItem === player.currentItem
                        && options.contains(.shouldResume)
                    interruptedItem = nil
                    wasPlayingBeforeInterruption = false

                    if shouldResume {
                        do {
                            try AVAudioSession.sharedInstance().setActive(true)
                            player.play()
                        } catch {
                            logger.error("Audio-session reactivation failed: \(error.localizedDescription, privacy: .public)")
                        }
                    }
                @unknown default:
                    continue
                }
            }
        }

        routeChangeTask = Task { [weak self] in
            for await notification in center.notifications(named: AVAudioSession.routeChangeNotification) {
                guard let self,
                      let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
                      reason == .oldDeviceUnavailable
                else { continue }

                player.pause()
            }
        }
    }

    private func observePlaybackNotifications() {
        let center = NotificationCenter.default

        completionTask = Task { [weak self] in
            for await notification in center.notifications(named: .AVPlayerItemDidPlayToEndTime) {
                guard let self,
                      let item = notification.object as? AVPlayerItem,
                      item === player.currentItem,
                      let title,
                      let playbackProfileID,
                      duration > 0
                else { continue }

                currentTime = duration
                let progress = PlaybackProgress.checkpoint(
                    position: duration,
                    duration: duration,
                    timestamp: Date.now.timeIntervalSince1970
                )
                await library.saveProgress(progress, for: title, expectedProfileID: playbackProfileID)
            }
        }

        failureTask = Task { [weak self] in
            for await notification in center.notifications(named: .AVPlayerItemFailedToPlayToEndTime) {
                guard let self,
                      let item = notification.object as? AVPlayerItem,
                      item === player.currentItem
                else { continue }

                let underlyingError = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                errorMessage = underlyingError?.localizedDescription
                    ?? String(localized: "Playback stopped unexpectedly. Please try again.")
            }
        }
    }

    private func addTimeObserver() {
        removeTimeObserver()
        let interval = CMTime(seconds: 1, preferredTimescale: 1)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                self?.handleTimeUpdate(time)
            }
        }
    }

    private func handleTimeUpdate(_ time: CMTime) {
        guard let item = player.currentItem else { return }
        let seconds = time.seconds
        let itemDuration = item.duration.seconds

        if seconds.isFinite {
            currentTime = max(seconds, 0)
        }
        if itemDuration.isFinite {
            duration = max(itemDuration, 0)
        }

        updateContextualActionsIfNeeded()

        guard currentTime > 0,
              duration > 0,
              lastCheckpointPosition.map({ abs(currentTime - $0) >= 10 }) ?? true,
              let snapshot = progressSnapshot()
        else { return }

        lastCheckpointPosition = currentTime
        persistenceTask?.cancel()
        persistenceTask = Task { [library, snapshot] in
            guard Task.isCancelled == false else { return }
            await library.saveProgress(
                snapshot.progress,
                for: snapshot.title,
                expectedProfileID: snapshot.profileID
            )
        }
    }

    private func updateContextualActionsIfNeeded() {
        let isShowingIntroAction = shouldShowIntroAction
        guard isShowingIntroAction != wasShowingIntroAction else { return }
        wasShowingIntroAction = isShowingIntroAction
        playerViewController?.contextualActions = contextualActions
    }

    private func progressSnapshot() -> ProgressSnapshot? {
        guard let title,
              let playbackProfileID,
              currentTime.isFinite,
              duration.isFinite,
              duration > 0
        else { return nil }

        let progress = PlaybackProgress.checkpoint(
            position: currentTime,
            duration: duration,
            timestamp: Date.now.timeIntervalSince1970
        )
        return ProgressSnapshot(title: title, profileID: playbackProfileID, progress: progress)
    }

    private func save(_ snapshot: ProgressSnapshot) async {
        await library.saveProgress(
            snapshot.progress,
            for: snapshot.title,
            expectedProfileID: snapshot.profileID
        )
    }

    private func removeTimeObserver() {
        guard let timeObserver else { return }
        player.removeTimeObserver(timeObserver)
        self.timeObserver = nil
    }

    private func metadataItems(for title: CatalogTitle) -> [AVMetadataItem] {
        let values: [(AVMetadataIdentifier, Any)] = [
            (.commonIdentifierTitle, title.name),
            (.commonIdentifierDescription, title.synopsis),
            (.commonIdentifierCreationDate, title.year),
            (.iTunesMetadataContentRating, title.maturityRating),
            (.quickTimeMetadataGenre, title.genres)
        ]

        return values.map { identifier, value in
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as? NSCopying & NSObjectProtocol
            item.extendedLanguageTag = "und"
            return item
        }
    }

    func experienceController(
        _ controller: AVExperienceController,
        didChangeTransitionContext context: AVExperienceController.TransitionContext
    ) {
        guard case .finished(let result) = context.status,
              case .completed = result,
              context.fromExperience != .embedded,
              context.toExperience == .embedded,
              isPictureInPictureActive == false,
              isStopping == false
        else { return }

        didReturnFromExpandedExperience = true
    }

    func experienceController(
        _ controller: AVExperienceController,
        prepareForTransitionUsing context: AVExperienceController.TransitionContext
    ) async {}

    func experienceController(
        _ controller: AVExperienceController,
        didChangeAvailableExperiences availableExperiences: AVExperienceController.Experiences
    ) {}

    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isPictureInPictureActive = true
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isPictureInPictureActive = false
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        isPictureInPictureActive = false
        errorMessage = String(localized: "Picture in Picture could not start.")
        logger.error("Picture in Picture failed: \(error.localizedDescription, privacy: .public)")
    }
}

private struct ProgressSnapshot {
    let title: CatalogTitle
    let profileID: String
    let progress: PlaybackProgress
}

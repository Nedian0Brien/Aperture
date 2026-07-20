import AVFAudio
import Foundation
import Observation
import WebKit

@MainActor
@Observable
final class NetflixWebSession: NSObject {
    struct NavigationFailure: Equatable, Sendable {
        let title: String
        let message: String
        let canRetry: Bool
    }

    private enum DefaultsKey {
        static let lastURL = "netflix.lastSafeURL"
    }

    private static let externalURLSchemes: Set<String> = ["http", "https", "mailto", "itms-apps"]

    private let defaults: UserDefaults
    @ObservationIgnored private var webViewStorage: WKWebView?
    @ObservationIgnored private var webViewObservations: [NSKeyValueObservation] = []
    private var pendingURL: URL?
    private var didRequestStart = false
    private var didStart = false
    private var consecutiveProcessTerminations = 0

    private(set) var hasCommittedContent = false
    private(set) var navigationFailure: NavigationFailure?
    private(set) var isResettingSession = false
    private(set) var isLoading = false
    private(set) var estimatedProgress = 0.0
    private(set) var currentURL: URL?
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var externalURL: URL?
#if targetEnvironment(simulator)
    private(set) var isShowingSimulatorPlaybackNotice = false
#endif

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        super.init()

        configureAudioSession()
    }

    /// Creates the single long-lived web view at SwiftUI's UIKit creation
    /// boundary. Keeping construction here avoids creating UIKit gesture
    /// recognizers during the app value's own initialization.
    func obtainWebViewForRepresentable() -> WKWebView {
        if let webViewStorage {
            return webViewStorage
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.limitsNavigationsToAppBoundDomains = false

        let webView = WKWebView(frame: .zero, configuration: configuration)

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.underPageBackgroundColor = .black
        webView.scrollView.backgroundColor = .black
        // visionOS 26's delayed-touch recognizer can abort in UIKit before a
        // webpage receives an ordinary click. Let WebKit content receive the
        // touch immediately instead of routing it through that recognizer.
        webView.scrollView.delaysContentTouches = false
        webView.allowsBackForwardNavigationGestures = false

#if DEBUG
        webView.isInspectable = true
#endif

        webViewStorage = webView
        observeWebViewState(of: webView)
        startIfReady()
        return webView
    }

    /// Netflix is a single-page app: most route changes never touch
    /// `WKNavigationDelegate`. KVO on the web view itself is the only source
    /// of truth that also covers `history.pushState` routing.
    private func observeWebViewState(of webView: WKWebView) {
        let onChange: @Sendable (WKWebView, Any) -> Void = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.webViewStateChanged() }
        }
        webViewObservations = [
            webView.observe(\.url, changeHandler: onChange),
            webView.observe(\.canGoBack, changeHandler: onChange),
            webView.observe(\.canGoForward, changeHandler: onChange),
            webView.observe(\.estimatedProgress, changeHandler: onChange)
        ]
    }

    private func webViewStateChanged() {
        guard let webView = webViewStorage else { return }
        currentURL = webView.url
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        estimatedProgress = webView.estimatedProgress
        // Persist only settled pages: while loading, currentURL is a
        // provisional destination that may still fail and would otherwise
        // overwrite the last good restoration point.
        if isLoading == false {
            persistCurrentURLIfSafe()
        }
    }

    var isWatching: Bool {
        guard let currentURL else { return false }
        return NetflixURLPolicy.isWatchPlaybackURL(currentURL)
    }

    var isSignedOut: Bool {
        guard let currentURL else { return false }
        return NetflixURLPolicy.isSignedOutURL(currentURL)
    }

    /// The marketing root gets a native welcome surface; login and signup
    /// pages show Netflix's real form so Password AutoFill can offer saved
    /// netflix.com credentials.
    var isShowingWelcome: Bool {
        guard let currentURL else { return false }
        return NetflixURLPolicy.isMarketingURL(currentURL)
    }

    func signIn() {
        load(NetflixURLPolicy.loginURL)
    }

    var isShowingLaunchSurface: Bool {
        hasCommittedContent == false && navigationFailure == nil
    }

    func start() {
        didRequestStart = true
        startIfReady()
    }

    private func startIfReady() {
        guard didRequestStart, didStart == false, webViewStorage != nil else { return }

        let restoredURL = defaults.string(forKey: DefaultsKey.lastURL)
            .flatMap(URL.init(string:))
            .flatMap(NetflixURLPolicy.restorationURL)
        let target = pendingURL ?? restoredURL ?? NetflixURLPolicy.homeURL
        pendingURL = nil
        load(target)
    }

    func go(to destination: NetflixDestination) {
        load(destination.url)
    }

    func openSearch() {
        load(NetflixURLPolicy.searchLandingURL)
    }

    func openAccount() {
        load(NetflixURLPolicy.accountURL)
    }

    func manageProfiles() {
        load(NetflixURLPolicy.manageProfilesURL)
    }

    func signOut() async {
        if let webViewStorage {
            await webViewStorage.pauseAllMediaPlayback()
        }
        defaults.removeObject(forKey: DefaultsKey.lastURL)
        load(NetflixURLPolicy.signOutURL)
    }

    func resetNetflixSession() async {
        guard isResettingSession == false else { return }
        isResettingSession = true
        defer { isResettingSession = false }

        if let webViewStorage {
            await webViewStorage.pauseAllMediaPlayback()
            await webViewStorage.closeAllMediaPresentations()
        }

        let dataStore = WKWebsiteDataStore.default()
        let dataTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await dataStore.dataRecords(ofTypes: dataTypes)
        let netflixRecords = records.filter { record in
            let name = record.displayName.lowercased()
            return name.contains("netflix") || name.contains("nflx")
        }
        await dataStore.removeData(ofTypes: dataTypes, for: netflixRecords)

        defaults.removeObject(forKey: DefaultsKey.lastURL)
        hasCommittedContent = false
        navigationFailure = nil
        load(NetflixURLPolicy.homeURL)
    }

    func goBack() {
        guard let webView = webViewStorage, webView.canGoBack else { return }
        webView.goBack()
    }

    func goForward() {
        guard let webView = webViewStorage, webView.canGoForward else { return }
        webView.goForward()
    }

    func reload() {
        guard let webView = webViewStorage else { return }
        navigationFailure = nil
        if webView.url == nil {
            load(NetflixURLPolicy.homeURL)
        } else {
            webView.reload()
        }
    }

    func handleDeepLink(_ url: URL) {
        guard let netflixURL = NetflixURLPolicy.netflixURL(from: url) else { return }
        // On a cold launch the deep link can arrive before the web view
        // exists; buffer it so startIfReady honors it instead of the
        // restored page.
        if webViewStorage == nil {
            pendingURL = netflixURL
            didRequestStart = true
        } else {
            load(netflixURL)
        }
    }

    /// Pauses playback only when the app truly leaves the shared space. On
    /// visionOS a scene turns `.inactive` whenever the user focuses another
    /// app's window; pausing there would break side-by-side viewing.
    func pauseMediaForBackground() async {
        guard let webViewStorage else { return }
        await webViewStorage.pauseAllMediaPlayback()
    }

    func takeExternalURL() -> URL? {
        defer { externalURL = nil }
        return externalURL
    }

#if targetEnvironment(simulator)
    func dismissSimulatorPlaybackNotice() {
        isShowingSimulatorPlaybackNotice = false
    }
#endif

    private func load(_ url: URL) {
        guard let webView = webViewStorage else { return }
        // Any explicit load satisfies the start handshake, so a warm deep
        // link that lands before start() cannot be clobbered by it.
        didStart = true
#if targetEnvironment(simulator)
        isShowingSimulatorPlaybackNotice = false
#endif
        navigationFailure = nil
        let request = URLRequest(
            url: url,
            cachePolicy: .useProtocolCachePolicy,
            timeoutInterval: 60
        )
        webView.load(request)
    }

    private func navigationStarted() {
        isLoading = true
        navigationFailure = nil
        webViewStateChanged()
    }

    private func navigationCommitted() {
        hasCommittedContent = true
        webViewStateChanged()
    }

    private func navigationFinished() {
        hasCommittedContent = true
        isLoading = false
        estimatedProgress = 1
        navigationFailure = nil
        consecutiveProcessTerminations = 0
        webViewStateChanged()
    }

    private func navigationFailed(_ error: Error) {
        // Reset loading state even for suppressed errors — a cancelled
        // navigation still ended, and nothing else will clear the flag.
        isLoading = false
        webViewStateChanged()

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled {
            return
        }
        // WebKit reports "frame load interrupted" (102) when a navigation is
        // cancelled by policy — e.g. handing an external link to the system.
        // That is routine, not a failure worth a full-screen overlay.
        if nsError.domain == "WebKitErrorDomain", nsError.code == 102 {
            return
        }

        navigationFailure = NavigationFailure(
            title: String(localized: "Netflix couldn’t load"),
            message: error.localizedDescription,
            canRetry: true
        )
    }

    private func persistCurrentURLIfSafe() {
        guard let url = NetflixURLPolicy.restorationURL(from: currentURL) else { return }
        let value = url.absoluteString
        guard value != defaults.string(forKey: DefaultsKey.lastURL) else { return }
        defaults.set(value, forKey: DefaultsKey.lastURL)
    }

    private func configureAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        } catch {
            // WebKit still owns playback. Audio-session setup is a nonfatal enhancement.
        }
    }
}

extension NetflixWebSession: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        if navigationAction.targetFrame?.isMainFrame == false {
            let isSafeSubframeURL = url.scheme?.lowercased() == "https"
                || url.absoluteString == "about:blank"
            decisionHandler(isSafeSubframeURL ? .allow : .cancel)
            return
        }

#if targetEnvironment(simulator)
        if NetflixURLPolicy.isWatchPlaybackURL(url) {
            isShowingSimulatorPlaybackNotice = true
            decisionHandler(.cancel)
            return
        }
#endif

        if NetflixURLPolicy.allowsInApp(url), navigationAction.shouldPerformDownload == false {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
            return
        }

        if Self.externalURLSchemes.contains(url.scheme?.lowercased() ?? "") {
            externalURL = url
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
        navigationStarted()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation?) {
        navigationCommitted()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        navigationFinished()
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation?,
        withError error: Error
    ) {
        navigationFailed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        navigationFailed(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoading = false
        consecutiveProcessTerminations += 1

        if consecutiveProcessTerminations <= 2 {
            // A crash before the first commit leaves url nil, making
            // reload() a no-op that would strand the launch splash.
            if webView.url == nil {
                load(NetflixURLPolicy.homeURL)
            } else {
                webView.reload()
            }
        } else {
            navigationFailure = NavigationFailure(
                title: String(localized: "Netflix needs to reload"),
                message: String(localized: "The web content process stopped repeatedly. Reloading should restore your Netflix session."),
                canRetry: true
            )
        }
    }
}

extension NetflixWebSession: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil, let url = navigationAction.request.url else {
            return nil
        }

        // window.open("about:blank") would replace the live Netflix page with
        // an empty one; popups only follow into this web view for real pages.
        if url.absoluteString == "about:blank" {
            return nil
        }

        if NetflixURLPolicy.allowsInApp(url) {
            webView.load(navigationAction.request)
        } else if Self.externalURLSchemes.contains(url.scheme?.lowercased() ?? "") {
            externalURL = url
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        Task { await webView.pauseAllMediaPlayback() }
    }
}

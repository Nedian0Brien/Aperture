import Foundation

/// Drives YouTube's own player object, `#movie_player`.
///
/// **This is the documented IFrame Player API, reached in the page rather than
/// through an embed.** Measured on a watch page, every one of these is a
/// function on the element: `seekTo`, `playVideo`, `pauseVideo`,
/// `getCurrentTime`, `getDuration`, `getPlayerState`, `getVideoData`,
/// `getAvailableQualityLevels`, `setPlaybackQualityRange`, `getPlaybackRate`,
/// `setPlaybackRate`, `getVolume`, `setVolume`, `getAdState`, `isAtLiveHead`,
/// `getVideoLoadedFraction`, `getSphericalProperties`,
/// `setSphericalProperties`, `loadVideoById`.
///
/// That matters for the boundary. `NetflixPlayerAPI` is the app's one
/// documented private-API use, taken because Netflix's own player object was
/// the only way to seek past the buffer. Here the equivalent call is public and
/// documented, so the same capability costs nothing.
///
/// Everything runs in `WKContentWorld.page`. The methods are expandos YouTube's
/// own script hangs on the element, and an isolated world gets its own wrapper
/// for that element without them — the same reason `NetflixPlayerAPI` runs
/// there. Each source returns a boolean rather than throwing, so a build where
/// YouTube has moved the object falls through instead of breaking the app.
enum YouTubePlayerAPI {
    /// Wraps a body so it always answers, and always with the player in scope.
    ///
    /// A Shorts page carries **two** `.html5-video-player` elements — YouTube
    /// keeps the neighbouring reel warm — and only one `ytd-reel-video-renderer`,
    /// which carries `id="reel-video-renderer"` and **no `is-active`
    /// attribute**. An earlier version scoped through `[is-active]` and that
    /// selector never matched anything; it fell through to `#movie_player`
    /// every time and happened to be right for the wrong reason.
    ///
    /// So `#movie_player` is the answer rather than the fallback: it is the id
    /// YouTube puts on the player the viewer is looking at, on a watch page and
    /// on a Shorts page alike. The bare-class query stays underneath it for a
    /// page that has one and no id.
    nonisolated private static func playerBody(_ body: String) -> String {
        #"""
        return (function () {
            'use strict';
            try {
                var player = document.querySelector('#movie_player')
                    || document.querySelector('.html5-video-player');
                if (!player) { return false; }
        \#(body)
            } catch (e) {}
            return false;
        })();
        """#
    }

    /// Whether the player object answers at all. Reported once a viewing
    /// settles, so a build where YouTube has moved it says so in the log rather
    /// than quietly leaving every control dead.
    nonisolated static let probeSource = playerBody(#"""
                return typeof player.getCurrentTime === 'function'
                    && typeof player.seekTo === 'function';
    """#)

    nonisolated static func seekSource(to seconds: Double) -> String {
        playerBody(#"""
                if (typeof player.seekTo !== 'function') { return false; }
                player.seekTo(\#(seconds), true);
                return true;
        """#)
    }

    nonisolated static let playSource = playerBody(#"""
                if (typeof player.playVideo !== 'function') { return false; }
                player.playVideo();
                return true;
    """#)

    nonisolated static let pauseSource = playerBody(#"""
                if (typeof player.pauseVideo !== 'function') { return false; }
                player.pauseVideo();
                return true;
    """#)

    nonisolated static func setRateSource(_ rate: Double) -> String {
        playerBody(#"""
                if (typeof player.setPlaybackRate !== 'function') { return false; }
                player.setPlaybackRate(\#(rate));
                return true;
        """#)
    }

    /// YouTube exposes quality where Netflix does not. `setPlaybackQualityRange`
    /// is the one that sticks — measured on a 1080p upload: asking for `medium`
    /// took `getPlaybackQuality()` from `hd1080` to `medium` and the video
    /// element from 1920×1080 to 640×360.
    ///
    /// Going back to `auto` does **not** restore the old level immediately —
    /// measured still reporting `medium` a second later, because auto adapts
    /// rather than jumps. That is YouTube's behaviour and the menu shows what
    /// it reports rather than what was asked for.
    nonisolated static func setQualitySource(_ level: String) -> String {
        playerBody(#"""
                if (typeof player.setPlaybackQualityRange !== 'function') { return false; }
                player.setPlaybackQualityRange('\#(level)', '\#(level)');
                return true;
        """#)
    }

    /// Names what is playing to the system, for the Now Playing card and for
    /// whatever the Environment shows while the picture is docked.
    ///
    /// Runs in the isolated world rather than the page's: `navigator.mediaSession`
    /// is a real platform object shared across worlds, unlike the expandos
    /// YouTube hangs on its player element.
    nonisolated static func supplyMetadataSource(
        title: String,
        subtitle: String,
        artwork: String
    ) -> String {
        """
        (function () {
            try {
                if (!navigator.mediaSession || !window.MediaMetadata) { return; }
                var art = \(jsString(artwork));
                navigator.mediaSession.metadata = new window.MediaMetadata({
                    title: \(jsString(title)),
                    artist: \(jsString(subtitle)),
                    artwork: art ? [{ src: art }] : []
                });
            } catch (e) {}
        })();
        undefined;
        """
    }

    /// JSON is a safe JavaScript string literal, and a title is arbitrary text
    /// off a web page — quotes, backslashes, newlines and all.
    nonisolated private static func jsString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let literal = String(data: data, encoding: .utf8) else { return "\"\"" }
        return literal
    }

    /// Presses YouTube's own skip-ad control.
    ///
    /// **This is not skipping an ad; it is pressing the button YouTube already
    /// drew.** The ad ran its mandatory seconds, YouTube decided it was
    /// skippable and rendered the control, and the viewer asked for it. The
    /// same bargain as the like and subscribe buttons — the app relocates a
    /// press, it does not invent one.
    ///
    /// Two things it deliberately does not do: it never fires on its own, and
    /// it never runs when YouTube has not put a skip button in the page. An app
    /// that skipped ads for you would be a different kind of app.
    nonisolated static let skipAdSource: String = #"""
    return (function () {
        'use strict';
        try {
            var button = document.querySelector(
                '.ytp-skip-ad-button, .ytp-ad-skip-button-modern, button[class*="skip-ad"]'
            );
            if (!button) { return false; }
            button.click();
            return true;
        } catch (e) {}
        return false;
    })();
    """#

    // MARK: - Track menus

    /// Reads subtitles, audio tracks, quality levels and speeds in one pass.
    ///
    /// **The captions module is lazy and this is the load-bearing part.** On a
    /// fresh watch page `getOptions()` answered `['ad', 'remote']` and
    /// `getOption('captions', 'tracklist')` was `undefined` — the module is not
    /// there until something asks for it. `loadModule('captions')` is what
    /// brings it in; after that the same call returned the track list and
    /// `getOptions()` grew to include `captions`.
    ///
    /// The player's list and the page's are **not the same list**. Measured on
    /// one video: `ytInitialPlayerResponse` carried two tracks — 한국어 and
    /// 한국어 (자동 생성됨) — where the player's own tracklist carried one. The
    /// player's is what `setOption` takes, so the player's is what is read
    /// here; the JSON one would offer a track that cannot be selected.
    ///
    /// Quality comes from `getAvailableQualityData()` rather than
    /// `getAvailableQualityLevels()`. The former carries the label a viewer
    /// recognises and, more importantly, `isPlayable` — measured listing
    /// "1080p Premium" as unplayable beside a playable "1080p" on a
    /// non-Premium account.
    nonisolated static let trackMenuSource = playerBody(#"""
                try { if (typeof player.loadModule === 'function') { player.loadModule('captions'); } } catch (e) {}

                function opt(name) {
                    try { return player.getOption('captions', name); } catch (e) { return null; }
                }

                var list = opt('tracklist');
                if (!list || typeof list.length !== 'number') { list = []; }
                var current = opt('track');
                var currentCode = (current && current.languageCode) ? current.languageCode : '';
                /* YouTube reports "subtitles off" as an empty object rather than
                   as a missing key, so the emptiness is the answer. */
                var selectedCaption = null;
                var captions = [];
                for (var i = 0; i < list.length; i++) {
                    var track = list[i] || {};
                    var kind = track.kind || '';
                    captions.push({
                        index: i,
                        name: track.languageName || track.name || track.languageCode || '',
                        languageCode: track.languageCode || '',
                        isAutomatic: kind === 'asr'
                    });
                    if (currentCode && track.languageCode === currentCode && selectedCaption === null) {
                        selectedCaption = i;
                    }
                }

                var audio = [];
                var selectedAudio = null;
                try {
                    var tracks = player.getAvailableAudioTracks ? player.getAvailableAudioTracks() : [];
                    var currentAudio = player.getAudioTrack ? player.getAudioTrack() : null;
                    var currentID = currentAudio && currentAudio.id ? currentAudio.id : '';
                    for (var a = 0; a < tracks.length; a++) {
                        var t = tracks[a] || {};
                        var caption = (t.captionTrack && t.captionTrack.displayName)
                            || t.displayName || t.languageCode || '';
                        audio.push({
                            index: a,
                            name: caption,
                            languageCode: t.languageCode || '',
                            isAutomatic: false
                        });
                        if (currentID && t.id === currentID && selectedAudio === null) { selectedAudio = a; }
                    }
                } catch (e) {}

                var qualities = [];
                try {
                    var data = player.getAvailableQualityData ? player.getAvailableQualityData() : [];
                    var seen = {};
                    for (var q = 0; q < data.length; q++) {
                        var item = data[q] || {};
                        var level = item.quality || '';
                        if (!level || seen[level]) { continue; }
                        seen[level] = 1;
                        qualities.push({
                            level: level,
                            label: item.qualityLabel || level,
                            isPlayable: item.isPlayable !== false
                        });
                    }
                } catch (e) {}

                var rates = [];
                try {
                    rates = player.getAvailablePlaybackRates ? player.getAvailablePlaybackRates() : [];
                } catch (e) {}

                return JSON.stringify({
                    ok: true,
                    captions: captions,
                    audio: audio,
                    qualities: qualities,
                    rates: rates,
                    selectedCaption: selectedCaption,
                    selectedAudio: selectedAudio,
                    selectedQuality: (function () {
                        try { return player.getPlaybackQuality() || ''; } catch (e) { return ''; }
                    })(),
                    rate: (function () {
                        try { return player.getPlaybackRate() || 1; } catch (e) { return 1; }
                    })()
                });
    """#)

    /// Turns a subtitle track on by its position in the player's own tracklist.
    ///
    /// The index rather than a language code, because `setOption` takes one of
    /// the objects YouTube handed out — a synthesised `{languageCode: 'ko'}` is
    /// not the same object and there is no documented promise it would work.
    /// Reading the list again here rather than trusting the one Swift holds
    /// keeps the two in step if YouTube has rebuilt it since.
    nonisolated static func selectCaptionSource(index: Int) -> String {
        playerBody(#"""
                try { if (typeof player.loadModule === 'function') { player.loadModule('captions'); } } catch (e) {}
                var list = player.getOption('captions', 'tracklist');
                if (!list || \#(index) < 0 || \#(index) >= list.length) { return false; }
                player.setOption('captions', 'track', list[\#(index)]);
                return true;
        """#)
    }

    /// Off is an empty object, not a null and not a missing call. Measured: the
    /// caption segments leave the page and YouTube's own subtitles button drops
    /// to `aria-pressed="false"`.
    nonisolated static let disableCaptionsSource = playerBody(#"""
                player.setOption('captions', 'track', {});
                return true;
    """#)

    nonisolated static func selectAudioTrackSource(index: Int) -> String {
        playerBody(#"""
                if (typeof player.getAvailableAudioTracks !== 'function'
                    || typeof player.setAudioTrack !== 'function') { return false; }
                var tracks = player.getAvailableAudioTracks();
                if (!tracks || \#(index) < 0 || \#(index) >= tracks.length) { return false; }
                player.setAudioTrack(tracks[\#(index)]);
                return true;
        """#)
    }

    // MARK: - Ads

    /// What the app is allowed to believe about playback.
    ///
    /// **`getAdState()` is dead.** Measured −1 in every combination there is:
    /// signed in and signed out, Chrome and the in-app browser, pre-roll and
    /// mid-roll, during the break and after it. It is never anything else, so
    /// it is not read here at all.
    ///
    /// The signal is the `ad-showing` class on the player element, and it is
    /// not optional — the two ad kinds lie in different ways and one of them is
    /// indistinguishable from a stall without it:
    ///
    /// | | Pre-roll | Mid-roll |
    /// |---|---|---|
    /// | `ad-showing` | true | true |
    /// | `getAdState()` | −1 | −1 |
    /// | `getPlayerState()` | −1 unstarted | **1 playing** |
    /// | `getCurrentTime()` | 0 | **frozen at the break** |
    /// | `getDuration()` | the main video's | the main video's |
    ///
    /// A mid-roll therefore reports a playing video whose clock has stopped at
    /// a plausible position, with the main video's duration beside it. A
    /// transport reading state and time alone draws a perfectly normal scrubber
    /// that has silently stopped — and if the viewer drags it, the seek lands
    /// on the main video underneath the ad.
    ///
    /// So `isAd` gates the whole transport, and the clearing condition is both
    /// halves: measured, `ad-showing` drops one tick before `getPlayerState()`
    /// becomes 1, and that tick reads as "playing at 0:00" if it is trusted.
    nonisolated static let stateSource = playerBody(#"""
                var cls = String(player.className || '');
                var ad = cls.indexOf('ad-showing') >= 0 || cls.indexOf('ad-interrupting') >= 0;
                var video = player.querySelector('video');
                var state = -1;
                try { state = player.getPlayerState(); } catch (e) {}
                var data = {};
                try { data = player.getVideoData() || {}; } catch (e) {}
                return JSON.stringify({
                    ok: true,
                    isAd: ad,
                    /* Both halves. `ad-showing` clearing is not yet playback. */
                    isPlaying: !ad && state === 1,
                    isPaused: !ad && state === 2,
                    /* Nothing below is trustworthy while `isAd`, and the Swift
                       side is what refuses to use it — reported anyway so the
                       log can show what the page was claiming at the time. */
                    currentTime: (function () {
                        try { return player.getCurrentTime() || 0; } catch (e) { return 0; }
                    })(),
                    duration: (function () {
                        try { return player.getDuration() || 0; } catch (e) { return 0; }
                    })(),
                    loaded: (function () {
                        try { return player.getVideoLoadedFraction() || 0; } catch (e) { return 0; }
                    })(),
                    rate: (function () {
                        try { return player.getPlaybackRate() || 1; } catch (e) { return 1; }
                    })(),
                    videoID: data.video_id || '',
                    isLive: !!data.isLive,
                    /* YouTube's own skip control, so the transport can say the
                       ad is skippable without ever pressing it. */
                    canSkipAd: !!document.querySelector(
                        '.ytp-skip-ad-button, .ytp-ad-skip-button-modern, button[class*="skip-ad"]'
                    ),
                    width: video ? video.videoWidth : 0,
                    height: video ? video.videoHeight : 0
                });
    """#)

    struct State: Equatable, Sendable, Codable {
        var isAd = false
        var isPlaying = false
        var isPaused = false
        var currentTime = 0.0
        var duration = 0.0
        var loaded = 0.0
        var rate = 1.0
        var videoID = ""
        var isLive = false
        var canSkipAd = false
        var width = 0.0
        var height = 0.0

        /// Whether the transport may act at all. Everything the scrubber needs
        /// is a lie during an ad, so there is one place that says so.
        var isScrubbable: Bool { isAd == false && duration > 0 && isLive == false }

        var hasAspectRatio: Bool { width > 0 && height > 0 }
        var aspectRatio: Double { hasAspectRatio ? width / height : 16.0 / 9.0 }

        /// A Short is portrait. Measured 720×1280 on a Shorts player against
        /// 1280×720 and 2560×1440 on watch pages.
        var isPortrait: Bool { hasAspectRatio && height > width }
    }

    static func decodeState(json: String) -> State? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }

    // MARK: - 360

    /// Reads YouTube's spherical viewport, when there is one.
    ///
    /// Measured in Chrome against an equirectangular upload: `setSphericalProperties`
    /// round-trips exactly — `{yaw: 90, pitch: 20, roll: 0, fov: 100}` read
    /// back unchanged, then `{yaw: 270, pitch: -15, fov: 60}` likewise.
    ///
    /// **It is not guaranteed to engage.** The same video in a webview that did
    /// not satisfy YouTube's renderer fell back to a flat 640×360 `RECTANGULAR`
    /// stream, and `getSphericalProperties()` returned `{}` — an empty object
    /// rather than an error. So "this is a 360 video" and "spherical mode is
    /// on" are two different questions and both are asked: the first from the
    /// stream's `projectionType`, the second from the player.
    ///
    /// Whether visionOS's `WKWebView` engages it has **not** been measured; it
    /// needs the device. Until it has, the app treats a `{}` as "no 360 here"
    /// and draws nothing, which is what it should do anyway.
    nonisolated static let sphericalStateSource = playerBody(#"""
                var props = null;
                try { props = player.getSphericalProperties(); } catch (e) {}
                var engaged = !!(props && typeof props.yaw === 'number');
                /* The content's own answer, independent of whether the renderer
                   came up. `projectionType` is on the served formats. */
                var spherical = false;
                try {
                    var pr = window.ytInitialPlayerResponse || {};
                    var streams = (pr.streamingData && pr.streamingData.adaptiveFormats) || [];
                    for (var i = 0; i < streams.length; i++) {
                        var kind = streams[i].projectionType || '';
                        if (kind && kind !== 'RECTANGULAR') { spherical = true; break; }
                    }
                } catch (e) {}
                return JSON.stringify({
                    ok: true,
                    isSphericalContent: spherical,
                    isEngaged: engaged,
                    hasWebGLClass: String(player.className || '').indexOf('ytp-webgl-spherical') >= 0,
                    yaw: engaged ? props.yaw : 0,
                    pitch: engaged ? props.pitch : 0,
                    roll: engaged ? props.roll : 0,
                    fov: engaged ? props.fov : 0
                });
    """#)

    struct Spherical: Equatable, Sendable, Codable {
        var isSphericalContent = false
        var isEngaged = false
        var hasWebGLClass = false
        var yaw = 0.0
        var pitch = 0.0
        var roll = 0.0
        var fov = 0.0

        /// The app offers 360 controls only when the content is spherical *and*
        /// the renderer actually came up. Either alone is a control that would
        /// do nothing.
        var isUsable: Bool { isSphericalContent && isEngaged }
    }

    static func decodeSpherical(json: String) -> Spherical? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Spherical.self, from: data)
    }

    nonisolated static func setSphericalSource(yaw: Double, pitch: Double, fov: Double) -> String {
        playerBody(#"""
                if (typeof player.setSphericalProperties !== 'function') { return false; }
                player.setSphericalProperties({
                    yaw: \#(yaw), pitch: \#(pitch), roll: 0, fov: \#(fov)
                });
                return true;
        """#)
    }
}

import WebKit

/// Tells the system what is playing, and keeps subtitles alive across the trip
/// into an Environment.
///
/// Netflix says almost nothing about itself to the platform. Three things,
/// all of them re-expressions of what the page is already showing:
///
/// * **Metadata.** Netflix never sets `navigator.mediaSession.metadata`
///   (measured: null on a playing watch page), so Now Playing and Control
///   Center have nothing to display. The name comes from the app when it
///   started playback and knows the title already, and otherwise from
///   Netflix's own evidence overlay — which is only on screen for the first
///   few seconds, so it is captured early and kept.
/// * **Position.** Netflix does not report this either, so anything the
///   platform draws from a timeline had nothing to draw from. `setPositionState`
///   fills it in.
/// * **Subtitles.** Netflix renders them as HTML in `.player-timedtext`, not
///   as in-band tracks — a playing watch page reports `textTracks: 0`. A
///   `MutationObserver` mirrors that text into a real `TextTrack` on the
///   video, which is the form that survives being docked into an Environment.
///   The text is Netflix's own, already on screen; nothing is fetched and
///   nothing is decoded.
///
/// **What this does not buy.** The transport handlers and the position state
/// do not give the visionOS fullscreen player a working scrubber, and were
/// measured not to: the clock moved and the timeline stayed dead. That player
/// is LinearMediaKit, it reads the element through `PlaybackSessionModel`
/// rather than through Media Session, and WebKit zeroes what it is shown for
/// this domain on purpose. `NetflixFullscreen` carries the full chain. The
/// handlers stay because Now Playing and Control Center are a different
/// pipe and do honour them.
///
/// Deliberately **not** used: `netflix.appContext…videoPlayer`, which is
/// reachable and would hand over the title and position directly. It is a
/// private API, and this app does not use those.
enum NetflixPlayerMetadata {
    static let channel = "apPlayer"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    nonisolated static let disableSource =
        "window.__apPlayerInfo && window.__apPlayerInfo.disable(); undefined;"

#if DEBUG
    /// Asks the page whether the app can seek Netflix's video by writing
    /// `currentTime`, which is the whole question behind app-drawn transport
    /// controls.
    ///
    /// In a desktop browser this tore the video element down every time, three
    /// attempts out of three — but that browser had an automation channel
    /// attached, and Netflix reacts to tampering. The app's web view is a
    /// different proposition, so the answer has to come from the device
    /// rather than from there.
    nonisolated static let seekProbeSource: String = #"""
    return (async function () {
        'use strict';
        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
        function pick() {
            var best = null, area = -1;
            var all = document.getElementsByTagName('video');
            for (var i = 0; i < all.length; i++) {
                var a = (all[i].videoWidth || 0) * (all[i].videoHeight || 0);
                if (a > area) { best = all[i]; area = a; }
            }
            return best;
        }
        try {
            var v = pick();
            if (!v || !isFinite(v.duration)) { return 'seek probe: no playable video'; }
            var before = v.currentTime;
            var target = Math.min(v.duration - 30, before + 5);
            v.currentTime = target;
            await sleep(3000);
            var now = pick();
            return 'seek probe: from=' + Math.round(before) +
                ' target=' + Math.round(target) +
                ' landed=' + (now ? Math.round(now.currentTime) : 'gone') +
                ' sameElement=' + (now === v ? 1 : 0) +
                ' videos=' + document.getElementsByTagName('video').length;
        } catch (e) { return 'seek probe threw: ' + e; }
    })();
    """#
#endif

    /// Pushes what the app knows about the title it just started. Netflix's
    /// own overlay is a fallback for playback the app did not initiate —
    /// next-episode, or the billboard's play button.
    static func supplySource(title: String, subtitle: String, artwork: String) -> String {
        """
        window.__apPlayerInfo && window.__apPlayerInfo.supply(
            \(jsString(title)), \(jsString(subtitle)), \(jsString(artwork))
        ); undefined;
        """
    }

    /// JSON is a JS expression, so this is also the correct way to embed a
    /// string in one — quotes, backslashes and newlines all handled.
    private static func jsString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let literal = String(data: data, encoding: .utf8) else { return "\"\"" }
        return literal
    }

    nonisolated static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__apPlayerInfo) { window.__apPlayerInfo.enable(); return; }

            var SUBS = '.player-timedtext';

            var on = false;
            var timer = null;
            var video = null;
            var track = null;
            var activeCue = null;
            var observer = null;
            var lastText = '';
            var reported = 0;
            var supplied = null;   /* what the app told us */
            var captured = null;   /* what the page showed at the start */
            var lastPath = null;

            function isWatch() {
                var p = location.pathname;
                return p === '/watch' || p.indexOf('/watch/') === 0;
            }

            function pickVideo() {
                var best = null, bestArea = -1;
                var all = document.getElementsByTagName('video');
                for (var i = 0; i < all.length; i++) {
                    var area = (all[i].videoWidth || 0) * (all[i].videoHeight || 0);
                    if (area > bestArea) { best = all[i]; bestArea = area; }
                }
                return best;
            }

            /* Netflix shows the series name, season and episode over the
               first few seconds of playback and then takes them away, so
               this only ever succeeds early — whatever it finds is kept. */
            function readEvidence() {
                try {
                    var se = document.querySelector('[data-uia="evidence-overlay-season-title"]');
                    var ep = document.querySelector('[data-uia="evidence-overlay-episode-title"]');
                    if (!se && !ep) { return null; }
                    /* The name itself has only a hashed class, so it is found
                       by position: the heading alongside those two. */
                    var box = (ep || se).parentElement;
                    var heading = null;
                    for (var i = 0; i < 4 && box && !heading; i++) {
                        heading = box.querySelector('h1, h2');
                        box = box.parentElement;
                    }
                    var parts = [];
                    if (se && se.textContent.trim()) { parts.push(se.textContent.trim()); }
                    if (ep && ep.textContent.trim()) { parts.push(ep.textContent.trim()); }
                    return {
                        title: heading ? heading.textContent.trim() : '',
                        subtitle: parts.join(' · '),
                        artwork: ''
                    };
                } catch (e) { return null; }
            }

            /* Telling the system *what* is playing was only half of it. It
               was never told *where* playback had got to, so anything the
               platform draws from a timeline — the fullscreen scrubber, Now
               Playing, Control Center — had nothing to draw from. Netflix
               does not set this either.

               Reported every tick rather than once: position moves, and a
               stale one is worse than none. */
            function applyPosition() {
                try {
                    if (!video || !navigator.mediaSession) { return; }
                    navigator.mediaSession.playbackState = video.paused ? 'paused' : 'playing';
                    if (typeof navigator.mediaSession.setPositionState !== 'function') { return; }
                    if (!isFinite(video.duration) || video.duration <= 0) { return; }
                    navigator.mediaSession.setPositionState({
                        duration: video.duration,
                        playbackRate: video.playbackRate || 1,
                        /* Clamped: a position past duration throws. */
                        position: Math.max(0, Math.min(video.duration, video.currentTime || 0))
                    });
                } catch (e) { /* fail open — the player is just unlabelled */ }
            }

            function applyMetadata() {
                try {
                    if (!navigator.mediaSession || !window.MediaMetadata) { return; }
                    var info = supplied || captured;
                    if (!info || !info.title) { return; }
                    navigator.mediaSession.metadata = new window.MediaMetadata({
                        title: info.title,
                        artist: info.subtitle || '',
                        artwork: info.artwork ? [{ src: info.artwork }] : []
                    });
                } catch (e) { /* fail open — the player is just unlabelled */ }
            }

            /* The element is seekable across its whole duration; these are
               what let the system's own scrubber and skip buttons reach it. */
            function wireTransport(v) {
                try {
                    var ms = navigator.mediaSession;
                    if (!ms || !ms.setActionHandler) { return; }
                    ms.setActionHandler('play', function () { try { v.play(); } catch (e) {} });
                    ms.setActionHandler('pause', function () { try { v.pause(); } catch (e) {} });
                    ms.setActionHandler('seekto', function (d) {
                        try { if (d && typeof d.seekTime === 'number') { v.currentTime = d.seekTime; } }
                        catch (e) {}
                    });
                    ms.setActionHandler('seekbackward', function (d) {
                        try { v.currentTime = Math.max(0, v.currentTime - ((d && d.seekOffset) || 10)); }
                        catch (e) {}
                    });
                    ms.setActionHandler('seekforward', function (d) {
                        try {
                            var end = isFinite(v.duration) ? v.duration : v.currentTime + 10;
                            v.currentTime = Math.min(end, v.currentTime + ((d && d.seekOffset) || 10));
                        } catch (e) {}
                    });
                } catch (e) { /* fail open */ }
            }

            /* `textContent` runs the lines together — the markup is nested
               spans with a <br> between them — so the leaves are collected
               individually and rejoined with real line breaks. */
            function subtitleText() {
                try {
                    var box = document.querySelector(SUBS);
                    if (!box) { return ''; }
                    var lines = [];
                    var spans = box.querySelectorAll('span');
                    for (var i = 0; i < spans.length; i++) {
                        if (spans[i].children.length) { continue; }
                        var t = (spans[i].textContent || '').replace(/\s+/g, ' ').trim();
                        /* Netflix repeats a line across nested spans on some
                           renders; the same text twice in a row reads as a
                           doubled, squashed caption. */
                        if (t && lines[lines.length - 1] !== t) { lines.push(t); }
                    }
                    return lines.join('\n');
                } catch (e) { return ''; }
            }

            /* Exactly one set of subtitles has to be on screen. The mirrored
               track is the one that survives docking into an Environment —
               the system lifts the <video> and leaves the page behind — so
               Netflix's own overlay is hidden and the track does the work in
               both states. Removing the style restores it. */
            function hideNetflixSubtitles() {
                try {
                    if (document.getElementById('ap-subs-style')) { return; }
                    var style = document.createElement('style');
                    style.id = 'ap-subs-style';
                    style.textContent = SUBS + ' { visibility: hidden !important; }';
                    (document.head || document.documentElement).appendChild(style);
                } catch (e) { /* fail open — two sets is better than none */ }
            }

            function showNetflixSubtitles() {
                try {
                    var style = document.getElementById('ap-subs-style');
                    if (style && style.parentNode) { style.parentNode.removeChild(style); }
                } catch (e) { /* fail open */ }
            }

            function ensureTrack(v) {
                try {
                    if (track && track.__apVideo === v) { return track; }
                    track = v.addTextTrack('captions', 'Netflix');
                    track.mode = 'showing';
                    track.__apVideo = v;
                    hideNetflixSubtitles();
                    return track;
                } catch (e) { return null; }
            }

            function clearCues() {
                try {
                    if (!track || !track.cues) { return; }
                    for (var i = track.cues.length - 1; i >= 0; i--) {
                        track.removeCue(track.cues[i]);
                    }
                } catch (e) { /* fail open */ }
                activeCue = null;
                lastText = '';
            }

            /* Cues are written at the position they appeared, because Netflix
               never says how long a line stays up. The open cue is closed the
               moment the next one arrives, and anything well behind the
               playhead is dropped so the track cannot grow without end. */
            function pushSubtitle() {
                try {
                    if (!video) { return; }
                    var text = subtitleText();
                    if (text === lastText) { return; }
                    lastText = text;

                    var t = ensureTrack(video);
                    if (!t) { return; }
                    var now = video.currentTime;

                    if (activeCue) {
                        try { if (activeCue.endTime > now) { activeCue.endTime = now; } } catch (e) {}
                        activeCue = null;
                    }
                    if (!text) { return; }

                    var Cue = window.VTTCue || window.TextTrackCue;
                    if (!Cue) { return; }
                    var cue = new Cue(now, now + 30, text);
                    /* Left to its defaults the cue is laid out against the
                       whole frame and comes out cramped and stretched. These
                       are WebVTT's own defaults for a subtitle: centred, near
                       the bottom, and not spanning the full width. */
                    try {
                        cue.snapToLines = false;
                        cue.line = 90;
                        cue.align = 'center';
                        cue.position = 50;
                        cue.size = 80;
                    } catch (e) { /* older cue implementations ignore these */ }
                    t.addCue(cue);
                    activeCue = cue;
                    /* Two attempts at the squashed captions have missed, so
                       report what a cue actually carries rather than reason
                       about it a third time. Only the first few, or this
                       would be a line per subtitle for the whole film. */
                    if (reported < 3) {
                        reported++;
                        try {
                            var h = window.webkit && window.webkit.messageHandlers
                                && window.webkit.messageHandlers.apPlayer;
                            if (h) {
                                h.postMessage({ phase: 'report', detail:
                                    'cue lines=' + text.split('\n').length +
                                    ' chars=' + text.length +
                                    ' mode=' + t.mode +
                                    ' kind=' + t.kind +
                                    ' cues=' + (t.cues ? t.cues.length : -1) +
                                    ' snap=' + cue.snapToLines +
                                    ' line=' + cue.line + ' size=' + cue.size +
                                    ' text=' + JSON.stringify(text.slice(0, 60)) });
                            }
                        } catch (e) {}
                    }

                    for (var i = t.cues.length - 1; i >= 0; i--) {
                        if (t.cues[i].endTime < now - 15) { t.removeCue(t.cues[i]); }
                    }
                } catch (e) { /* fail open — no captions, same as before */ }
            }

            function observeSubtitles() {
                try {
                    var box = document.querySelector(SUBS);
                    if (!box || !window.MutationObserver) { return; }
                    if (observer && observer.__apBox === box) { return; }
                    if (observer) { observer.disconnect(); }
                    observer = new MutationObserver(pushSubtitle);
                    observer.observe(box, { childList: true, subtree: true, characterData: true });
                    observer.__apBox = box;
                } catch (e) { /* fail open */ }
            }

            /* A seek invalidates every cue written against the old position. */
            function onSeeking() { clearCues(); }

            function untrack() {
                try {
                    if (observer) { observer.disconnect(); observer = null; }
                    if (video) { video.removeEventListener('seeking', onSeeking); }
                } catch (e) {}
                video = null;
                track = null;
                activeCue = null;
                lastText = '';
            }

            function poll() {
                try {
                    if (!on) { return; }

                    var path = location.pathname;
                    if (path !== lastPath) {
                        lastPath = path;
                        /* A different title is a different set of everything. */
                        untrack();
                        captured = null;
                        supplied = null;
                    }
                    if (!isWatch()) { untrack(); showNetflixSubtitles(); return; }

                    if (!captured) {
                        captured = readEvidence();
                        if (captured) { applyMetadata(); }
                    }

                    var next = pickVideo();
                    if (next && next !== video) {
                        untrack();
                        video = next;
                        try { video.addEventListener('seeking', onSeeking); } catch (e) {}
                        wireTransport(video);
                        applyMetadata();
                        /* The track has to exist before AVKit takes the video
                           over. Creating it lazily, on the first subtitle,
                           meant the handover happened with `tracks=0` — the
                           element gained a caption track only after the
                           system player had already been built around it, and
                           the captions came out mangled. Measured at handover
                           on device; this is what that reading was for. */
                        ensureTrack(video);
                    }

                    applyPosition();
                    observeSubtitles();
                    pushSubtitle();
                } catch (e) { /* fail open */ }
            }

            window.__apPlayerInfo = {
                enable: function () {
                    try {
                        if (on) { return; }
                        on = true;
                        lastPath = null;
                        if (timer === null) { timer = setInterval(poll, 400); }
                        poll();
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        on = false;
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        clearCues();
                        untrack();
                        showNetflixSubtitles();
                    } catch (e) { /* fail open */ }
                },
                /* Called from the app when it started playback and already
                   knows what the title is. */
                supply: function (title, subtitle, artwork) {
                    try {
                        supplied = { title: title, subtitle: subtitle, artwork: artwork };
                        applyMetadata();
                    } catch (e) { /* fail open */ }
                }
            };

            window.__apPlayerInfo.enable();
        } catch (e) { /* fail open: the system player is simply unlabelled */ }
    })();
    """#
}

/// Receives the handoff's progress so the app can hold a cover over the web
/// view until the system player is actually up.
///
/// The page has its own cover, but it can only go on once the injected script
/// notices the route, and the web view is on screen before that. A native
/// cover has no such gap — it goes up the moment the app knows playback
/// started.
@MainActor
final class NetflixPlayerBridge: NSObject, WKScriptMessageHandler {
    enum Phase: Sendable {
        /// The system player took over; the cover can come down.
        case fullscreen
        /// The viewer left it. The page is what they are looking at again.
        case left
        /// A line of DEBUG instrumentation about what AVKit was handed.
        case report(String)

        init?(raw: String, detail: String?) {
            switch raw {
            case "fullscreen": self = .fullscreen
            case "left": self = .left
            case "report": self = .report(detail ?? "")
            default: return nil
            }
        }
    }

    private let onPhase: (Phase) -> Void

    init(onPhase: @escaping (Phase) -> Void) {
        self.onPhase = onPhase
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let payload = message.body as? [String: Any],
              let raw = payload["phase"] as? String,
              let phase = Phase(raw: raw, detail: payload["detail"] as? String) else { return }
        onPhase(phase)
    }
}

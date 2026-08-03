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
/// **How a mirrored cue knows when to end.** It cannot, exactly. Netflix says
/// only what is on screen now, never for how long, so the end of a cue is
/// whatever the next observation says — and observations are sampled. A
/// `MutationObserver` delivers one batched callback per microtask, so a DOM
/// change of `A → "" → A` arrives as `A → A` with the empty stretch invisible.
/// The end is therefore inferred, and the design goal is a *bounded* error
/// rather than an accurate one:
///
/// * the open cue is closed the moment an observation shows different text or
///   no text — the accurate case, and the common one;
/// * its end time is only ever `GRACE` ahead of the last observation that
///   still showed it, pushed out in chunks while it stays on screen. Miss a
///   closing edge entirely and the caption outlives the picture by `GRACE`,
///   not by however long the next line takes to arrive.
///
/// An earlier version compared against the last text seen *before* deciding
/// whether to close anything, so an identical line arriving twice — which
/// happens on any re-render, not just on a repeated line — returned early and
/// left the open cue at its full fallback end. That fallback was thirty
/// seconds. It is what "the subtitles do not go away" was, and the same guard
/// dropped a line that genuinely repeated after a gap.
///
/// **What this does not buy.** The transport handlers and the position state
/// do not give the visionOS fullscreen player a working scrubber, and were
/// measured not to: the clock moved and the timeline stayed dead. That player
/// is LinearMediaKit, it reads the element through `PlaybackSessionModel`
/// rather than through Media Session, and WebKit zeroes what it is shown for
/// this domain on purpose. `NativeVideoHandoff` carries the full chain, and it
/// is why docking costs the transport rather than merely relocating it. The
/// handlers stay because Now Playing and Control Center are a different pipe
/// and do honour them.
///
/// **This used to say `netflix.appContext…videoPlayer` was deliberately not
/// used, because it is a private API and this app did not use those.** That is
/// no longer true, and the reversal was measured rather than casual: writing
/// `currentTime` is the only public route to a seek, Netflix treats it as a
/// fault, and it leaves a scrubber that can cross about twenty seconds.
/// `NetflixPlayerAPI` carries the whole argument.
///
/// It is still not used *here*. The title and position are re-expressions of
/// what the page is already showing, this reads them off the page, and there
/// is no reason to reach for an undocumented object for something a public one
/// answers.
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

    /// Arms or disarms the mirrored caption track.
    ///
    /// Off while the picture is in the window, because Netflix's own captions
    /// are on screen there and two sets is worse than either. On once the
    /// system player has the video, which is the only state where Netflix's
    /// are gone — it lifts the `<video>` and leaves the page behind.
    ///
    /// The track itself exists either way. Creating it lazily meant the
    /// handover happened with `tracks=0`, the element gained a caption track
    /// only after the system player had been built around it, and the captions
    /// came out mangled. Measured at handover on device.
    static func setCaptionsSource(mirrored: Bool) -> String {
        "window.__apPlayerInfo && window.__apPlayerInfo.setCaptions(\(mirrored)); undefined;"
    }

    /// Netflix's own episode line, read off the overlay it puts up at the
    /// start of a viewing — "1화", "시즌 1: 3화".
    ///
    /// The player object's `getUILabelForSessionId` was tried first and
    /// returns `"standard"`, which is a description of the label's *kind*
    /// rather than the episode. This reads the thing Netflix actually shows.
    ///
    /// The overlay is hidden by `NetflixInlinePlayer` — with `opacity`, which
    /// is why its text is still here to read.
    nonisolated static let episodeLabelSource: String = #"""
    return (function () {
        'use strict';
        try {
            var parts = [];
            var season = document.querySelector('[data-uia="evidence-overlay-season-title"]');
            var episode = document.querySelector('[data-uia="evidence-overlay-episode-title"]');
            if (season && season.textContent.trim()) { parts.push(season.textContent.trim()); }
            if (episode && episode.textContent.trim()) { parts.push(episode.textContent.trim()); }
            return parts.join(' · ');
        } catch (e) { return ''; }
    })();
    """#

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
            /* Netflix's own name for one laid-out block of caption. Used to
               tell a repeated line apart from a repeated block — see
               `subtitleText`. Absent markup falls back to the whole box. */
            var SUB_BLOCK = '.player-timedtext-text-container';
            /* The track is found again by this rather than kept in a variable,
               because a video element can never give a text track back. */
            var TRACK_LABEL = 'Netflix';

            /* How far ahead of the last sighting a cue is allowed to end, and
               how little may be left before that is pushed out again. GRACE is
               the worst case for a missed closing edge; REFRESH keeps the
               rewrites down to roughly one a second rather than one a tick. */
            var GRACE = 1.5;
            var REFRESH = 0.75;
            /* Captions need the edges; metadata and position do not. */
            var CAPTION_MS = 150;
            var META_MS = 400;

            var on = false;
            /* Whether the mirrored track is the one drawing captions. Off in
               the window, where Netflix's own are on screen; on once the
               system player has taken the video and left them behind. */
            var mirroring = false;
            var timer = null;
            var captionTimer = null;
            var video = null;
            var track = null;
            var activeCue = null;
            var observer = null;
            var reported = 0;
            var dumped = false;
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
            function blockText(root) {
                var lines = [];
                var spans = root.querySelectorAll('span');
                for (var i = 0; i < spans.length; i++) {
                    /* Leaves only: an ancestor span carries its children's
                       text as well, and would repeat every line it wraps. */
                    if (spans[i].children.length) { continue; }
                    var t = (spans[i].textContent || '').replace(/\s+/g, ' ').trim();
                    if (t) { lines.push(t); }
                }
                return lines.join('\n');
            }

            /* Duplicates are dropped per *block*, not per line. The rule
               before this dropped any line identical to the one above it,
               which does remove the doubled, squashed caption it was written
               for — and also removes the second half of "- 네 / - 네", where
               both speakers genuinely say the same thing. Netflix lays each
               caption out in its own container, so a repeated container is
               the shape the real problem has and a repeated line inside one
               is not. Markup without those containers falls back to reading
               the whole box, which is what always happened before. */
            function subtitleText() {
                try {
                    var box = document.querySelector(SUBS);
                    if (!box) { return ''; }
                    var blocks = box.querySelectorAll(SUB_BLOCK);
                    if (!blocks.length) { return blockText(box); }
                    var kept = [];
                    for (var i = 0; i < blocks.length; i++) {
                        var t = blockText(blocks[i]);
                        if (t && kept.indexOf(t) === -1) { kept.push(t); }
                    }
                    return kept.join('\n');
                } catch (e) { return ''; }
            }

            /* Two attempts at the squashed caption have now been made from
               reasoning about markup nobody has looked at. This posts it once
               per viewing so the third does not have to be a guess.

               Waits for the box to have something in it. The first version
               fired on the first sighting of the container, which on device
               was empty, and reported exactly that:

                   timedtext markup blocks=0 html=""

               An empty dump is worse than none — it looks like an answer. */
            function dumpMarkup(box) {
                try {
                    if (dumped || !box) { return; }
                    if (!(box.innerHTML || '').trim()) { return; }
                    dumped = true;
                    var h = window.webkit && window.webkit.messageHandlers
                        && window.webkit.messageHandlers.apPlayer;
                    if (!h) { return; }
                    h.postMessage({ phase: 'report', detail: 'timedtext markup blocks='
                        + box.querySelectorAll(SUB_BLOCK).length
                        + ' html=' + JSON.stringify((box.innerHTML || '').slice(0, 600)) });
                } catch (e) { /* fail open */ }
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

            /* There is no `removeTextTrack`: whatever is added to an element
               stays on it for the element's life. So a second arming of the
               same video must find the first track rather than add another —
               two showing tracks draw every caption twice. `untrack` hands it
               back disabled, and this is what picks it up again. */
            /* `hidden` rather than `showing` while disarmed: the track still
               exists on the element — which is what the handover needs — and
               draws nothing, so Netflix's own captions are the only ones on
               screen in the window. */
            function wantedMode() { return mirroring ? 'showing' : 'hidden'; }

            function ensureTrack(v) {
                try {
                    if (track && track.__apVideo === v) {
                        if (track.mode !== wantedMode()) { track.mode = wantedMode(); }
                        return track;
                    }
                    var found = null;
                    var all = v.textTracks;
                    for (var i = 0; all && i < all.length; i++) {
                        if (all[i].label === TRACK_LABEL) { found = all[i]; break; }
                    }
                    track = found || v.addTextTrack('captions', TRACK_LABEL);
                    track.mode = wantedMode();
                    track.__apVideo = v;
                    if (mirroring) { hideNetflixSubtitles(); }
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
            }

            /* Anything well behind the playhead is dropped so the track cannot
               grow without end. Fifteen seconds is enough to survive a small
               scrub backwards, which is the only thing that would want them. */
            function prune(t, now) {
                try {
                    for (var i = t.cues.length - 1; i >= 0; i--) {
                        if (t.cues[i].endTime < now - 15) { t.removeCue(t.cues[i]); }
                    }
                } catch (e) { /* fail open */ }
            }

            /* Clamped rather than removed, so a cue keeps its place in the
               track and a small scrub backwards still finds it. One opened and
               closed inside the same observation ends up zero length, which
               never displays — the same outcome as removing it. */
            function closeCue(now) {
                try {
                    if (activeCue && activeCue.endTime > now) { activeCue.endTime = now; }
                } catch (e) { /* fail open */ }
                activeCue = null;
            }

            function openCue(t, now, text) {
                try {
                    var Cue = window.VTTCue || window.TextTrackCue;
                    if (!Cue) { return; }
                    var cue = new Cue(now, now + GRACE, text);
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
                } catch (e) { /* fail open */ }
            }

            /* Cues are written at the position they appeared, because Netflix
               never says how long a line stays up.

               Three cases, and **none of them returns before the open cue has
               been dealt with.** That is the whole of the fix: the version
               before this compared the text against the last text seen and
               returned early when they matched, which left the open cue at its
               fallback end — thirty seconds — every time an identical line
               arrived twice. The header says what that looked like. */
            function pushSubtitle() {
                try {
                    if (!video || !mirroring) { return; }
                    var t = ensureTrack(video);
                    if (!t) { return; }
                    var now = video.currentTime;
                    var text = subtitleText();

                    if (!text) {
                        /* Nothing on screen: whatever is open ended here. */
                        closeCue(now);
                    } else if (activeCue && activeCue.text === text) {
                        /* Still the same line, so hold it open — in chunks,
                           because the end is a safety net rather than a
                           measurement and rewriting it every tick would
                           relayout the cue several times a second for nothing. */
                        if (activeCue.endTime - now < REFRESH) {
                            try { activeCue.endTime = now + GRACE; } catch (e) {}
                        }
                    } else {
                        /* A different line, or the same one returning after a
                           gap. Both are a new cue, and the second is what the
                           old guard silently dropped. */
                        closeCue(now);
                        openCue(t, now, text);
                    }

                    prune(t, now);
                } catch (e) { /* fail open — no captions, same as before */ }
            }

            /* The observer is the accurate signal — it fires on the DOM change
               itself rather than on the next sample. It is also the fragile
               one: Netflix can replace the whole box, which leaves this
               attached to a node nothing writes to any more. Re-checking the
               identity on every caption tick is what notices that, and is why
               the tick has to be quicker than the metadata one. */
            function observeSubtitles() {
                try {
                    var box = document.querySelector(SUBS);
                    if (!box || !window.MutationObserver) { return; }
                    dumpMarkup(box);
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
                    /* The element keeps the track for good — there is no
                       `removeTextTrack` — so it is handed back disabled rather
                       than abandoned. `ensureTrack` finds it again by label. */
                    if (track) { track.mode = 'disabled'; }
                } catch (e) {}
                video = null;
                track = null;
                activeCue = null;
            }

            /* Captions only. The metadata tick does the rest, and does not
               need to run at this rate. */
            function captionTick() {
                try {
                    if (!on || !video || !isWatch()) { return; }
                    observeSubtitles();
                    pushSubtitle();
                } catch (e) { /* fail open */ }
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
                        dumped = false;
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
                        if (timer === null) { timer = setInterval(poll, META_MS); }
                        if (captionTimer === null) {
                            captionTimer = setInterval(captionTick, CAPTION_MS);
                        }
                        poll();
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        on = false;
                        mirroring = false;
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        if (captionTimer !== null) {
                            clearInterval(captionTimer); captionTimer = null;
                        }
                        clearCues();
                        untrack();
                        showNetflixSubtitles();
                    } catch (e) { /* fail open */ }
                },
                /* Called from the app when the picture changes hands. The
                   track is left in place either way — only what draws from it
                   changes. */
                setCaptions: function (wanted) {
                    try {
                        if (!!wanted === mirroring) { return; }
                        mirroring = !!wanted;
                        if (mirroring) {
                            if (video) { ensureTrack(video); }
                            hideNetflixSubtitles();
                            pushSubtitle();
                        } else {
                            clearCues();
                            if (track) { track.mode = 'hidden'; }
                            showNetflixSubtitles();
                        }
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
        /// The system player took the video over. An Environment is reachable
        /// from here, and the app's transport is not.
        case docked
        /// The viewer came back. The window is what they are looking at again.
        case undocked
        /// A line of DEBUG instrumentation about what the page is showing or
        /// what the system player was handed.
        case report(String)

        init?(raw: String, detail: String?) {
            switch raw {
            case "docked": self = .docked
            case "undocked": self = .undocked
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

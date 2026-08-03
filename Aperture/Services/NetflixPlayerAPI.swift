import WebKit

/// Netflix's own player object, called directly.
///
/// **This is a private API, and using it is a deliberate reversal.** The app
/// said in two places that it did not do this. Both were true when written and
/// both are now wrong, and they have been corrected rather than left standing —
/// `ROADMAP.md` carries why the line moved. The short version is that the
/// alternative does not work:
///
/// Writing `video.currentTime` goes *around* Netflix's player, so Netflix never
/// learns a seek happened and never fetches what the playhead has moved to. The
/// element strands on a Media Source stream nobody is going to feed. Measured on
/// device, every seek past the buffer was refused:
///
/// ```
/// seek direct no-timeline from=698 target=1745 buffered=686-729 allowed=0
/// ```
///
/// A buffered window is about forty-five seconds wide, so that is a scrubber
/// that can cross twenty seconds. It is not a scrubber.
///
/// This is not a private route the app discovered. It is the standard one —
/// every Netflix extension uses it, and the reason they give is the one we
/// measured independently: it "avoids the issue with Netflix crashing when
/// trying to change the video element's `currentTime` property".
///
/// What it is *not*: no credential handling, no DRM material, no request
/// forgery, no scraping. It is an object Netflix's own page puts on `window`,
/// called in a session the viewer signed into themselves. What it *is*:
/// undocumented and unstable. Everything here fails open — a miss returns
/// `false` and the caller falls back to what the app did before.
///
/// **Content world matters, and is easy to get wrong.** `window.netflix` is a
/// page-world global. Every user script this app injects runs in
/// `.defaultClient`, which shares the DOM but **not** JavaScript globals — so
/// from there `netflix` is simply `undefined`. Everything in this type must be
/// evaluated in `WKContentWorld.page`, which is why these are sources the app
/// runs rather than an injected script like every other service here.
enum NetflixPlayerAPI {
    /// Finds the player. Shared by every source below, which is why it is a
    /// string rather than a function — these are evaluated, not linked.
    ///
    /// `netflix.cadmium.*` was the old path and Netflix removed it; this is the
    /// current one. Written defensively at every hop, because the whole point
    /// of an undocumented API is that any hop can disappear.
    private static let accessor = """
        var api = window.netflix
            && window.netflix.appContext
            && window.netflix.appContext.state
            && window.netflix.appContext.state.playerApp
            && typeof window.netflix.appContext.state.playerApp.getAPI === 'function'
            && window.netflix.appContext.state.playerApp.getAPI();
        var vp = api && api.videoPlayer;
        var ids = (vp && typeof vp.getAllPlayerSessionIds === 'function')
            ? vp.getAllPlayerSessionIds() : [];
        var player = (ids && ids.length && typeof vp.getVideoPlayerBySessionId === 'function')
            ? vp.getVideoPlayerBySessionId(ids[ids.length - 1]) : null;
        """

    /// Seeks through Netflix's own pipeline, so Netflix knows it happened and
    /// fetches what it now needs. Takes seconds; Netflix takes milliseconds.
    ///
    /// Returns `false` if the API is not reachable, so the caller can fall
    /// back. A `callAsyncJavaScript` body, because `evaluateJavaScript` does
    /// not reliably hand back a completion value.
    static func seekSource(to seconds: Double) -> String {
        """
        \(accessor)
        if (!player || typeof player.seek !== 'function') { return false; }
        try { player.seek(Math.max(0, Math.round(\(seconds) * 1000))); return true; }
        catch (e) { return false; }
        """
    }

    static let playSource = """
        \(accessor)
        if (!player || typeof player.play !== 'function') { return false; }
        try { player.play(); return true; } catch (e) { return false; }
        """

    static let pauseSource = """
        \(accessor)
        if (!player || typeof player.pause !== 'function') { return false; }
        try { player.pause(); return true; } catch (e) { return false; }
        """

    /// Reads both track lists and which one of each is playing.
    ///
    /// Returns JSON, because a list of records does not survive the bridge as
    /// anything better. `displayName` is what Netflix's own menu shows;
    /// `surroundFormatLabel` and `channels` are its note about the audio, which
    /// is the sort of thing a menu should carry — "5.1", "Dolby Atmos".
    ///
    /// A subtitle track with `isNoneTrack` is Netflix's "off", and it is left
    /// in the list rather than filtered out: turning subtitles off is a choice
    /// a menu has to offer.
    static let trackListSource = """
        \(accessor)
        var empty = JSON.stringify({ audio: [], subtitles: [] });
        if (!player) { return empty; }

        function note(t) {
            var bits = [];
            if (t.surroundFormatLabel) { bits.push(String(t.surroundFormatLabel)); }
            else if (t.channels) { bits.push(String(t.channels)); }
            if (t.isForcedNarrative) { bits.push('forced'); }
            return bits.length ? bits.join(' · ') : null;
        }

        function read(list, current) {
            var out = [];
            try {
                var selectedId = current && current.trackId;
                for (var i = 0; i < list.length; i++) {
                    var t = list[i];
                    if (!t || !t.trackId) { continue; }
                    out.push({
                        id: String(t.trackId),
                        label: String(t.displayName || t.bcp47 || t.trackId),
                        detail: note(t),
                        isSelected: t.trackId === selectedId
                    });
                }
            } catch (e) { /* fail open — an empty menu is not offered */ }
            return out;
        }

        try {
            var subs = (typeof player.getTimedTextTrackList === 'function')
                ? player.getTimedTextTrackList() : [];
            var subNow = (typeof player.getTimedTextTrack === 'function')
                ? player.getTimedTextTrack() : null;
            var auds = (typeof player.getAudioTrackList === 'function')
                ? player.getAudioTrackList() : [];
            var audNow = (typeof player.getAudioTrack === 'function')
                ? player.getAudioTrack() : null;
            return JSON.stringify({
                audio: read(auds || [], audNow),
                subtitles: read(subs || [], subNow)
            });
        } catch (e) { return empty; }
        """

    /// Applies a choice by handing Netflix back its own track object, found by
    /// the id it supplied. Nothing is pressed and no menu is opened.
    static func selectTrackSource(kind: NetflixTrackMenu.Kind, id: String) -> String {
        let getter = kind == .audio ? "getAudioTrackList" : "getTimedTextTrackList"
        let setter = kind == .audio ? "setAudioTrack" : "setTimedTextTrack"
        return """
            \(accessor)
            if (!player || typeof player.\(setter) !== 'function') { return false; }
            try {
                var list = player.\(getter)() || [];
                for (var i = 0; i < list.length; i++) {
                    if (String(list[i].trackId) === \(jsString(id))) {
                        player.\(setter)(list[i]);
                        return true;
                    }
                }
                return false;
            } catch (e) { return false; }
            """
    }

    /// A scrub preview frame, as a `data:` URL ready for `AsyncImage`.
    ///
    /// Measured shape:
    ///
    /// ```
    /// getTrickPlayFrame(600396) → { image: <bytes>, time: 600000,
    ///                               width: 320, height: 180 }
    /// ```
    ///
    /// One frame per ten seconds, whole rather than a slice of a sprite sheet,
    /// so there is no offset arithmetic. `image` came back as something with
    /// numeric keys and `getImageFormat()` says `jpg`, which makes it bytes —
    /// but the survey capped its key list, so every plausible container is
    /// handled here and the one that was actually found is reported. Guessing
    /// this page's shapes has gone badly enough times.
    static func trickPlayFrameSource(atSeconds seconds: Double) -> String {
        """
        \(accessor)
        function fail(why) { return JSON.stringify({ ok: false, why: String(why).slice(0, 200) }); }
        if (!player || typeof player.getTrickPlayFrame !== 'function') {
            return fail('no getTrickPlayFrame');
        }
        try {
            var frame = player.getTrickPlayFrame(Math.max(0, Math.round(\(seconds) * 1000)));
            if (!frame) { return fail('frame null'); }
            var raw = frame.image;
            if (!raw) { return fail('frame has no image; keys=' + Object.keys(frame).join(',')); }

            /* Every failure below says what it actually saw. The survey capped
               its key list at twenty-four, so whether `image` is a byte array
               or a list of twenty-four somethings was never established — and
               a wrong guess here decodes to nothing at all, silently, which is
               the worst way for this to be wrong. */
            var about = 'ctor=' + ((raw.constructor && raw.constructor.name) || '?')
                + ' tag=' + Object.prototype.toString.call(raw)
                + ' len=' + (typeof raw.length === 'number' ? raw.length : 'n/a')
                + ' byteLength=' + (typeof raw.byteLength === 'number' ? raw.byteLength : 'n/a');

            if (typeof raw === 'string') {
                return raw.indexOf('data:') === 0
                    ? JSON.stringify({ ok: true, url: raw, about: about })
                    : fail('string, not a data url: ' + raw.slice(0, 80));
            }
            if (typeof Blob !== 'undefined' && raw instanceof Blob) {
                return fail('Blob — needs a reader; ' + about);
            }

            var bytes = null;
            if (raw instanceof Uint8Array) { bytes = raw; }
            else if (raw instanceof ArrayBuffer) { bytes = new Uint8Array(raw); }
            else if (raw.buffer instanceof ArrayBuffer) { bytes = new Uint8Array(raw.buffer); }
            else if (typeof raw.length === 'number') {
                bytes = new Uint8Array(Array.prototype.slice.call(raw));
            }
            if (!bytes || !bytes.length) { return fail('no bytes; ' + about); }

            /* A JPEG starts FF D8 FF and a PNG 89 50 4E 47. If the first bytes
               are neither, whatever this is was not an image and encoding it
               would produce a data URL that decodes to nothing. */
            var head = [];
            for (var h = 0; h < Math.min(4, bytes.length); h++) { head.push(bytes[h]); }
            var isJPEG = bytes[0] === 0xFF && bytes[1] === 0xD8;
            var isPNG = bytes[0] === 0x89 && bytes[1] === 0x50;
            if (!isJPEG && !isPNG) {
                return fail('not image bytes; head=' + head.join(',') + ' ' + about);
            }

            /* Chunked: `String.fromCharCode.apply` on a whole JPEG overruns
               the argument limit, and a character at a time is slow enough to
               feel during a drag. */
            var parts = [];
            for (var i = 0; i < bytes.length; i += 8192) {
                parts.push(String.fromCharCode.apply(
                    null, bytes.subarray ? bytes.subarray(i, i + 8192)
                                         : bytes.slice(i, i + 8192)));
            }
            return JSON.stringify({
                ok: true,
                url: 'data:image/' + (isPNG ? 'png' : 'jpeg') + ';base64,' + btoa(parts.join('')),
                about: about + ' head=' + head.join(',')
            });
        } catch (e) { return fail('threw: ' + e); }
        """
    }

    /// What `trickPlayFrameSource` answers with. A frame either arrives or
    /// says why it did not — a preview that fails silently is one nobody can
    /// fix from a log.
    struct FrameResult: Decodable, Sendable {
        var ok: Bool
        var url: String?
        var about: String?
        var why: String?

        static func decode(_ json: String) -> FrameResult? {
            guard let data = json.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(FrameResult.self, from: data)
        }
    }

    /// JSON is a JS expression, so this is also the correct way to embed a
    /// string in one — quotes, backslashes and newlines all handled. Netflix's
    /// own track ids contain separators that need it.
    private static func jsString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let literal = String(data: data, encoding: .utf8) else { return "\"\"" }
        return literal
    }

    /// Netflix's own label for what is playing — "시즌 1: 1화" and the like.
    ///
    /// Its title fact string is about the *title*, so it never carries an
    /// episode. This does. The shape is not documented and was not in the
    /// survey, so anything that is not a plain string comes back described
    /// rather than swallowed.
    static let nowPlayingLabelSource = """
        \(accessor)
        if (!vp || !ids || !ids.length) { return ""; }
        try {
            var id = ids[ids.length - 1];
            if (typeof vp.getUILabelForSessionId !== 'function') { return ""; }
            var label = vp.getUILabelForSessionId(id);
            if (label === null || label === undefined) { return ""; }
            if (typeof label === 'string') { return label; }
            return 'shape:' + Object.prototype.toString.call(label)
                + ' keys=' + Object.keys(label).slice(0, 12).join(',');
        } catch (e) { return ""; }
        """

    /// Whether the API is there at all. Asked once a viewing settles so the
    /// app can stop reaching for the DOM routes it no longer needs — and so a
    /// build where Netflix has moved the object says so in the log instead of
    /// quietly getting worse.
    static let probeSource = """
        \(accessor)
        return !!(player && typeof player.seek === 'function');
        """

#if DEBUG
    /// Enumerates what the player object actually offers.
    ///
    /// Written because three guesses in a row have been wrong on this page —
    /// `controls-standard`, `role="slider"`, `menuitemradio` — and each cost a
    /// device round trip. The names below are what published examples mention;
    /// none of them has been seen on this build. This reports the real surface
    /// so the next thing built against it is built against a measurement.
    ///
    /// Specifically hunting for:
    /// * a seek and its units,
    /// * audio and timed-text track lists, which would replace the DOM menu
    ///   acrobatics in `NetflixTrackMenu` entirely,
    /// * the scrub preview images. A published example reads them as
    ///   `progressImageRoot` plus a zero-padded index of `time / 10000` and
    ///   `.jpg` — ordinary images, no DRM — but it reads them off the removed
    ///   `netflix.cadmium` namespace, so where they live now is unknown.
    static let surveySource = """
        \(accessor)

        function names(o, limit) {
            var out = [], seen = {};
            try {
                for (var cur = o; cur && cur !== Object.prototype; cur = Object.getPrototypeOf(cur)) {
                    Object.getOwnPropertyNames(cur).forEach(function (k) {
                        if (!seen[k]) { seen[k] = 1; out.push(k); }
                    });
                }
            } catch (e) { return ['<threw: ' + e + '>']; }
            out.sort();
            return limit ? out.slice(0, limit) : out;
        }

        /* Anything that smells like a preview image, wherever it is hiding. */
        function imagey(o) {
            var hits = [];
            try {
                names(o).forEach(function (k) {
                    if (/image|thumb|trick|preview|progress|storyboard/i.test(k)) {
                        var v;
                        try { v = o[k]; } catch (e) { v = '<threw>'; }
                        hits.push(k + '=' + (typeof v === 'function' ? 'fn' : String(v).slice(0, 90)));
                    }
                });
            } catch (e) { /* fail open */ }
            return hits;
        }

        if (!window.netflix) { return 'player api: no netflix global — wrong content world?'; }
        if (!api) { return 'player api: netflix present, getAPI() missing'; }
        if (!vp) { return 'player api: getAPI() present, videoPlayer missing. api=' + names(api, 40).join(','); }
        if (!player) { return 'player api: videoPlayer present, no session. sessions=' + (ids ? ids.length : -1)
            + ' vp=' + names(vp, 40).join(','); }

        var lines = [];
        lines.push('player=' + names(player, 120).join(','));
        lines.push('videoPlayer=' + names(vp, 60).join(','));
        lines.push('imagey.player=' + imagey(player).join(' | '));
        lines.push('imagey.api=' + imagey(api).join(' | '));
        try {
            if (typeof player.getCurrentTime === 'function') {
                lines.push('currentTime=' + player.getCurrentTime());
            }
            if (typeof player.getDuration === 'function') {
                lines.push('duration=' + player.getDuration());
            }
        } catch (e) { lines.push('time reads threw: ' + e); }

        return 'player api survey — ' + lines.join(' ;; ');
        """

    /// The second survey: what the interesting methods actually take and
    /// return.
    ///
    /// The first one answered *which* methods exist. `getTrickPlayFrame` is
    /// the scrub preview and `getTimedTextTrackList` / `getAudioTrackList`
    /// would replace `NetflixTrackMenu` outright — but a name is not a
    /// signature, and building against an assumed one is how the last three
    /// rounds were lost. So this calls them and reports the shapes.
    ///
    /// Every call is wrapped on its own: a wrong argument shape throws, and a
    /// throw that takes the whole survey with it teaches nothing about the
    /// calls that came after.
    static let shapeSurveySource = """
        \(accessor)
        if (!player) { return 'shape survey: no player'; }

        function shape(v, depth) {
            try {
                if (v === null || v === undefined) { return String(v); }
                var t = typeof v;
                if (t === 'function') { return 'fn'; }
                if (t !== 'object') { return t + ':' + String(v).slice(0, 60); }
                if (Array.isArray(v)) {
                    return 'array[' + v.length + ']'
                        + (v.length && depth ? ' of ' + shape(v[0], depth - 1) : '');
                }
                var keys = Object.keys(v).slice(0, 24);
                if (!depth) { return '{' + keys.join(',') + '}'; }
                return '{' + keys.map(function (k) {
                    return k + '=' + shape(v[k], depth - 1);
                }).join(' ') + '}';
            } catch (e) { return '<threw>'; }
        }

        function attempt(label, fn) {
            try { return label + '=' + shape(fn(), 1); }
            catch (e) { return label + ' threw: ' + String(e).slice(0, 90); }
        }

        var now = 0;
        try { now = player.getCurrentTime(); } catch (e) { /* fail open */ }

        var out = [];
        out.push('now=' + now);

        /* The preview frames. Argument shape unknown — a time in ms is the
           obvious guess, but so is an options object, so both are tried. */
        out.push(attempt('trick(ms)', function () { return player.getTrickPlayFrame(now); }));
        out.push(attempt('trick(ms,obj)', function () {
            return player.getTrickPlayFrame(now, { width: 320 });
        }));
        out.push(attempt('trick()', function () { return player.getTrickPlayFrame(); }));
        out.push(attempt('imageFormat', function () { return api.getImageFormat(); }));

        /* The track lists, which would retire NetflixTrackMenu. */
        out.push(attempt('timedTextList', function () { return player.getTimedTextTrackList(); }));
        out.push(attempt('timedText', function () { return player.getTimedTextTrack(); }));
        out.push(attempt('audioList', function () { return player.getAudioTrackList(); }));
        out.push(attempt('audio', function () { return player.getAudioTrack(); }));

        /* Skip Intro and friends, which the window keeps but a docked picture
           loses — worth knowing whether they are reachable natively. */
        out.push(attempt('markers', function () { return vp.getContentMarkers(); }));
        out.push(attempt('timecodeStart', function () { return vp.getTimecodeStart(); }));
        out.push(attempt('chapters', function () { return player.getChapters(); }));
        out.push(attempt('videoSize', function () { return player.getVideoSize(); }));
        out.push(attempt('metadata', function () { return vp.getActiveVideoMetadata(); }));

        return 'shape survey — ' + out.join(' ;; ');
        """
#endif
}

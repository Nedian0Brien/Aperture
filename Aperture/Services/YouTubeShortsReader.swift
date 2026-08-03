import WebKit

/// The Shorts surface — a vertical pager rather than a video with a scrubber.
///
/// This is the one YouTube surface with no Netflix analogue at all, and the one
/// place where drawing the watch page natively would have been actively wrong.
/// A Short is 720×1280, thirty seconds long, and the whole interaction is
/// *next*. The landscape transport it used to open into offered a scrub bar
/// across half a minute and no way to move on, which is the opposite of both.
enum YouTubeShortsReader {
    struct Short: Sendable, Equatable, Codable {
        let videoID: String
        let title: String
        let channel: String
        /// `/@handle`. YouTube writes it as `/@handle/shorts` here, and the
        /// trailing segment is dropped so it addresses the channel rather than
        /// its Shorts tab.
        let channelHref: String
        /// YouTube's own accessibility label for the like button, which is
        /// where the count survives the rolling-number odometer — the same trap
        /// the watch page sets. Measured "다른 사용자 9.1만명과 함께…".
        let likes: String
        let isLiked: Bool
        let hasNext: Bool
        let hasPrevious: Bool

        var isUsable: Bool { videoID.isEmpty == false }
    }

    /// Reads whichever Short is on screen.
    ///
    /// **Not scoped to `ytd-reel-video-renderer[is-active]`.** Measured: there
    /// is exactly one reel renderer, it carries `id="reel-video-renderer"`, and
    /// it has no `is-active` attribute at all — an earlier scoping through that
    /// selector matched nothing. The page holds one Short's worth of chrome and
    /// swaps it, so the document is the right scope.
    ///
    /// The player is no help here either: `getVideoData()` on a Shorts page
    /// came back with an empty title and `getDuration()` of 0 while the picture
    /// was on screen. Everything below is read off the page.
    nonisolated static let source: String = #"""
    return (async function () {
        'use strict';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function text(sel) {
            try {
                var el = document.querySelector(sel);
                return el ? (el.textContent || '').replace(/\s+/g, ' ').trim() : '';
            } catch (e) { return ''; }
        }

        function read() {
            var like = document.querySelector(
                '#like-button button, ytd-reel-video-renderer like-button-view-model button'
            );
            var channelLink = document.querySelector('ytd-reel-video-renderer a[href^="/@"]');
            var href = channelLink ? (channelLink.getAttribute('href') || '') : '';
            /* "/@handle/shorts" addresses the channel's Shorts tab; the channel
               itself is one segment up, which is where a tap should land. */
            var handle = href.replace(/\/(shorts|videos|streams|playlists)$/, '');
            return {
                ok: true,
                videoID: (location.pathname.match(/\/shorts\/([A-Za-z0-9_-]{11})/) || [])[1] || '',
                title: text('yt-shorts-video-title-view-model')
                    || text('.ytShortsVideoTitleViewModelShortsVideoTitle'),
                channel: text('.ytReelChannelBarViewModelChannelName a')
                    || (channelLink ? (channelLink.textContent || '').trim() : ''),
                channelHref: handle,
                likes: like ? (like.getAttribute('aria-label') || '') : '',
                isLiked: !!like && like.getAttribute('aria-pressed') === 'true',
                hasNext: !!document.querySelector('#navigation-button-down button'),
                hasPrevious: !!document.querySelector('#navigation-button-up button')
            };
        }

        try {
            /* The title arrives a beat after the route does. Waiting for it
               rather than for a fixed delay is what stops the surface drawing a
               nameless Short for half a second on every page. */
            for (var waited = 0; waited < 4000; waited += 200) {
                var probe = read();
                if (probe.videoID && probe.title) { return JSON.stringify(probe); }
                await sleep(200);
            }
            return JSON.stringify(read());
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Presses YouTube's own reel navigation.
    ///
    /// Measured: pressing `#navigation-button-down button` moved the route from
    /// `/shorts/-ttlO-VtpGQ` to `/shorts/ZHjtmMk2Gl4` and swapped the page's
    /// title with it. YouTube decides what comes next — the app is not choosing
    /// a video, it is pressing the control the viewer would have swiped.
    static func paginateSource(next: Bool) -> String {
        let selector = next ? "#navigation-button-down button" : "#navigation-button-up button"
        return #"""
        return (async function () {
            'use strict';
            function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
            try {
                var button = document.querySelector('\#(selector)');
                if (!button) { return JSON.stringify({ ok: false, reason: 'no more' }); }
                var was = location.pathname;
                button.click();
                /* YouTube routes client-side, so the URL is the signal that the
                   press took rather than any callback. */
                for (var waited = 0; waited < 3000; waited += 150) {
                    if (location.pathname !== was) { return JSON.stringify({ ok: true }); }
                    await sleep(150);
                }
                return JSON.stringify({ ok: false, reason: 'route did not move' });
            } catch (e) {
                return JSON.stringify({ ok: false, reason: String(e) });
            }
        })();
        """#
    }

    static func decode(json: String) -> Short? {
        struct Raw: Decodable {
            let ok: Bool
            let videoID: String?
            let title: String?
            let channel: String?
            let channelHref: String?
            let likes: String?
            let isLiked: Bool?
            let hasNext: Bool?
            let hasPrevious: Bool?
        }
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data),
              raw.ok else { return nil }

        return Short(
            videoID: raw.videoID ?? "",
            title: raw.title ?? "",
            channel: raw.channel ?? "",
            channelHref: raw.channelHref ?? "",
            likes: raw.likes ?? "",
            isLiked: raw.isLiked ?? false,
            hasNext: raw.hasNext ?? false,
            hasPrevious: raw.hasPrevious ?? false
        )
    }
}

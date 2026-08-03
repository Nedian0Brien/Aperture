import WebKit

/// Reads the watch page — the video's own facts, its chapters, what YouTube
/// lists beside it, and its comments.
///
/// This is where the YouTube port stops resembling the Netflix one. Netflix has
/// a detail modal that can be opened, read and closed without ever leaving the
/// browse page, and most of `NetflixCatalogReader` exists to work it. YouTube
/// has no modal at all: a tile goes straight to `/watch`, and everything a
/// detail sheet would have shown is the second column of the page the viewer is
/// already on. So this reads a page rather than opening one.
enum YouTubeWatchReader {
    struct Chapter: Identifiable, Sendable, Hashable, Codable {
        let id: String
        let title: String
        /// YouTube's own label, "0:00". Kept as text because it is what the
        /// list shows; `startSeconds` is what seeking uses.
        let timestamp: String
        let startSeconds: Double
        let still: URL?
    }

    struct Comment: Identifiable, Sendable, Hashable, Codable {
        let id: String
        let author: String
        /// `/@handle`, as YouTube wrote it.
        let authorHref: String
        let avatar: URL?
        let text: String
        /// "1시간 전", already formatted.
        let published: String
        /// Empty where YouTube drew no count, which is what it draws for a
        /// comment with no likes — measured 27 counts across 40 threads.
        let likes: String
        let isPinned: Bool
        let isHearted: Bool
        /// YouTube's own "답글 3개" button label. Empty when a thread has no
        /// replies — measured on 7 of 40 threads.
        let replyLabel: String
        /// Filled once the viewer asks for them. YouTube loads replies lazily
        /// and pages them, so this is what arrived rather than what the label
        /// claims — measured 7 loaded against a claimed 19, and 10 against 961.
        var replies: [Comment] = []
        var repliesLoaded = false

        /// Whether YouTube has more of this thread than it handed over.
        /// Reported so the sheet never presents a truncated thread as whole.
        var hasMoreReplies = false
    }

    struct Detail: Sendable, Codable {
        let videoID: String
        let title: String
        let channel: String
        let channelHref: String
        let channelAvatar: URL?
        let subscribers: String
        /// "조회수 7,966회 • 2026. 8. 2.", split out of YouTube's own tooltip.
        let views: String
        let published: String
        let description: String
        /// YouTube's accessibility label for its like button, which is the only
        /// place the count survives — see `likeCountSource`.
        /// Mutable: the app presses YouTube's own controls and reads back
        /// what they became, so these are the two fields a viewing changes.
        var likes: String
        var isLiked: Bool
        var isSubscribed: Bool
        var chapters: [Chapter] = []
        var related: [YouTubeCatalogReader.Tile] = []
        var comments: [Comment] = []
        /// YouTube's own header, "댓글 124개". The list below it is the first
        /// page — measured 40 threads under a header claiming 124.
        var commentHeader: String = ""
        var commentsLoaded = false
    }

    /// `sleep`, defined once.
    ///
    /// Every injected source in this file needs it and each had written its own
    /// — seven identical copies. They are interpolated rather than shared at
    /// runtime because each source is evaluated on its own; one Swift constant
    /// is the closest thing to a single definition there is here.
    nonisolated static let sleepSource: String = #"""
        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
    """#

    /// One comment as the injected reader writes it.
    ///
    /// **One copy.** This struct existed three times in this file — inside
    /// `decode`, inside the more-comments decoder, and inside the reply decoder
    /// — so a field added to the reader had to be added in three places, and
    /// adding it in two would have gone unnoticed. That is the exact
    /// stale-in-one-place failure the tests here exist to catch.
    private struct RawComment: Decodable {
        let id: String
        let author: String
        let authorHref: String
        let avatar: String?
        let text: String
        let published: String
        let likes: String
        let isPinned: Bool
        let isHearted: Bool
        let replyLabel: String

        var decoded: Comment {
            Comment(
                id: id,
                author: author,
                authorHref: authorHref,
                avatar: avatar.flatMap(URL.init(string:)),
                text: text,
                published: published,
                likes: likes,
                isPinned: isPinned,
                isHearted: isHearted,
                replyLabel: replyLabel
            )
        }
    }

    /// **The rolling-number trap, which cost the first two attempts at this.**
    ///
    /// YouTube animates view and like counts with `yt-animated-rolling-number`,
    /// an odometer that puts every digit 0–9 in the DOM so it can scroll them.
    /// Reading `textContent` on the element that appears to hold the view count
    /// returns `"조회수 12345678901234567890123456789 , …"` — measured, four of
    /// these on one watch page. Nothing about it looks like a failure; it looks
    /// like a number.
    ///
    /// The real values are elsewhere and both were measured:
    ///
    /// - views and date: `ytd-watch-info-text #tooltip` →
    ///   `"조회수 7,966회 • 2026. 8. 2. • #모험러 #게임뉴스"`
    /// - likes: the like button's `aria-label` →
    ///   `"다른 사용자 503명과 함께 이 동영상에 좋아요 표시"`
    ///
    /// So neither count is ever read from the element that draws it.
    nonisolated static let metadataReaderSource: String = #"""
        function apWatchText(sel) {
            try {
                var el = document.querySelector(sel);
                return el ? (el.textContent || '').replace(/\s+/g, ' ').trim() : '';
            } catch (e) { return ''; }
        }

        /* Never call this on anything holding a rolling number. */
        function apViewsAndDate() {
            var tip = apWatchText('ytd-watch-info-text #tooltip');
            if (!tip) { return { views: '', published: '' }; }
            /* YouTube joins the pieces with bullets and puts the uploader's
               hashtags on the end. Measured: 조회수 · 날짜 · #태그 #태그. */
            var parts = tip.split('•');
            var views = (parts[0] || '').trim();
            var published = (parts[1] || '').trim();
            if (published.indexOf('#') === 0) { published = ''; }
            return { views: views, published: published };
        }

        function apLikes() {
            try {
                var button = document.querySelector(
                    'like-button-view-model button, #segmented-like-button button'
                );
                if (!button) { return { label: '', liked: false }; }
                return {
                    label: button.getAttribute('aria-label') || '',
                    /* YouTube reports the liked state properly, which Netflix
                       never did — its rating had to be read off an icon name. */
                    liked: button.getAttribute('aria-pressed') === 'true'
                };
            } catch (e) { return { label: '', liked: false }; }
        }

        function apSubscribed() {
            try {
                var button = document.querySelector(
                    '#subscribe-button button, ytd-subscribe-button-renderer button'
                );
                if (!button) { return false; }
                if (button.getAttribute('aria-pressed') === 'true') { return true; }
                /* Measured on a channel not subscribed to: the button reads
                   "구독" and its label is "…을(를) 구독합니다." Once subscribed
                   YouTube swaps both, so the visible label is the tell. */
                var text = (button.textContent || '').trim();
                return text.length > 0 && text.indexOf('구독') !== 0;
            } catch (e) { return false; }
        }

        /* Chapters live in an engagement panel that YouTube does not always
           mount — measured 9 items on one video and 0 on another that simply
           has no chapters. An absent list is an answer, not a failed read. */
        function apChapters() {
            var out = [];
            try {
                var items = document.querySelectorAll('ytd-macro-markers-list-item-renderer');
                for (var i = 0; i < items.length; i++) {
                    var item = items[i];
                    var title = item.querySelector('#details h4, #details .macro-markers');
                    var time = item.querySelector('#time');
                    var stamp = time ? (time.textContent || '').trim() : '';
                    var seconds = 0;
                    var pieces = stamp.split(':');
                    for (var p = 0; p < pieces.length; p++) {
                        seconds = seconds * 60 + (parseInt(pieces[p], 10) || 0);
                    }
                    var img = item.querySelector('img');
                    out.push({
                        id: 'chapter-' + i,
                        title: title ? (title.textContent || '').trim() : '',
                        timestamp: stamp,
                        startSeconds: seconds,
                        still: img ? (img.currentSrc || img.getAttribute('src') || null) : null
                    });
                }
            } catch (e) {}
            return out;
        }
    """#

    /// Reads the comment threads YouTube has rendered.
    ///
    /// Comments are still Polymer — `ytd-comment-thread-renderer` wrapping a
    /// `ytd-comment-view-model` — where the feed around them has moved to Lit
    /// view models. Measured on one video: 40 threads under a header reading
    /// "댓글 124개", with author, handle, body and time on 40 of 40, avatars on
    /// 37 (lazy, like every other image here) and like counts on 27 (a comment
    /// with no likes has no count rather than a zero).
    ///
    /// **The badges are a trap.** `#pinned-comment-badge` and `#creator-heart`
    /// are present on every single thread — measured 40 of 40 — as empty,
    /// unrendered containers. Testing for the element reports every comment as
    /// pinned and hearted. What distinguishes a real one is that it is laid out
    /// and has text, so both are checked that way.
    ///
    /// Nothing here presses "더보기". YouTube renders the first page and loads
    /// the rest on scroll, and reaching them is the viewer's scroll — the same
    /// bargain the feed sweep makes.
    nonisolated static let commentReaderSource: String = #"""
        /* An element that exists but was never laid out is YouTube saying no. */
        function apBadgeShown(el) {
            try {
                return !!el && el.offsetParent !== null && (el.textContent || '').trim().length > 0;
            } catch (e) { return false; }
        }

        /* One comment, wherever it sits. A reply is the same
           `ytd-comment-view-model` a top-level comment is — measured: 10 of 10
           replies gave author, body, time and likes off the same hooks, with 9
           of 10 avatars, lazy exactly like every other image here. So the two
           are read by one function rather than by two that can drift. */
        function apReadCommentNode(view, id) {
            try {
                if (!view) { return null; }
                var author = view.querySelector('#author-text');
                var body = view.querySelector('#content-text');
                if (!author || !body) { return null; }
                var time = view.querySelector('#published-time-text a')
                    || view.querySelector('#published-time-text');
                var votes = view.querySelector('#vote-count-middle');
                var avatar = view.querySelector('#author-thumbnail img');
                return {
                    id: id,
                    author: (author.textContent || '').trim(),
                    authorHref: (author.getAttribute('href') || '').split('?')[0],
                    avatar: avatar
                        ? (avatar.currentSrc || avatar.getAttribute('src') || null)
                        : null,
                    text: (body.textContent || '').trim(),
                    published: time ? (time.textContent || '').trim() : '',
                    likes: votes ? (votes.textContent || '').trim() : '',
                    isPinned: apBadgeShown(view.querySelector('#pinned-comment-badge')),
                    isHearted: apBadgeShown(view.querySelector('#creator-heart')),
                    replyLabel: ''
                };
            } catch (e) { return null; }
        }

        function apReadComments(limit) {
            var out = [];
            try {
                var threads = document.querySelectorAll('ytd-comment-thread-renderer');
                for (var i = 0; i < threads.length && out.length < limit; i++) {
                    var thread = threads[i];
                    /* The thread's own comment, not one of its replies — an
                       expanded thread holds both, and `querySelector` would
                       take whichever came first in the DOM. */
                    var view = thread.querySelector('ytd-comment-view-model#comment')
                        || thread.querySelector('ytd-comment-view-model');
                    var read = apReadCommentNode(view, 'comment-' + i);
                    if (!read) { continue; }
                    var more = thread.querySelector('#more-replies');
                    read.replyLabel = more
                        ? (more.textContent || '').replace(/\s+/g, ' ').trim()
                        : '';
                    out.push(read);
                }
            } catch (e) {}
            return out;
        }

        function apCommentHeader() {
            try {
                var count = document.querySelector('ytd-comments-header-renderer #count');
                return count ? (count.textContent || '').replace(/\s+/g, ' ').trim() : '';
            } catch (e) { return ''; }
        }
    """#

    /// Reads the whole watch surface in one pass.
    ///
    /// Comments are behind a scroll — measured `ytd-comments#comments` in the
    /// page with zero threads inside it until the page was stepped down — so
    /// this sweeps for them the way the feed reader sweeps for artwork, then
    /// returns to the top. The sweep is skipped when `withComments` is false,
    /// which is what the first read does: the video is already playing and the
    /// viewer is looking at the picture, not at a comment thread.
    nonisolated static let source: String = #"""
    return (async function () {
        'use strict';

    \#(sleepSource)

    \#(YouTubeCatalogReader.tileReaderSource)

    \#(metadataReaderSource)

    \#(commentReaderSource)

        async function apAwaitTitle(maxMs) {
            for (var waited = 0; waited < maxMs; waited += 200) {
                if (apWatchText('h1.ytd-watch-metadata yt-formatted-string')) { return true; }
                await sleep(200);
            }
            return false;
        }

        async function apSweepForComments(maxSteps) {
            var startY = window.scrollY;
            try {
                for (var i = 0; i < maxSteps; i++) {
                    window.scrollTo(0, window.scrollY + window.innerHeight * 0.9);
                    await sleep(700);
                    if (document.querySelectorAll('ytd-comment-thread-renderer').length > 0) {
                        /* One more step once they start arriving, so the first
                           page is whole rather than whatever had mounted at the
                           moment the first one appeared. */
                        window.scrollTo(0, window.scrollY + window.innerHeight * 0.9);
                        await sleep(900);
                        break;
                    }
                }
            } catch (e) {}
            try {
                window.scrollTo(0, startY);
                await sleep(200);
            } catch (e) {}
        }

        try {
            await apAwaitTitle(4000);

            var counts = apViewsAndDate();
            var likes = apLikes();
            var channelLink = document.querySelector('ytd-channel-name#channel-name a');
            var ownerAvatar = document.querySelector('#owner #avatar img, ytd-video-owner-renderer img');

            var out = {
                ok: true,
                videoID: (location.search.match(/[?&]v=([A-Za-z0-9_-]{11})/) || [])[1]
                    || (location.pathname.match(/\/shorts\/([A-Za-z0-9_-]{11})/) || [])[1]
                    || '',
                title: apWatchText('h1.ytd-watch-metadata yt-formatted-string'),
                channel: channelLink ? (channelLink.textContent || '').trim() : '',
                channelHref: channelLink
                    ? ((channelLink.getAttribute('href') || '').split('?')[0])
                    : '',
                channelAvatar: ownerAvatar
                    ? (ownerAvatar.currentSrc || ownerAvatar.getAttribute('src') || null)
                    : null,
                subscribers: apWatchText('#owner-sub-count'),
                views: counts.views,
                published: counts.published,
                /* The expander's own text. `#description` and the inner
                   attributed string both came back empty — measured — and this
                   one came back with the description. */
                description: apWatchText('ytd-text-inline-expander #snippet')
                    || apWatchText('#description-inline-expander'),
                likes: likes.label,
                isLiked: likes.liked,
                isSubscribed: apSubscribed(),
                chapters: apChapters(),
                related: [],
                comments: [],
                commentHeader: '',
                commentsLoaded: false
            };

            /* What YouTube lists beside the video. Same lockup markup as the
               feed, so the same reader — measured 40 of them, and zero
               `ytd-compact-video-renderer`, which is what the old markup would
               have been.

               **Anchored on the renderer, not on the column it sits in.** This
               read `#secondary`, which is where the list lives only while the
               page is wide enough for two columns. The app's picture is one
               panel of several now rather than the whole window, so the page
               inside it is narrower than that: measured at 900px,
               `ytd-watch-flexy` takes an `is-single-column` attribute and the
               list moves to `#related` under `#below` — 0 lockups in
               `#secondary`, 20 in `#related`. The device agreed, and said so
               on every video: "0 related".

               The renderer itself is in both layouts, so that is what this
               asks for. The columns are kept as fallbacks rather than dropped;
               nothing is gained by narrowing the search to one answer. */
            var related = document.querySelector('ytd-watch-next-secondary-results-renderer')
                || document.querySelector('#secondary')
                || document.querySelector('#related');
            var lockups = related ? related.querySelectorAll(LOCKUP) : [];
            var seen = {};
            for (var i = 0; i < lockups.length; i++) {
                var tile = apReadLockup(lockups[i]);
                if (!tile || !tile.videoID || seen[tile.videoID]) { continue; }
                seen[tile.videoID] = 1;
                tile.scopedID = 'related:' + tile.videoID;
                out.related.push(tile);
            }

            if (withComments) {
                await apSweepForComments(6);
                out.comments = apReadComments(80);
                out.commentHeader = apCommentHeader();
                out.commentsLoaded = true;
            }

            return JSON.stringify(out);
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Comments, and nothing else.
    ///
    /// **Asking for comments used to mean reading the entire page again.**
    /// `loadComments` called the full reader with `withComments: true`, which
    /// waited for the title a second time, re-read the metadata, the chapters
    /// and the related column, and only then swept. All of that had landed
    /// seconds earlier and none of it had changed.
    ///
    /// This sweeps and reads the threads. The sweep polls rather than sleeping
    /// a flat 700ms a step: measured on a treated watch page, the first page of
    /// comments mounted on the *first* step, so the fixed sleeps were spending
    /// most of their time waiting for something that had already happened.
    nonisolated static let commentsSource: String = #"""
    return (async function () {
        'use strict';

    \#(sleepSource)

    \#(commentReaderSource)

        function apThreads() {
            return document.querySelectorAll('ytd-comment-thread-renderer').length;
        }

        /* Waits for a condition rather than for the clock. */
        async function apUntil(test, budgetMs) {
            for (var waited = 0; waited < budgetMs; waited += 100) {
                if (test()) { return true; }
                await sleep(100);
            }
            return false;
        }

        try {
            var startY = window.scrollY;
            var landed = false;
            for (var i = 0; i < 6 && !landed; i++) {
                window.scrollTo(0, window.scrollY + window.innerHeight * 0.9);
                landed = await apUntil(function () { return apThreads() > 0; }, 900);
            }
            if (landed) {
                /* One more step for a whole first page rather than whatever
                   had mounted at the moment the first thread appeared —
                   polled, so it costs only as long as it takes. */
                var before = apThreads();
                window.scrollTo(0, window.scrollY + window.innerHeight * 0.9);
                await apUntil(function () { return apThreads() > before; }, 900);
            }
            var comments = apReadComments(80);
            var header = apCommentHeader();
            try { window.scrollTo(0, startY); } catch (e) {}
            return JSON.stringify({ ok: true, comments: comments, header: header });
        } catch (e) {
            return JSON.stringify({ ok: false, comments: [], header: '', reason: String(e) });
        }
    })();
    """#

    struct CommentsRead: Decodable {
        let ok: Bool
        let comments: [Comment]
        let header: String
    }

    static func decodeComments(json: String) -> CommentsRead? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(CommentsRead.self, from: data)
    }

    /// Loads more comments by stepping the page again, and returns the whole
    /// first-plus-next set rather than a delta — YouTube appends in place, so
    /// re-reading is simpler than diffing and cannot drop a thread.
    nonisolated static let moreCommentsSource: String = #"""
    return (async function () {
        'use strict';

    \#(sleepSource)

    \#(commentReaderSource)

        try {
            var before = document.querySelectorAll('ytd-comment-thread-renderer').length;
            var startY = window.scrollY;
            for (var i = 0; i < 4; i++) {
                window.scrollTo(0, document.documentElement.scrollHeight);
                await sleep(900);
                if (document.querySelectorAll('ytd-comment-thread-renderer').length > before) {
                    break;
                }
            }
            await sleep(600);
            var comments = apReadComments(300);
            window.scrollTo(0, startY);
            return JSON.stringify({
                ok: true,
                comments: comments,
                commentHeader: apCommentHeader(),
                /* Whether that press was worth anything is YouTube's answer
                   rather than a count the app keeps, the same way Netflix's
                   expander was. */
                grew: comments.length > before
            });
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Expands one thread's replies through YouTube's own control.
    ///
    /// **Scrolling the thread into view before pressing is load-bearing, and
    /// leaving it out is what made this look impossible.** Four earlier
    /// attempts pressed the button where it sat, watched
    /// `ytd-continuation-item-renderer` and `yt-ghost-comments` stay in place
    /// for eight seconds, and concluded YouTube would not serve replies to a
    /// scripted press. It serves them fine: centre the thread, wait a beat,
    /// press the **inner** `button` rather than the `ytd-button-renderer`
    /// wrapper, and the replies arrive in 400–800ms. Measured across eight
    /// threads on two videos, every one of them.
    ///
    /// The wrapper is the other half of it. Clicking `#more-replies` itself
    /// does nothing except leave the thread half-open, which is what made the
    /// second attempt fail differently from the first.
    ///
    /// YouTube pages replies as well: a thread claiming 961 handed over 10, and
    /// one claiming 19 handed over 7. What came back is what is reported.
    static func expandRepliesSource(threadIndex: Int) -> String {
        #"""
        return (async function () {
            'use strict';
        \#(sleepSource)

        \#(commentReaderSource)

            try {
                var threads = document.querySelectorAll('ytd-comment-thread-renderer');
                if (\#(threadIndex) < 0 || \#(threadIndex) >= threads.length) {
                    return JSON.stringify({ ok: false, reason: 'thread is gone' });
                }
                var thread = threads[\#(threadIndex)];
                var wrapper = thread.querySelector('#more-replies');
                if (!wrapper) {
                    return JSON.stringify({ ok: false, reason: 'nothing to expand' });
                }
                /* The wrapper is a `ytd-button-renderer`; pressing it does
                   nothing at all. The button inside is the control. */
                var button = wrapper.querySelector('button');
                if (!button) {
                    return JSON.stringify({ ok: false, reason: 'no button inside the wrapper' });
                }

                /* How many YouTube says there are, taken before the press —
                   the label goes away with it. This is what "is there more"
                   is decided on; see the comment on `hasMore` below. */
                var claimed = parseInt(
                    ((wrapper.textContent || '').match(/(\d[\d,]*)/) || [])[1] || '0', 10
                ) || 0;

                thread.scrollIntoView({ block: 'center' });
                await sleep(400);
                button.click();

                var replies = [];
                for (var waited = 0; waited < 8000; waited += 400) {
                    await sleep(400);
                    replies = thread.querySelectorAll(
                        'ytd-comment-replies-renderer ytd-comment-view-model'
                    );
                    if (replies.length > 0) { break; }
                }

                var out = [];
                for (var i = 0; i < replies.length; i++) {
                    var read = apReadCommentNode(replies[i], 'reply-\#(threadIndex)-' + i);
                    if (read) { out.push(read); }
                }
                return JSON.stringify({
                    ok: true,
                    replies: out,
                    claimed: claimed,
                    /* **Not** `ytd-continuation-item-renderer`, which was the
                       obvious signal and is a false positive: it stays under
                       the thread whether or not there is more. Measured on a
                       thread claiming 1 reply that handed over its 1 — the
                       continuation renderer was still there.

                       The counts are the honest answer. Measured: 1/1, 6/6 and
                       3/3 complete, against 7 of a claimed 19 and 10 of a
                       claimed 961. */
                    hasMore: claimed > 0 && out.length < claimed
                });
            } catch (e) {
                return JSON.stringify({ ok: false, reason: String(e) });
            }
        })();
        """#
    }

    struct RepliesResult: Sendable {
        var replies: [Comment]
        var hasMore: Bool
    }

    static func decodeReplies(json: String) -> RepliesResult? {
        struct Raw: Decodable {
            let ok: Bool
            let replies: [RawComment]?
            let hasMore: Bool?
        }
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data),
              raw.ok else { return nil }

        return RepliesResult(
            replies: (raw.replies ?? []).map(\.decoded),
            hasMore: raw.hasMore ?? false
        )
    }

    /// Re-sorts the comments through YouTube's own dropdown.
    ///
    /// Its options are read while the menu is open — it is a `tp-yt-iron-dropdown`
    /// and its items are not addressable until then — and the choice is made by
    /// position in that list, the same way a Netflix season is.
    ///
    /// Sorting throws away the page YouTube had loaded, so the caller re-reads
    /// rather than trying to merge: the first page of "최신순" has nothing to do
    /// with the first page of "인기순".
    nonisolated static let commentSortOptionsSource: String = #"""
    return (async function () {
        'use strict';
    \#(sleepSource)
        try {
            var menu = document.querySelector('ytd-comments-header-renderer #sort-menu, #sort-menu');
            if (!menu) { return JSON.stringify({ ok: false, reason: 'no sort menu' }); }
            var trigger = menu.querySelector('tp-yt-paper-button, button');
            if (!trigger) { return JSON.stringify({ ok: false, reason: 'no trigger' }); }
            trigger.click();
            await sleep(700);

            var items = document.querySelectorAll(
                'tp-yt-iron-dropdown tp-yt-paper-listbox tp-yt-paper-item'
            );
            var options = [], selected = null;
            for (var i = 0; i < items.length; i++) {
                var label = (items[i].textContent || '').replace(/\s+/g, ' ').trim();
                if (!label) { continue; }
                options.push({ index: i, name: label.split(' ')[0], label: label });
                if (items[i].getAttribute('aria-selected') === 'true') { selected = i; }
            }
            /* Put YouTube's menu back. A read must not leave the page in a
               state the viewer did not ask for. */
            document.body.click();
            await sleep(200);
            return JSON.stringify({ ok: true, options: options, selected: selected });
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    static func sortCommentsSource(index: Int) -> String {
        #"""
        return (async function () {
            'use strict';
        \#(sleepSource)
            try {
                var menu = document.querySelector('ytd-comments-header-renderer #sort-menu, #sort-menu');
                if (!menu) { return JSON.stringify({ ok: false, reason: 'no sort menu' }); }
                var trigger = menu.querySelector('tp-yt-paper-button, button');
                if (!trigger) { return JSON.stringify({ ok: false, reason: 'no trigger' }); }
                trigger.click();
                await sleep(700);
                var items = document.querySelectorAll(
                    'tp-yt-iron-dropdown tp-yt-paper-listbox tp-yt-paper-item'
                );
                if (\#(index) < 0 || \#(index) >= items.length) {
                    document.body.click();
                    return JSON.stringify({ ok: false, reason: 'option is gone' });
                }
                items[\#(index)].click();
                /* YouTube swaps the whole list, so this waits for it to rebuild
                   rather than reading the one that was already there. */
                await sleep(1600);
                return JSON.stringify({ ok: true });
            } catch (e) {
                return JSON.stringify({ ok: false, reason: String(e) });
            }
        })();
        """#
    }

    struct SortOption: Identifiable, Sendable, Hashable, Codable {
        let id: Int
        let name: String
        let label: String
    }

    static func decodeSortOptions(json: String) -> (options: [SortOption], selected: Int?)? {
        struct RawOption: Decodable {
            let index: Int
            let name: String
            let label: String
        }
        struct Raw: Decodable {
            let ok: Bool
            let options: [RawOption]?
            let selected: Int?
        }
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data),
              raw.ok else { return nil }
        return (
            (raw.options ?? []).map { SortOption(id: $0.index, name: $0.name, label: $0.label) },
            raw.selected
        )
    }

    /// Presses YouTube's own like button, and reads back what it became.
    ///
    /// The same bargain `NetflixCatalogReader.rateSource` makes: the app does
    /// not post anything, it presses the control the viewer is already looking
    /// at. There is no addressable API here and there should not be — an
    /// endpoint call would be the app acting as the viewer rather than the
    /// viewer acting through the app.
    ///
    /// It is a toggle. YouTube's button reports `aria-pressed`, so unlike
    /// Netflix's rating — which had to be sniffed off an icon name — the state
    /// after the press is a real answer rather than an assumption.
    nonisolated static let likeSource: String = #"""
    return (async function () {
        'use strict';
    \#(sleepSource)
        try {
            var button = document.querySelector(
                'like-button-view-model button, #segmented-like-button button'
            );
            if (!button) { return JSON.stringify({ ok: false, reason: 'no like button' }); }
            button.click();
            await sleep(600);
            var after = document.querySelector(
                'like-button-view-model button, #segmented-like-button button'
            );
            return JSON.stringify({
                ok: true,
                isLiked: !!after && after.getAttribute('aria-pressed') === 'true',
                likes: after ? (after.getAttribute('aria-label') || '') : ''
            });
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    /// Presses YouTube's own subscribe control.
    ///
    /// **Unsubscribing is not a press.** YouTube opens a confirmation dialog
    /// for it, so this only ever subscribes — an unsubscribe is left to
    /// YouTube's own flow rather than the app clicking through a confirmation
    /// on the viewer's behalf, which is exactly the kind of thing a wrapper
    /// should not do silently.
    nonisolated static let subscribeSource: String = #"""
    return (async function () {
        'use strict';
    \#(sleepSource)
        function control() {
            return document.querySelector(
                '#subscribe-button button, ytd-subscribe-button-renderer button'
            );
        }
        function subscribed(button) {
            if (!button) { return false; }
            if (button.getAttribute('aria-pressed') === 'true') { return true; }
            var label = (button.textContent || '').trim();
            return label.length > 0 && label.indexOf('구독') !== 0;
        }
        try {
            var button = control();
            if (!button) { return JSON.stringify({ ok: false, reason: 'no subscribe button' }); }
            if (subscribed(button)) {
                return JSON.stringify({
                    ok: false, reason: 'already subscribed', isSubscribed: true
                });
            }
            button.click();
            await sleep(800);
            return JSON.stringify({ ok: true, isSubscribed: subscribed(control()) });
        } catch (e) {
            return JSON.stringify({ ok: false, reason: String(e) });
        }
    })();
    """#

    struct ActionResult: Sendable {
        var ok: Bool
        var isLiked: Bool?
        var isSubscribed: Bool?
        var likes: String?
        var reason: String
    }

    static func decodeAction(json: String) -> ActionResult? {
        struct Raw: Decodable {
            let ok: Bool
            let isLiked: Bool?
            let isSubscribed: Bool?
            let likes: String?
            let reason: String?
        }
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }
        return ActionResult(
            ok: raw.ok,
            isLiked: raw.isLiked,
            isSubscribed: raw.isSubscribed,
            likes: raw.likes,
            reason: raw.reason ?? ""
        )
    }

    static func decode(json: String) -> Detail? {
        struct RawChapter: Decodable {
            let id: String
            let title: String
            let timestamp: String
            let startSeconds: Double
            let still: String?
        }
        struct Raw: Decodable {
            let ok: Bool
            let videoID: String?
            let title: String?
            let channel: String?
            let channelHref: String?
            let channelAvatar: String?
            let subscribers: String?
            let views: String?
            let published: String?
            let description: String?
            let likes: String?
            let isLiked: Bool?
            let isSubscribed: Bool?
            let chapters: [RawChapter]?
            let comments: [RawComment]?
            let commentHeader: String?
            let commentsLoaded: Bool?
        }

        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data),
              raw.ok else { return nil }

        return Detail(
            videoID: raw.videoID ?? "",
            title: raw.title ?? "",
            channel: raw.channel ?? "",
            channelHref: raw.channelHref ?? "",
            channelAvatar: raw.channelAvatar.flatMap(URL.init(string:)),
            subscribers: raw.subscribers ?? "",
            views: raw.views ?? "",
            published: raw.published ?? "",
            description: raw.description ?? "",
            likes: raw.likes ?? "",
            isLiked: raw.isLiked ?? false,
            isSubscribed: raw.isSubscribed ?? false,
            chapters: (raw.chapters ?? []).map {
                Chapter(
                    id: $0.id,
                    title: $0.title,
                    timestamp: $0.timestamp,
                    startSeconds: $0.startSeconds,
                    still: $0.still.flatMap(URL.init(string:))
                )
            },
            related: decodeRelated(json: json),
            comments: (raw.comments ?? []).map(\.decoded),
            commentHeader: raw.commentHeader ?? "",
            commentsLoaded: raw.commentsLoaded ?? false
        )
    }

    /// The related list rides back on the same read and decodes with the feed's
    /// own tile decoder, so a tile beside the video is the same value as a tile
    /// in the grid.
    private static func decodeRelated(json: String) -> [YouTubeCatalogReader.Tile] {
        struct Raw: Decodable { let related: [Tile]? }
        struct Tile: Decodable {
            let videoID: String
            let title: String
            let artwork: String?
            let channel: String?
            let channelHref: String?
            let avatar: String?
            let metadata: String?
            let duration: String?
            let kind: String?
            let progress: Double?
            let scopedID: String?
        }
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return [] }
        return (raw.related ?? []).map {
            YouTubeCatalogReader.Tile(
                videoID: $0.videoID,
                title: $0.title,
                artwork: $0.artwork.flatMap(URL.init(string:)),
                channel: $0.channel ?? "",
                channelHref: $0.channelHref ?? "",
                avatar: $0.avatar.flatMap(URL.init(string:)),
                metadata: $0.metadata ?? "",
                duration: $0.duration ?? "",
                kind: YouTubeCatalogReader.TileKind(rawValue: $0.kind ?? "video") ?? .video,
                progress: $0.progress,
                scopedID: $0.scopedID ?? ""
            )
        }
    }

    struct MoreComments: Sendable {
        var comments: [Comment]
        var header: String
        var grew: Bool
    }

    static func decodeMoreComments(json: String) -> MoreComments? {
        struct Raw: Decodable {
            let ok: Bool
            let comments: [RawComment]?
            let commentHeader: String?
            let grew: Bool?
        }
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data),
              raw.ok else { return nil }

        return MoreComments(
            comments: (raw.comments ?? []).map(\.decoded),
            header: raw.commentHeader ?? "",
            grew: raw.grew ?? false
        )
    }
}

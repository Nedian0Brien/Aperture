import WebKit

/// Reads the feed out of the page YouTube has already rendered, so the app can
/// draw the grid itself.
///
/// **This reads the DOM, not `ytInitialData`, and that is a decision with a
/// measurement behind it.** The JSON global is the more inviting source — every
/// field is there, parsing is deterministic, no lazy render to wait on — but it
/// is frozen at page load. Measured on the home feed: scrolling to the bottom
/// six times took the DOM from 123 tiles to 267 while `ytInitialData` stayed at
/// 112 lockups and 2,090,060 bytes, unchanged to the byte. Continuation appends
/// to the DOM only, and the component does not hand its data object back
/// either — `element.data` is a symbol.
///
/// Reading both would mean two field mappings for the same tile, which is the
/// stale-in-one-place failure `AGENTS.md` calls the longest-hiding one here. So
/// there is one mapping, it is the DOM's, and the JSON is used as a test
/// fixture instead.
///
/// The class names are the other half of why this works. YouTube's are not
/// hashed — `ytLockupViewModelHost`, `ytLockupMetadataViewModelTitle`,
/// `ytContentMetadataViewModelMetadataRow` — which is a better starting
/// position than Netflix's hashed row titles ever gave.
enum YouTubeCatalogReader {
    nonisolated static let defaultsKey = "youtube.nativeGrid"

    /// Where the sweep posts its partial harvests. See `apPost` in `source`.
    nonisolated static let feedChannel = "apYouTubeFeed"

    enum TileKind: String, Sendable, Codable {
        case video
        case short
        /// A mix or playlist shelf. It carries a *playlist* id rather than a
        /// video id and opening it is a different navigation, so it is a kind
        /// rather than a flag.
        case playlist

        /// Shorts are portrait; everything else is 16:9. Measured 720×1280 on a
        /// Shorts player against 720×404 landscape feed artwork.
        var aspectRatio: Double {
            switch self {
            case .short: return 9.0 / 16.0
            case .video, .playlist: return 16.0 / 9.0
            }
        }
    }

    struct Tile: Identifiable, Sendable, Hashable, Codable {
        /// YouTube's video id — the id `/watch?v=` and `/shorts/` take.
        let videoID: String
        let title: String
        let artwork: URL?
        let channel: String
        /// `/@handle`, when the tile carried one.
        let channelHref: String
        let avatar: URL?
        /// YouTube's own second metadata row, already formatted: measured
        /// "조회수 5.1천회 • 1시간 전". Shown as it came, because reformatting
        /// it would mean re-deriving a number YouTube has already localised.
        let metadata: String
        /// The duration badge, measured "14:44". Empty on a live stream.
        let duration: String
        let kind: TileKind
        /// The playlist this tile sits in, when YouTube gave one — a mix, a
        /// channel's uploads, a real playlist.
        ///
        /// **Dropping this is what made a mix play one video.** A mix tile's
        /// link is `/watch?v=<first video>&list=<mix>`, and opening it with the
        /// video id alone plays that video on its own with no queue behind it —
        /// which is not what the tile was offering.
        var playlistID: String = ""
        /// How far in YouTube says this viewer got, 0…1. Nil where it drew no
        /// bar, which is what the home and subscriptions feeds draw for
        /// everything — measured 0 of 22 and 0 of 100. Only the history and
        /// playlist routes carry one.
        var progress: Double?
        /// A tile can appear on more than one shelf, so identity is scoped or
        /// `ForEach` collides. Measured on one home read: 267 tiles, 256
        /// distinct ids.
        var scopedID: String = ""
        var id: String { scopedID.isEmpty ? videoID : scopedID }
    }

    struct Section: Identifiable, Sendable, Codable {
        let id: String
        /// A shelf's own heading — "Shorts", "최신 YouTube 게시물". Empty for
        /// the main grid, which YouTube gives no heading at all.
        let title: String
        var tiles: [Tile]
        var isShorts: Bool { tiles.first?.kind == .short }
    }

    /// A channel's own header, when the route showing is a channel.
    ///
    /// The tiles need nothing new — measured 69 lockups on a channel page, the
    /// same markup the home feed serves — so a channel is the feed reader's
    /// ordinary output with this on top of it.
    struct ChannelHeader: Sendable, Codable, Equatable {
        let name: String
        /// `@handle`.
        let handle: String
        /// "구독자 8.66만명 • 동영상 4천개", as YouTube joined it.
        let facts: String
        let avatar: URL?
        let banner: URL?
        let isSubscribed: Bool

        var isUsable: Bool { name.isEmpty == false }
    }

    struct Feed: Sendable, Codable {
        let path: String
        var sections: [Section]
        /// Present only on a channel route.
        var channel: ChannelHeader?
        /// What the reader found, so a feed that comes back thin says which
        /// markup answered rather than leaving it to a screenshot.
        var markup: String = ""
        var sweptTiles: Int = 0
        /// `document.visibilityState` at the moment of the read.
        ///
        /// **This is the first thing to look at when a feed comes back with
        /// three tiles.** YouTube mounts nothing into a hidden document — the
        /// grid's `#contents` held 3 children against a `ytInitialData` full of
        /// them, and `scrollHeight` never grew past one viewport, so the sweep
        /// scrolled a page that could not page. Measured twice, both times
        /// costing a wrong conclusion before it was noticed.
        ///
        /// A `WKWebView` in the hierarchy but covered by native UI still counts
        /// as visible; one whose window is not foregrounded does not. Reported
        /// rather than assumed, because the two look identical from Swift.
        var visibility: String = ""

        var isUsable: Bool { sections.contains { $0.tiles.isEmpty == false } }
        var tileCount: Int { sections.reduce(0) { $0 + $1.tiles.count } }
        /// A read taken against a page YouTube had suspended. The catalogue
        /// should be retried rather than believed.
        var wasHidden: Bool { visibility == "hidden" }

        /// What YouTube says about who is watching.
        ///
        /// **A signed-out feed is not an empty one and not a failed read.**
        /// Without this the surface sat on "피드를 읽는 중" forever with no way
        /// to sign in, because nothing on screen knew the difference. Measured:
        /// `ytcfg.get('LOGGED_IN')` answered `true` on a signed-in page, and
        /// `ytInitialData.topbar` carries a sign-in button when it does not.
        ///
        /// 1 signed out, 0 signed in, -1 the page did not say.
        var signedOutFlag = -1

        var isSignedIn: Bool { signedOutFlag == 0 }

        /// **An empty feed the page cannot explain is treated as signed out.**
        /// The alternative was a dead end: a signed-out home has no tiles, so
        /// an unexplained empty feed and a signed-out one look identical, and
        /// guessing "signed in" left no way to reach the credential flow.
        /// Guessing the other way costs a sheet someone dismisses.
        var isSignedOut: Bool {
            if signedOutFlag == 1 { return true }
            // An empty feed only means "signed out" if the page was rendering
            // at all. A read taken against a hidden document is empty for a
            // reason that has nothing to do with the account, and treating it
            // as signed out put a sign-in wall over a signed-in session.
            return signedOutFlag == -1 && isUsable == false && wasHidden == false
        }
    }

    /// The tile-reading half, shared by the first read and by paging the feed
    /// so a tile means the same thing whichever brought it in.
    ///
    /// Every hook below was run against the live page rather than guessed.
    /// Measured on one signed-in home feed, 267 tiles:
    ///
    /// | Field | Hook | Found |
    /// |---|---|---|
    /// | id | `content-id-<id>` in the host's class | 267/267 |
    /// | title | `a.ytLockupMetadataViewModelTitle` | 267/267 |
    /// | duration | `yt-thumbnail-badge-view-model` | 267/267 |
    /// | metadata | `div.ytContentMetadataViewModelMetadataRow` | 261/267 |
    /// | channel | `a.ytAttributedStringLink` in the metadata | 260/267 |
    /// | artwork | `a.ytLockupViewModelContentImage img` | **78/267** |
    /// | avatar | `div.ytLockupMetadataViewModelAvatar img` | **59/267** |
    ///
    /// The two low numbers are the load-bearing ones and they are not missing
    /// fields — **only the images are lazy.** Text arrives for every tile at
    /// once; `src` is filled as a tile nears the viewport. That is why the
    /// sweep exists, and it is a different failure from Netflix's: there the
    /// rows themselves did not exist until scrolled to, here they do and only
    /// their artwork is late.
    ///
    /// The other surprise is `content-id-`. It is **not always a video id**: a
    /// mix shelf puts a 13-character playlist id there, measured on 6 of those
    /// 267 tiles, each with `ytLockupViewModelCollectionStack2` on the host and
    /// a `list=` in its link. Trusting it blind sends one tile in forty-five to
    /// the wrong place, which is the same class of bug that got Netflix's row
    /// scrolling switched off.
    nonisolated static let tileReaderSource: String = #"""
        var LOCKUP = 'div.ytLockupViewModelHost';
        var SHORTS_LOCKUP = 'ytm-shorts-lockup-view-model-v2, ytm-shorts-lockup-view-model';
        var PLAYLIST_ROW = 'ytd-playlist-video-renderer';

        function apText(el) {
            try { return (el.textContent || '').replace(/\s+/g, ' ').trim(); } catch (e) { return ''; }
        }

        function apAttr(el, name) {
            try { return el.getAttribute(name); } catch (e) { return null; }
        }

        function apImage(el) {
            try {
                if (!el) { return null; }
                var src = el.currentSrc || apAttr(el, 'src') || '';
                /* A placeholder before the lazy load lands. Reporting it as
                   artwork would put a data URI where a thumbnail goes. */
                if (!src || src.indexOf('data:') === 0) { return null; }
                return src;
            } catch (e) { return null; }
        }

        /* Eleven characters of [A-Za-z0-9_-]. Everything else is a playlist. */
        function apIsVideoID(id) {
            return !!id && /^[A-Za-z0-9_-]{11}$/.test(id);
        }

        function apHrefID(href) {
            try {
                var watch = (href || '').match(/[?&]v=([A-Za-z0-9_-]{11})/);
                if (watch) { return watch[1]; }
                var short = (href || '').match(/\/shorts\/([A-Za-z0-9_-]{11})/);
                if (short) { return short[1]; }
            } catch (e) {}
            return '';
        }

        /* YouTube draws watched position as a bar inside the thumbnail overlay.
           In `ytInitialData` it is stated two ways depending on the route —
           `thumbnailOverlayProgressBarViewModel.startPercent` on the history
           feed, `thumbnailOverlayResumePlaybackRenderer.percentDurationWatched`
           on a playlist — both 0–100 integers. In the DOM both render as a
           sized element, so the width is what is read. */
        function apProgress(host) {
            try {
                var bar = host.querySelector(
                    '[class*="ThumbnailOverlayProgressBar"], #progress, .ytThumbnailOverlayProgressBarHostWatchedProgressBarSegment'
                );
                if (!bar) { return null; }
                var inline = (apAttr(bar, 'style') || '').match(/width:\s*([\d.]+)%/);
                if (inline) {
                    return Math.max(0, Math.min(1, parseFloat(inline[1]) / 100));
                }
                var track = bar.parentElement;
                if (!track) { return null; }
                var done = parseFloat(getComputedStyle(bar).width);
                var whole = parseFloat(getComputedStyle(track).width);
                if (isNaN(done) || !(whole > 0)) { return null; }
                return Math.max(0, Math.min(1, done / whole));
            } catch (e) {}
            return null;
        }

        /* The feed's ordinary tile. */
        function apReadLockup(host) {
            try {
                var cls = String(apAttr(host, 'class') || '');
                var declared = (cls.match(/content-id-([A-Za-z0-9_-]+)/) || [])[1] || '';
                var link = host.querySelector('a.ytLockupMetadataViewModelTitle')
                    || host.querySelector('a.ytLockupViewModelContentImage');
                var href = link ? (apAttr(link, 'href') || '') : '';
                var fromHref = apHrefID(href);

                /* A mix shelf: the class carries a playlist id and the link
                   carries `list=`. It is kept, because YouTube shows it, but it
                   is marked so opening one is a playlist navigation rather than
                   a video that does not exist. */
                var isPlaylist = href.indexOf('list=') >= 0
                    && (!apIsVideoID(declared) || declared !== fromHref);

                var id = apIsVideoID(declared) ? declared : fromHref;
                if (!id) { return null; }

                var rows = host.querySelectorAll('div.ytContentMetadataViewModelMetadataRow');
                var meta = [];
                for (var i = 0; i < rows.length; i++) {
                    var t = apText(rows[i]);
                    if (t) { meta.push(t); }
                }
                var channelLink = host.querySelector(
                    'div.ytLockupMetadataViewModelMetadata a.ytAttributedStringLink'
                );
                /* The first row is the channel and the second is the counts —
                   measured ["모험러의 어드벤처", "조회수 5.1천회 • 1시간 전"].
                   Where there is only one row it is the counts, because a shelf
                   inside a channel page has no byline to repeat. */
                var channel = channelLink ? apText(channelLink) : (meta.length > 1 ? meta[0] : '');
                var counts = meta.length > 1 ? meta[meta.length - 1] : (meta[0] || '');

                return {
                    videoID: id,
                    title: link ? (apAttr(link, 'title') || apText(link)) : '',
                    artwork: apImage(host.querySelector('a.ytLockupViewModelContentImage img')),
                    channel: channel,
                    channelHref: channelLink ? ((apAttr(channelLink, 'href') || '').split('?')[0]) : '',
                    avatar: apImage(host.querySelector('div.ytLockupMetadataViewModelAvatar img')),
                    metadata: counts,
                    duration: apText(host.querySelector('yt-thumbnail-badge-view-model')),
                    kind: isPlaylist ? 'playlist' : 'video',
                    /* Carried whether or not the tile is a mix: an ordinary
                       tile inside a playlist page also has one, and opening it
                       should keep the queue it was sitting in. */
                    playlistID: (href.match(/[?&]list=([A-Za-z0-9_-]+)/) || [])[1] || '',
                    progress: apProgress(host)
                };
            } catch (e) { return null; }
        }

        /* A Short. Its own element, its own link shape, and no duration badge —
           measured on a home shelf: `ytm-shorts-lockup-view-model-v2` with
           class `shortsLockupViewModelHost`, a `/shorts/<id>` anchor, and the
           view count where a landscape tile puts its metadata row. */
        function apReadShort(host) {
            try {
                var link = host.querySelector('a[href^="/shorts/"]');
                if (!link) { return null; }
                var id = apHrefID(apAttr(link, 'href') || '');
                if (!id) { return null; }
                var title = apAttr(link, 'title') || '';
                if (!title) {
                    var heading = host.querySelector('h3, [class*="OverlayMetadata"] span');
                    title = heading ? apText(heading) : '';
                }
                /* The whole card reads "<제목>조회수 329만회" with no separator,
                   so the count is taken by removing the title rather than by
                   splitting on something YouTube does not write. */
                var whole = apText(host);
                var counts = title && whole.indexOf(title) === 0
                    ? whole.slice(title.length).trim()
                    : '';
                return {
                    videoID: id,
                    title: title,
                    artwork: apImage(host.querySelector('img')),
                    channel: '',
                    channelHref: '',
                    avatar: null,
                    metadata: counts,
                    duration: '',
                    kind: 'short',
                    progress: apProgress(host)
                };
            } catch (e) { return null; }
        }

        /* Watch Later, and every other real playlist, is still the old Polymer
           renderer — measured 100 of `ytd-playlist-video-renderer` where the
           same account's home feed had none. Nothing about it resembles a
           lockup: `#video-title` rather than a hashless view-model class, an
           `#index` column, and `thumbnailOverlayResumePlaybackRenderer` for the
           bar. It is also the one route that was not virtualised — all 100 rows
           were in the DOM at once. */
        function apReadPlaylistRow(host) {
            try {
                var link = host.querySelector('a#video-title');
                if (!link) { return null; }
                var id = apHrefID(apAttr(link, 'href') || '');
                if (!id) { return null; }
                var channel = host.querySelector('ytd-channel-name a, #channel-name a');
                var badge = host.querySelector(
                    'ytd-thumbnail-overlay-time-status-renderer, #time-status'
                );
                return {
                    videoID: id,
                    title: apAttr(link, 'title') || apText(link),
                    artwork: apImage(host.querySelector('ytd-thumbnail img')),
                    channel: channel ? apText(channel) : '',
                    channelHref: channel ? ((apAttr(channel, 'href') || '').split('?')[0]) : '',
                    avatar: null,
                    metadata: '',
                    duration: badge ? apText(badge) : '',
                    kind: 'video',
                    progress: apProgress(host)
                };
            } catch (e) { return null; }
        }
    """#

    /// A `callAsyncJavaScript` function body — an explicit `return`, not a
    /// script's completion value.
    ///
    /// The sweep is why this is async, and what it is for is **artwork**.
    /// YouTube renders every tile's text up front and fills `src` as a tile
    /// approaches the viewport; a read taken without scrolling came back with
    /// 78 thumbnails against 267 titles. Stepping also pages the feed, which is
    /// the only way past the first screenful: continuation lands in the DOM and
    /// nowhere else.
    ///
    /// **Tiles are harvested during the sweep, not after it.** Sweeping first
    /// and reading afterwards is the obvious shape and it does not work:
    /// YouTube unloads the artwork of tiles that have left the viewport, so a
    /// read taken back at the top sees only the images near the top.
    /// Harvesting at each step catches each tile while its images are still
    /// loaded, and a tile already held is upgraded rather than replaced, so
    /// whichever pass saw its artwork is the one that counts.
    ///
    /// Both halves of that were measured with the shipped script against a live
    /// home feed, and the second half — `apSweep`'s stopping condition — is
    /// where the tiles actually came from. See the table there.
    nonisolated static let source: String = #"""
    return (async function () {
        'use strict';

        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

    \#(tileReaderSource)

        /* A channel's header. Measured on `/@kradventurer`: the name in the
           page header, the handle and counts joined into one metadata line
           reading "@kradventurer•구독자 8.66만명•동영상 4천개", an avatar, a
           banner, and YouTube's own subscribe button. Nothing here is a
           renderer tag — the header is plain divs — so it is read by role
           rather than by element name. */
        function apReadChannelHeader() {
            try {
                if (location.pathname.indexOf('/@') !== 0
                    && location.pathname.indexOf('/channel/') !== 0) { return null; }
                var name = document.querySelector(
                    'yt-dynamic-text-view-model h1, #page-header h1, ytd-channel-name #text'
                );
                if (!name) { return null; }
                var meta = document.querySelector('yt-content-metadata-view-model');
                var metaText = meta ? apText(meta) : '';
                /* YouTube leads the line with the handle and separates with
                   bullets. The handle is pulled out so the header can show it
                   on its own row rather than repeating it in the facts. */
                var handle = (metaText.match(/@[\w.-]+/) || [])[0] || '';
                var facts = metaText;
                if (handle) {
                    facts = facts.replace(handle, '').replace(/^\s*[•·]\s*/, '').trim();
                }
                var avatar = document.querySelector(
                    '#page-header yt-avatar-shape img, #avatar img, .yt-spec-avatar-shape img'
                );
                var banner = document.querySelector(
                    'yt-image-banner-view-model img, #banner img'
                );
                var subscribe = document.querySelector(
                    '#subscribe-button button, ytd-subscribe-button-renderer button'
                );
                var subscribed = false;
                if (subscribe) {
                    var pressed = apAttr(subscribe, 'aria-pressed');
                    var label = apText(subscribe);
                    subscribed = pressed === 'true'
                        || (label.length > 0 && label.indexOf('구독') !== 0);
                }
                return {
                    name: apText(name),
                    handle: handle,
                    facts: facts,
                    avatar: apImage(avatar),
                    banner: apImage(banner),
                    isSubscribed: subscribed
                };
            } catch (e) { return null; }
        }

        function apCountTiles() {
            try {
                return document.querySelectorAll(LOCKUP).length
                    + document.querySelectorAll(SHORTS_LOCKUP).length
                    + document.querySelectorAll(PLAYLIST_ROW).length;
            } catch (e) { return 0; }
        }

        /* YouTube mounts nothing at all in a hidden tab — measured
           `#contents.children.length === 0` with a 930px scrollHeight while
           `ytInitialData` held a full feed. A web view that is behind native UI
           is not hidden in that sense, but a read can still arrive before the
           first tile, so this waits for one rather than sweeping an empty page. */
        async function apAwaitFirstTile(maxMs) {
            var waited = 0;
            while (waited < maxMs) {
                if (apCountTiles() > 0) { return true; }
                await sleep(250);
                waited += 250;
            }
            return apCountTiles() > 0;
        }

        /* One tile store for the whole read, filled as the page is stepped.
           `order` keeps first-seen position so the grid comes out in YouTube's
           order rather than in whatever order the passes happened to run. */
        function apStore() {
            return { sections: {}, order: [], tiles: {} };
        }

        /* A tile seen again is *upgraded*, never replaced. Only the fields that
           arrive late are filled in, because a later pass can see a tile
           half-recycled — YouTube swaps a card's contents while reusing its
           element — and overwriting a good title with an empty one is how a
           grid ends up with blank rows nothing explains. */
        function apPush(store, tile, sectionID, sectionTitle) {
            if (!tile || !tile.videoID) { return; }
            var key = sectionID + ':' + tile.videoID;
            tile.scopedID = key;

            if (!store.sections[sectionID]) {
                store.sections[sectionID] = { id: sectionID, title: sectionTitle || '', tiles: [] };
                store.order.push(sectionID);
            }
            if (sectionTitle && !store.sections[sectionID].title) {
                store.sections[sectionID].title = sectionTitle;
            }

            var held = store.tiles[key];
            if (!held) {
                store.tiles[key] = tile;
                store.sections[sectionID].tiles.push(tile);
                return;
            }
            if (!held.artwork && tile.artwork) { held.artwork = tile.artwork; }
            if (!held.avatar && tile.avatar) { held.avatar = tile.avatar; }
            if (!held.title && tile.title) { held.title = tile.title; }
            if (!held.channel && tile.channel) { held.channel = tile.channel; }
            if (!held.channelHref && tile.channelHref) { held.channelHref = tile.channelHref; }
            if (!held.metadata && tile.metadata) { held.metadata = tile.metadata; }
            if (!held.duration && tile.duration) { held.duration = tile.duration; }
            if (held.progress === null && tile.progress !== null) { held.progress = tile.progress; }
        }

        /* Reads every tile currently mounted. Called at each sweep step, so a
           tile is read while its images are still loaded. */
        function apHarvest(store) {
            try {
                var shelves = document.querySelectorAll('ytd-rich-shelf-renderer');
                for (var s = 0; s < shelves.length; s++) {
                    var shelf = shelves[s];
                    var heading = shelf.querySelector('#title, h2, span#title');
                    var shelfTitle = heading ? apText(heading) : '';
                    /* Position is the only stable handle a shelf has, exactly
                       as it is for one of Netflix's legacy rows. */
                    var shelfID = 'shelf-' + s;
                    var shorts = shelf.querySelectorAll(SHORTS_LOCKUP);
                    for (var i = 0; i < shorts.length; i++) {
                        apPush(store, apReadShort(shorts[i]), shelfID, shelfTitle);
                    }
                    var shelfLockups = shelf.querySelectorAll(LOCKUP);
                    for (var j = 0; j < shelfLockups.length; j++) {
                        apPush(store, apReadLockup(shelfLockups[j]), shelfID, shelfTitle);
                    }
                }

                var lockups = document.querySelectorAll(LOCKUP);
                for (var k = 0; k < lockups.length; k++) {
                    if (lockups[k].closest('ytd-rich-shelf-renderer')) { continue; }
                    apPush(store, apReadLockup(lockups[k]), 'main', '');
                }

                var rows = document.querySelectorAll(PLAYLIST_ROW);
                for (var m = 0; m < rows.length; m++) {
                    apPush(store, apReadPlaylistRow(rows[m]), 'main', '');
                }

                var loose = document.querySelectorAll(SHORTS_LOCKUP);
                for (var n = 0; n < loose.length; n++) {
                    if (loose[n].closest('ytd-rich-shelf-renderer')) { continue; }
                    apPush(store, apReadShort(loose[n]), 'main', '');
                }
            } catch (e) { /* fail open — whatever was read so far still counts */ }
        }

        /* Who YouTube says is watching. 1 signed out, 0 signed in, -1 the
           page did not say. See `Feed.signedOutFlag`. */
        function apSignedOut() {
            try {
                if (window.ytcfg && typeof window.ytcfg.get === 'function') {
                    var flag = window.ytcfg.get('LOGGED_IN');
                    if (flag === false) { return 1; }
                    if (flag === true) { return 0; }
                }
            } catch (e) {}
            try {
                if (document.querySelector(
                    'a[href*="accounts.google.com/ServiceLogin"], a[href*="/signin?"]'
                )) { return 1; }
            } catch (e) {}
            try {
                if (document.querySelector('#avatar-btn')) { return 0; }
            } catch (e) {}
            return -1;
        }

        /* The read's payload, built from the store as it stands.

           Shared by the streaming posts and by the final return so the grid
           never has to understand two shapes. */
        function apPayload(store, swept, markup, signedOut, done) {
            var sections = [];
            for (var s = 0; s < store.order.length; s++) {
                var section = store.sections[store.order[s]];
                if (section && section.tiles.length) { sections.push(section); }
            }
            return {
                path: location.pathname,
                sections: sections,
                channel: apReadChannelHeader(),
                markup: markup,
                sweptTiles: swept,
                visibility: document.visibilityState || '',
                signedOut: signedOut,
                done: !!done
            };
        }

        /* **Each sweep step reports what it has.**

           The sweep takes about ten seconds to reach the bottom of a feed, and
           waiting for all of it before drawing anything is ten seconds of
           spinner over tiles that were ready in one. So every step that found
           something new posts the store as it stands and the grid grows under
           the viewer. The final return still happens — it is what decides
           "unreadable" — but nobody waits for it to see the feed. */
        function apPost(store, swept, markup, signedOut) {
            try {
                window.webkit.messageHandlers.apYouTubeFeed.postMessage(
                    JSON.stringify(apPayload(store, swept, markup, signedOut, false))
                );
            } catch (e) { /* fail open: the final return still carries everything */ }
        }

        function apMarkup() {
            try {
                if (document.querySelectorAll(PLAYLIST_ROW).length > 0) { return 'playlist'; }
                if (document.querySelectorAll(LOCKUP).length > 0) { return 'lockup'; }
                if (document.querySelectorAll(SHORTS_LOCKUP).length > 0) { return 'shorts'; }
            } catch (e) {}
            return 'none';
        }

        function apAtBottom() {
            try {
                return window.scrollY + window.innerHeight
                    >= document.documentElement.scrollHeight - 4;
            } catch (e) { return true; }
        }

        /* Down a viewport at a time, harvesting at every step.

           **Stopping when the tile count plateaus is not enough, and that is a
           measured mistake rather than a hypothetical one.** A home feed had
           mounted all 21 of its tiles before the sweep began, so the count went
           quiet on the second step and the loop exited having covered 2,500px
           of a 5,472px page — leaving everything below unvisited, unloaded, and
           unpaged. Reaching the bottom is a separate condition from the page
           having stopped producing, and both have to hold.

           The same feed, same account, before and after adding `wasAtBottom`:

           |  | plateau only | plateau **and** bottom |
           |---|---|---|
           | tiles | 31 | **105** |
           | titles | 31/31 | 105/105 |
           | thumbnails | 19/31 | **84/105** |
           | durations | 21/21 | 95/95 |

           The thumbnails that are still missing are the last screenful, whose
           images were still arriving when the sweep ended. A tile without
           artwork still has its title and still opens, so this is a placeholder
           rather than a gap — which is why the sweep is not made to chase the
           last few.

           Two quiet rounds rather than one, because YouTube's continuation lags
           the scroll and stopping at the first no-change round loses whatever
           was still arriving. Bounded, so a feed that always claims more cannot
           spin here. */
        async function apSweep(store, maxSteps) {
            var startY = window.scrollY;
            var seen = apCountTiles();
            var quiet = 0;
            var posted = 0;
            apHarvest(store);
            apPost(store, seen, apMarkup(), apSignedOut());
            try {
                for (var i = 0; i < maxSteps; i++) {
                    var wasAtBottom = apAtBottom();
                    window.scrollTo(0, window.scrollY + window.innerHeight * 0.9);
                    await sleep(600);
                    apHarvest(store);
                    /* Only when it grew. Posting an unchanged store every step
                       would redraw the grid for nothing. */
                    var held = 0;
                    for (var key in store.tiles) { held++; }
                    if (held > posted) {
                        posted = held;
                        apPost(store, apCountTiles(), apMarkup(), apSignedOut());
                    }
                    var now = apCountTiles();
                    if (now > seen) {
                        seen = now;
                        quiet = 0;
                    } else if (++quiet >= 2 && wasAtBottom) {
                        /* Quiet *and* there was nothing further to scroll to.
                           Either alone stops the sweep short. */
                        break;
                    }
                }
            } catch (e) { /* fail open — whatever rendered so far still counts */ }
            try {
                /* Back where the viewer left it. The native grid is drawn from
                   the store, so nothing depends on the page's final position —
                   but leaving it deep in a feed makes the next sweep start
                   from there. */
                window.scrollTo(0, startY);
                await sleep(200);
                apHarvest(store);
            } catch (e) {}
            return seen;
        }

        try {
            /* **Signed out is answered before anything is swept.** A
               signed-out home has no tiles, so the sweep used to scroll an
               empty page sixteen times — about fifteen seconds — before the
               app could say "sign in". Asking first turns that into an
               immediate answer. */
            var signedOut = apSignedOut();
            if (signedOut === 1) {
                return JSON.stringify({
                    path: location.pathname,
                    sections: [],
                    channel: null,
                    markup: 'signed-out',
                    sweptTiles: 0,
                    visibility: document.visibilityState || '',
                    signedOut: 1
                });
            }

            /* **Two passes, and this is the one the viewer waits on.**
               `withSweep` false harvests whatever is already mounted and
               returns — about a second — so the grid draws immediately. The
               sweep then runs as a second call and replaces it.

               The measurement this rests on: YouTube renders every tile's text
               up front and fills images lazily. So the fast pass has real
               titles, channels and durations for the first screenful; what the
               sweep adds is artwork and everything below the fold. Waiting ten
               seconds to show text that was ready in one is the wrong trade. */
            await apAwaitFirstTile(withSweep ? 8000 : 3000);
            var store = apStore();
            var swept;
            if (withSweep) {
                swept = await apSweep(store, 16);
            } else {
                apHarvest(store);
                swept = apCountTiles();
            }

            var out = {
                path: location.pathname,
                sections: [],
                channel: apReadChannelHeader(),
                markup: '',
                sweptTiles: swept,
                /* Reported so a three-tile feed says whether YouTube was
                   rendering at all. See `Feed.visibility`. */
                visibility: document.visibilityState || '',
                /* Who YouTube thinks is watching. A signed-out feed is a real
                   answer, not an empty read — without this the surface waited
                   on a spinner with no way to sign in. */
                /* **Three signals, and the default is "unknown" rather than
                   "signed in".** The first version asked `ytcfg` alone and
                   returned `false` when it could not answer — so a page that
                   had not published `ytcfg` yet was reported as signed in, the
                   account menu offered account settings instead of sign-in,
                   and there was no way into the credential flow at all. That
                   is the whole of the bug the device log caught.

                   `-1` means the page did not say. The Swift side treats an
                   empty feed it cannot explain as signed out, because offering
                   sign-in to someone already signed in costs a dismissed sheet
                   and offering nothing costs them the app. */
                signedOut: signedOut
            };


            /* Which markup answered, reported so a thin feed says what it found
               rather than leaving it to a screenshot.

               The three are harvested together rather than tried in turn,
               because a route can serve more than one at once — measured on
               `/feed/history`, 98 lockups mixed with 99 Shorts. So this names
               what was on the page rather than which branch ran. Watch Later is
               the one that has to be checked first: it is the old
               `playlistVideoRenderer` and carries no lockups at all. */
            out.markup = document.querySelectorAll(PLAYLIST_ROW).length > 0
                ? 'playlist'
                : (document.querySelectorAll(LOCKUP).length > 0
                    ? 'lockup'
                    : (document.querySelectorAll(SHORTS_LOCKUP).length > 0 ? 'shorts' : 'none'));
            return JSON.stringify(out);
        } catch (e) {
            return JSON.stringify({
                path: location.pathname,
                sections: [],
                markup: 'error:' + e,
                visibility: document.visibilityState || ''
            });
        }
    })();
    """#

    static func decode(json: String) -> Feed? {
        struct RawTile: Decodable {
            let videoID: String
            let title: String
            let artwork: String?
            let channel: String?
            let channelHref: String?
            let avatar: String?
            let metadata: String?
            let duration: String?
            let kind: String?
            let playlistID: String?
            let progress: Double?
            let scopedID: String?
        }
        struct RawSection: Decodable {
            let id: String
            let title: String
            let tiles: [RawTile]
        }
        struct RawChannel: Decodable {
            let name: String
            let handle: String
            let facts: String
            let avatar: String?
            let banner: String?
            let isSubscribed: Bool
        }
        struct Raw: Decodable {
            let path: String
            let sections: [RawSection]?
            let channel: RawChannel?
            let markup: String?
            let sweptTiles: Int?
            let visibility: String?
            /// 1 signed out, 0 signed in, -1 the page did not say.
            let signedOut: Int?
        }

        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }

        let sections = (raw.sections ?? []).map { section in
            Section(
                id: section.id,
                title: section.title,
                tiles: section.tiles.map { tile in
                    Tile(
                        videoID: tile.videoID,
                        title: tile.title,
                        artwork: tile.artwork.flatMap(URL.init(string:)),
                        channel: tile.channel ?? "",
                        channelHref: tile.channelHref ?? "",
                        avatar: tile.avatar.flatMap(URL.init(string:)),
                        metadata: tile.metadata ?? "",
                        duration: tile.duration ?? "",
                        kind: TileKind(rawValue: tile.kind ?? "video") ?? .video,
                        playlistID: tile.playlistID ?? "",
                        progress: tile.progress,
                        scopedID: tile.scopedID ?? ""
                    )
                }
            )
        }
        return Feed(
            path: raw.path,
            sections: sections,
            channel: raw.channel.map {
                ChannelHeader(
                    name: $0.name,
                    handle: $0.handle,
                    facts: $0.facts,
                    avatar: $0.avatar.flatMap(URL.init(string:)),
                    banner: $0.banner.flatMap(URL.init(string:)),
                    isSubscribed: $0.isSubscribed
                )
            },
            markup: raw.markup ?? "",
            sweptTiles: raw.sweptTiles ?? 0,
            visibility: raw.visibility ?? "",
            signedOutFlag: raw.signedOut ?? -1
        )
    }
}

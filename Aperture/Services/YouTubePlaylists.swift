import Foundation

/// Saving a video to a playlist, through YouTube's own control.
///
/// **The app presses YouTube's button and reads back what it became.** Nothing
/// here composes a request or knows anything about the account — the same
/// boundary the like and subscribe actions keep. A playlist is the viewer's,
/// and the site is what owns it.
///
/// Measured on a live watch page rather than guessed:
///
/// | thing | hook | note |
/// |---|---|---|
/// | open | `button[aria-label*="재생목록에 저장"]` in `ytd-watch-metadata` | text reads "저장" |
/// | dialog | `ytd-popup-container tp-yt-iron-dropdown` | not a `paper-dialog` |
/// | rows | `toggleable-list-item-view-model` | 184 on the account measured |
/// | title | `span.ytListItemViewModelTitle` | |
/// | privacy | `span.ytListItemViewModelSubtitle` | "비공개" and the like |
/// | state | the row's `button[aria-pressed]` | `"true"` / `"false"` |
///
/// **No checkbox, and that is the trap.** The older markup used
/// `tp-yt-paper-checkbox`, and a reader looking for one finds nothing here and
/// reports a dialog with no playlists in it. This is the same migration to Lit
/// view models that moved the feed's tiles to `lockupViewModel`.
///
/// The first row on the account measured was "Watch later", which is why
/// nothing here treats it specially: it arrives as an ordinary row and the
/// viewer picks it like any other.
enum YouTubePlaylists {
    struct Playlist: Identifiable, Sendable, Codable, Hashable {
        /// The row's position in YouTube's own list, which is how a press finds
        /// it again. Ids are not in the markup.
        let id: Int
        let title: String
        /// YouTube's own note — "비공개", "공개". Empty when it gives none.
        let privacy: String
        var isSaved: Bool
    }

    struct Menu: Sendable, Codable {
        var playlists: [Playlist] = []
        var isOpen = false
        var reason: String?
    }

    /// Opens YouTube's own save dialog and reads what is in it.
    ///
    /// Left open: the viewer is about to choose from it, and closing it here
    /// would mean re-opening — and re-reading — on every press.
    nonisolated static let readSource: String = #"""
    return (async function () {
        'use strict';
        function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }

        function rows() {
            try {
                var dropdown = document.querySelector('ytd-popup-container tp-yt-iron-dropdown');
                if (!dropdown) { return []; }
                return [].slice.call(
                    dropdown.querySelectorAll('toggleable-list-item-view-model')
                );
            } catch (e) { return []; }
        }

        function readRows() {
            var out = [];
            var found = rows();
            for (var i = 0; i < found.length; i++) {
                var button = found[i].querySelector('button');
                if (!button) { continue; }
                var title = found[i].querySelector('.ytListItemViewModelTitle');
                var privacy = found[i].querySelector('.ytListItemViewModelSubtitle');
                out.push({
                    id: i,
                    title: title ? (title.textContent || '').trim() : '',
                    privacy: privacy ? (privacy.textContent || '').trim() : '',
                    isSaved: button.getAttribute('aria-pressed') === 'true'
                });
            }
            return out;
        }

        try {
            if (rows().length === 0) {
                var open = null;
                var buttons = document.querySelectorAll('ytd-watch-metadata button');
                for (var b = 0; b < buttons.length; b++) {
                    var label = buttons[b].getAttribute('aria-label') || '';
                    if (label.indexOf('재생목록에 저장') >= 0 || label.indexOf('Save to playlist') >= 0) {
                        open = buttons[b];
                        break;
                    }
                }
                if (!open) {
                    return JSON.stringify({ playlists: [], isOpen: false, reason: 'no save control' });
                }
                open.click();
                /* Polled rather than slept: the list is usually there in a
                   couple of hundred milliseconds and waiting a flat second for
                   it is a second of the viewer's time. */
                for (var waited = 0; waited < 4000; waited += 100) {
                    if (rows().length > 0) { break; }
                    await sleep(100);
                }
            }
            var read = readRows();
            return JSON.stringify({
                playlists: read,
                isOpen: read.length > 0,
                reason: read.length > 0 ? null : 'dialog empty'
            });
        } catch (e) {
            return JSON.stringify({ playlists: [], isOpen: false, reason: String(e) });
        }
    })();
    """#

    /// Presses one row and reads the whole list back.
    ///
    /// Read back rather than flipped locally: YouTube can refuse — a playlist
    /// the account cannot write to, a sign-in that has lapsed — and a control
    /// that lies about what it did is worse than one that does nothing.
    nonisolated static func toggleSource(index: Int) -> String {
        #"""
        return (async function () {
            'use strict';
            function sleep(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
            try {
                var dropdown = document.querySelector('ytd-popup-container tp-yt-iron-dropdown');
                if (!dropdown) { return JSON.stringify({ playlists: [], isOpen: false, reason: 'closed' }); }
                var found = dropdown.querySelectorAll('toggleable-list-item-view-model');
                var row = found[\#(index)];
                if (!row) { return JSON.stringify({ playlists: [], isOpen: true, reason: 'no such row' }); }
                var button = row.querySelector('button');
                if (!button) { return JSON.stringify({ playlists: [], isOpen: true, reason: 'no control' }); }
                var before = button.getAttribute('aria-pressed');
                button.click();
                for (var waited = 0; waited < 4000; waited += 100) {
                    if (button.getAttribute('aria-pressed') !== before) { break; }
                    await sleep(100);
                }
                var out = [];
                for (var i = 0; i < found.length; i++) {
                    var b = found[i].querySelector('button');
                    if (!b) { continue; }
                    var title = found[i].querySelector('.ytListItemViewModelTitle');
                    var privacy = found[i].querySelector('.ytListItemViewModelSubtitle');
                    out.push({
                        id: i,
                        title: title ? (title.textContent || '').trim() : '',
                        privacy: privacy ? (privacy.textContent || '').trim() : '',
                        isSaved: b.getAttribute('aria-pressed') === 'true'
                    });
                }
                return JSON.stringify({ playlists: out, isOpen: true, reason: null });
            } catch (e) {
                return JSON.stringify({ playlists: [], isOpen: false, reason: String(e) });
            }
        })();
        """#
    }

    /// Shuts YouTube's dialog. Escape rather than a close button: the dropdown
    /// measured had no button of its own, and Escape shut it.
    nonisolated static let closeSource: String = #"""
    return (function () {
        'use strict';
        try {
            var event = new KeyboardEvent('keydown', { key: 'Escape', keyCode: 27, bubbles: true });
            document.dispatchEvent(event);
            document.body.dispatchEvent(event);
            return JSON.stringify({ ok: true });
        } catch (e) { return JSON.stringify({ ok: false, reason: String(e) }); }
    })();
    """#

    static func decode(json: String) -> Menu? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Menu.self, from: data)
    }
}

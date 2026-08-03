import WebKit

/// Who is watching, read out of Netflix's own two profile surfaces and
/// switched through its own controls.
///
/// Profile switching is the most-used control on a shared headset and it was
/// the one thing the app handed back to the website: the account menu's only
/// profile entry loaded `/profiles/manage` in the web view. Worse, Netflix's
/// chooser lives at `/browse` — the same path as the catalogue — so the app
/// covered it with a loading view for twenty-five seconds and then showed it
/// raw. See `NetflixWebSession.readCatalogueOnceSomeoneIsWatching`.
///
/// The boundary is unchanged: no credentials, no account API, no forged
/// request. A profile is read off the DOM and chosen by pressing the element
/// Netflix put there, exactly as `pressBillboard` presses its hero buttons.
///
/// **Two surfaces, because Netflix has two.** Measured signed in:
///
/// | Where | Hook |
/// |---|---|
/// | Chooser, before anyone is watching | `[data-uia="profile-choices-page"]` |
/// | …its profiles | `a[data-uia^="action-select-profile"]` |
/// | Menu, once someone is | `[data-uia^="navigation+profile-menu+switch-profile-"]` |
/// | …who is watching now | `img[data-uia="navigation+profile-menu+Avatar"]`, in its `alt` |
///
/// The chooser's entries carry no id of their own — `action-select-profile`
/// is `+primary` or `+secondary` and repeats — so they are addressed by
/// position. The menu's carry Netflix's own profile guid in the `data-uia`
/// suffix, which is stable and is used instead. The prefix on `Profile.id`
/// says which surface a profile came from, because that decides how it is
/// pressed.
enum NetflixProfiles {
    struct Profile: Identifiable, Sendable, Hashable, Codable {
        /// `chooser:<index>` or `menu:<netflix guid>` — the handle
        /// `switchSource` presses, and which surface it belongs to.
        let id: String
        let name: String
        let avatar: URL?
        /// The profile Netflix says is watching. Never true on the chooser,
        /// where nobody is yet.
        let isCurrent: Bool
    }

    struct Roster: Sendable {
        /// True while Netflix is asking who is watching. The app draws the
        /// chooser itself then, and nothing else.
        var isChoosing: Bool
        var profiles: [Profile]

        var isEmpty: Bool { profiles.isEmpty }
    }

    /// Reads whichever of the two surfaces is in the page.
    ///
    /// Cheap and synchronous — no menu is opened. Netflix keeps the switch
    /// entries in the DOM whether or not its menu is showing, measured at
    /// three entries found without touching the trigger.
    nonisolated static let readSource: String = #"""
    return (function () {
        'use strict';

        function text(el) {
            try { return (el.textContent || '').trim(); } catch (e) { return ''; }
        }

        function attr(el, name) {
            try { return el.getAttribute(name); } catch (e) { return null; }
        }

        /* Netflix draws the same avatar two different ways. The signed-in
           menu uses an `<img>`; the chooser paints it as a CSS
           `background-image` on `div.profile-icon` and has no `<img>` at all,
           which read as no picture until it was measured. */
        function image(el) {
            try {
                var img = el.tagName === 'IMG' ? el : el.querySelector('img');
                if (img) { return img.currentSrc || attr(img, 'src') || null; }

                var painted = el.matches('[style*="background-image"]')
                    ? el
                    : el.querySelector('[style*="background-image"]');
                if (!painted) { return null; }
                var url = window.getComputedStyle(painted).backgroundImage || '';
                var m = url.match(/url\((['"]?)(.*?)\1\)/);
                return m ? m[2] : null;
            } catch (e) { return null; }
        }

        /* The chooser puts the name in its own element; the menu leaves it as
           the entry's whole text. */
        function profileName(el) {
            try {
                var own = el.querySelector('.profile-name');
                if (own) { return text(own); }
            } catch (e) {}
            return text(el);
        }

        try {
            var out = { isChoosing: false, profiles: [] };

            /* The chooser. Its entries repeat `+primary` / `+secondary`
               rather than carrying an id, so position is the only handle. */
            var gate = document.querySelector('[data-uia="profile-choices-page"]');
            if (gate) {
                out.isChoosing = true;
                var choices = gate.querySelectorAll('a[data-uia^="action-select-profile"]');
                for (var i = 0; i < choices.length; i++) {
                    var name = profileName(choices[i]);
                    if (!name) { continue; }
                    out.profiles.push({
                        id: 'chooser:' + i,
                        name: name,
                        avatar: image(choices[i]),
                        isCurrent: false
                    });
                }
                return JSON.stringify(out);
            }

            /* The signed-in menu. Netflix leaves the current profile out of
               the switch list, so it is added from the avatar — whose `alt`
               is the only place its name appears. */
            var avatar = document.querySelector('[data-uia="navigation+profile-menu+Avatar"]');
            if (avatar) {
                var mine = attr(avatar, 'alt') || '';
                if (mine) {
                    out.profiles.push({
                        id: 'menu:current',
                        name: mine,
                        avatar: image(avatar),
                        isCurrent: true
                    });
                }
            }

            var PREFIX = 'navigation+profile-menu+switch-profile-';
            var items = document.querySelectorAll('[data-uia^="' + PREFIX + '"]');
            for (var j = 0; j < items.length; j++) {
                var uia = attr(items[j], 'data-uia') || '';
                var label = text(items[j]);
                if (!label) { continue; }
                out.profiles.push({
                    id: 'menu:' + uia.slice(PREFIX.length),
                    name: label,
                    avatar: image(items[j]),
                    isCurrent: false
                });
            }

            return JSON.stringify(out);
        } catch (e) {
            return JSON.stringify({ isChoosing: false, profiles: [], error: String(e) });
        }
    })();
    """#

    /// Presses the profile Netflix put in the page.
    ///
    /// Nothing here builds a switch URL. The chooser's entries are links and
    /// the menu's are `button`s, and either way Netflix decides what pressing
    /// one means — which is the same bargain every other control in this app
    /// makes with the page.
    nonisolated static let switchSource: String = #"""
    return (function () {
        'use strict';
        try {
            if (id.indexOf('chooser:') === 0) {
                var index = parseInt(id.slice('chooser:'.length), 10);
                var gate = document.querySelector('[data-uia="profile-choices-page"]');
                if (!gate) { return false; }
                var choices = gate.querySelectorAll('a[data-uia^="action-select-profile"]');
                if (index < 0 || index >= choices.length) { return false; }
                choices[index].click();
                return true;
            }

            if (id.indexOf('menu:') === 0) {
                var guid = id.slice('menu:'.length);
                if (guid === 'current') { return false; }
                var item = document.querySelector(
                    '[data-uia="navigation+profile-menu+switch-profile-' + guid + '"]'
                );
                if (!item) { return false; }
                item.click();
                return true;
            }

            return false;
        } catch (e) { return false; }
    })();
    """#

    static func decode(json: String) -> Roster? {
        struct RawProfile: Decodable {
            let id: String
            let name: String
            let avatar: String?
            let isCurrent: Bool
        }
        struct Raw: Decodable {
            let isChoosing: Bool
            let profiles: [RawProfile]
        }

        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode(Raw.self, from: data) else { return nil }

        return Roster(
            isChoosing: raw.isChoosing,
            profiles: raw.profiles.map {
                Profile(
                    id: $0.id,
                    name: $0.name,
                    avatar: $0.avatar.flatMap(URL.init(string:)),
                    isCurrent: $0.isCurrent
                )
            }
        )
    }
}

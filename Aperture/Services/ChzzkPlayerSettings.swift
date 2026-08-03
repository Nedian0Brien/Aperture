import Foundation

/// Quality and subtitle tracks, read out of the site player's own settings pane.
///
/// ## Why the page's menu and not an API
///
/// The stream is native HLS handed to a plain `<video>`, which is what makes the
/// transport simple — but it is also why quality cannot be set from Swift.
/// Safari picks the HLS variant itself and exposes no level list; the site
/// switches variants through its own player, and that player is not on `window`
/// (measured: no `pzp` global, nothing attached to the element). Subtitles are
/// the same story from the other side — `video.textTracks.length` is **0**,
/// because the site renders captions into a `div` rather than as text tracks.
///
/// So the only honest source for either is the pane the site already builds.
/// This reads it and clicks it, exactly as `NetflixTrackMenu` does for
/// Netflix's own audio and subtitle menu.
///
/// ## It works while the pane is hidden
///
/// `ChzzkPageTreatments` sets the settings UI to `display: none` so the app's
/// transport is the only one on screen. Measured with those rules applied:
/// clicking the (hidden) settings button still populates the panes in the DOM,
/// and their items still read and still click. Hidden is not unbuilt.
///
/// Measured on a live stream: qualities `1080p(Source) HD 60fps`, `720p HD
/// 60fps`, `480p` and friends as `li.pzp-ui-setting-quality-item` — clicked
/// directly, they carry no inner button. Subtitles came back
/// `["Settings", "Subtitles Off"]` on a stream with no caption track, which is
/// why an empty list here means "this stream has none" rather than "the read
/// failed".
///
/// ## Speed is not in here
///
/// `video.playbackRate` is an ordinary property and measured settable, so the
/// transport sets it directly rather than driving a menu for it.
enum ChzzkPlayerSettings {
    struct Options: Equatable, Sendable {
        var qualities: [String] = []
        var currentQuality = ""
        var subtitles: [String] = []
        var currentSubtitle = ""

        var hasQualities: Bool { qualities.isEmpty == false }
        /// "Subtitles Off" is the only entry on a stream with no captions, so a
        /// list of one is not a choice.
        var hasSubtitles: Bool { subtitles.count > 1 }

        init() {}

        init?(json: String) {
            guard let data = json.data(using: .utf8),
                  let read = try? JSONDecoder().decode(Read.self, from: data),
                  read.ok else {
                return nil
            }
            qualities = read.qualities ?? []
            currentQuality = read.currentQuality ?? ""
            subtitles = read.subtitles ?? []
            currentSubtitle = read.currentSubtitle ?? ""
        }

        private struct Read: Decodable {
            let ok: Bool
            let qualities: [String]?
            let currentQuality: String?
            let subtitles: [String]?
            let currentSubtitle: String?
        }
    }

    /// Shared helpers. The pane is opened, read or clicked, then closed again —
    /// leaving it open would leave the site's own UI up underneath the app's.
    private static let preamble = """
    function apVisible(el) {
      if (!el) { return ''; }
      var clone = el.cloneNode(true);
      var blind = clone.querySelectorAll('.blind');
      for (var i = 0; i < blind.length; i++) { blind[i].remove(); }
      return (clone.textContent || '').replace(/\\s+/g, ' ').trim();
    }
    function apSettingsButton() {
      var host = document.querySelector('.pzp-pc__setting-button');
      if (!host) { return null; }
      return host.querySelector('button') || host;
    }
    function apItems(paneSelector, itemSelector) {
      var pane = document.querySelector(paneSelector);
      if (!pane) { return []; }
      return [].slice.call(pane.querySelectorAll(itemSelector));
    }
    """

    static let readSource = """
    \(preamble)
    var button = apSettingsButton();
    if (!button) { return JSON.stringify({ ok: false }); }
    button.click();
    await new Promise(function (done) { setTimeout(done, 700); });

    var quality = apItems('.pzp-pc__setting-quality-pane, .pzp-setting-quality-pane',
                          'li[class*="quality-item"]');
    var subtitle = apItems('.pzp-pc__setting-subtitle-pane, .pzp-setting-subtitle-pane',
                           '[class*="setting-pane-item"]');
    function labels(nodes) {
      var seen = [];
      nodes.forEach(function (n) {
        var t = apVisible(n);
        if (t && seen.indexOf(t) === -1) { seen.push(t); }
      });
      return seen;
    }
    function checked(nodes) {
      for (var i = 0; i < nodes.length; i++) {
        var c = String(nodes[i].className || '');
        if (c.indexOf('--checked') !== -1 || nodes[i].getAttribute('aria-checked') === 'true') {
          return apVisible(nodes[i]);
        }
      }
      return '';
    }

    var result = {
      ok: true,
      qualities: labels(quality),
      currentQuality: checked(quality),
      subtitles: labels(subtitle),
      currentSubtitle: checked(subtitle)
    };
    button.click();
    return JSON.stringify(result);
    """

    /// Clicks the pane entry whose visible text matches `label`.
    ///
    /// Matched on the exact label read back from the same pane, so there is no
    /// parsing of "1080p(Source) HD 60fps" into parts that the site would then
    /// have to be trusted to reassemble the same way.
    static func selectSource(kind: Kind, label: String) -> String {
        let encoded = (try? JSONEncoder().encode(label))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        return """
        \(preamble)
        var wanted = \(encoded);
        var button = apSettingsButton();
        if (!button) { return false; }
        button.click();
        await new Promise(function (done) { setTimeout(done, 700); });
        var nodes = apItems('\(kind.paneSelector)', '\(kind.itemSelector)');
        var hit = null;
        for (var i = 0; i < nodes.length; i++) {
          if (apVisible(nodes[i]) === wanted) { hit = nodes[i]; break; }
        }
        if (hit) { (hit.closest('button') || hit).click(); }
        else { button.click(); }
        return !!hit;
        """
    }

    enum Kind {
        case quality
        case subtitle

        var paneSelector: String {
            switch self {
            case .quality:
                ".pzp-pc__setting-quality-pane, .pzp-setting-quality-pane"
            case .subtitle:
                ".pzp-pc__setting-subtitle-pane, .pzp-setting-subtitle-pane"
            }
        }

        var itemSelector: String {
            switch self {
            case .quality:
                #"li[class*="quality-item"]"#
            case .subtitle:
                #"[class*="setting-pane-item"]"#
            }
        }
    }
}

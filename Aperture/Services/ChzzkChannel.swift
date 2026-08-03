import Foundation

/// Following a channel, through the site's own control.
///
/// ## The label is the whole interface
///
/// Measured on a live stream: the control is a `<button>` with no
/// `aria-label`, no `aria-pressed`, and a hashed class — its **visible text** is
/// both the state and the action. `팔로우` means "not following, press to
/// follow"; `팔로잉` means the opposite. There is nothing else on the element to
/// read.
///
/// That makes this the one place in the Chzzk work that depends on the site's
/// language. It fails open: in another locale the button simply is not found and
/// the app draws no follow control, which is a missing button rather than a
/// wrong one.
///
/// ## 구독 is deliberately absent
///
/// The same row carries `구독` and `구독 선물`. Those are **paid**
/// subscriptions, and an app that clicks a purchase control on the viewer's
/// behalf is not something this repo should build — the boundary here has always
/// been that the site owns the account and the money. A viewer who wants to
/// subscribe can reach the page's own button; the app does not offer a shortcut
/// to spending.
enum ChzzkChannel {
    struct Follow: Equatable, Sendable {
        var isPresent = false
        var isFollowing = false

        init() {}

        init?(json: String) {
            guard let data = json.data(using: .utf8),
                  let read = try? JSONDecoder().decode(Read.self, from: data) else {
                return nil
            }
            isPresent = read.present
            isFollowing = read.following ?? false
        }

        private struct Read: Decodable {
            let present: Bool
            let following: Bool?
        }
    }

    /// The measured labels. Only these two — an English pair would be a guess,
    /// and a wrong match here would press something else entirely.
    private static let notFollowing = "팔로우"
    private static let following = "팔로잉"

    private static let finder = """
    function apFollowButton() {
      var buttons = document.querySelectorAll('#layout-body button');
      for (var i = 0; i < buttons.length; i++) {
        var label = (buttons[i].textContent || '').replace(/\\s+/g, ' ').trim();
        if (label === '\(notFollowing)' || label === '\(following)') { return buttons[i]; }
      }
      return null;
    }
    """

    static let readSource = """
    \(finder)
    var button = apFollowButton();
    if (!button) { return JSON.stringify({ present: false }); }
    var label = (button.textContent || '').replace(/\\s+/g, ' ').trim();
    return JSON.stringify({ present: true, following: label === '\(following)' });
    """

    /// Presses it. Reads the label back rather than assuming the press worked —
    /// following requires an account, and signed out the site answers with its
    /// own login prompt instead of changing state.
    static let toggleSource = """
    \(finder)
    var button = apFollowButton();
    if (!button || button.disabled) { return JSON.stringify({ present: false }); }
    button.click();
    await new Promise(function (done) { setTimeout(done, 900); });
    var after = apFollowButton();
    if (!after) { return JSON.stringify({ present: false }); }
    var label = (after.textContent || '').replace(/\\s+/g, ' ').trim();
    return JSON.stringify({ present: true, following: label === '\(following)' });
    """
}

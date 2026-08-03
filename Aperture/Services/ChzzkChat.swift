import WebKit

/// Live chat, lifted out of the page so the app can draw it beside the player.
///
/// ## Why a bridge rather than a poll
///
/// Chat moves faster than a reader can be asked. The page keeps only a window
/// of rows — measured at 33 — and drops the rest, so a poll slow enough to be
/// cheap is slow enough to miss messages entirely. A `MutationObserver` posts
/// each row as the page appends it, which is both cheaper and lossless.
///
/// ## Anchors
///
/// Measured 2026-08-02 on a live stream. As everywhere on this site the class
/// names are CSS-module hashes and unusable; what is stable:
///
/// * **`#aside-chatting`** — the chat panel's own id. Scoping to it is what
///   makes finding rows reliable, and it is also the thing the page treatment
///   hides so the video can have the width back
/// * **`button[aria-haspopup="true"]`** — the nickname button. Its presence is
///   what makes a node a chat row; its text is the author
/// * an inline `style="color: rgb(…)"` on the nickname, which is the colour the
///   site gives that viewer
/// * `.blind`, subtracted from every text read as usual
///
/// A measured row, with the hashes elided:
///
/// ```html
/// <div>              <!-- the row -->
///   <div><div>
///     <button aria-haspopup="true">…<span style="color: rgb(169,107,178)">칼바람장인123</span>…</button>
///     <span>밍버지..</span>
///   </div></div>
/// </div>
/// ```
///
/// ## What is not carried
///
/// Emoticons are `<img>` elements inside the message — one measured row had ten
/// of them. Their URLs are collected but the native view does not interleave
/// them with the text, because doing that properly needs a run model and this
/// does not have one yet. A message that is only emoticons therefore arrives
/// with empty text, which the view drops rather than drawing blank.
///
/// Rows without a nickname button — donations, system notices — are skipped.
/// They have their own shapes and none of them have been measured.
enum ChzzkChat {
    static let channel = "apChzzkChat"

    struct Message: Identifiable, Sendable, Hashable {
        let id: Int
        let author: String
        let text: String
        /// `r,g,b` as the site wrote it, or empty.
        let color: String
        let emoticons: [URL]

        init?(body: Any, id: Int) {
            guard let dictionary = body as? [String: Any],
                  let author = dictionary["author"] as? String,
                  let text = dictionary["text"] as? String else {
                return nil
            }
            // A row that carries neither a name nor words is not a message
            // anyone can read — most often an emoticon-only line.
            guard author.isEmpty == false, text.isEmpty == false else { return nil }

            self.id = id
            self.author = author
            self.text = text
            self.color = dictionary["color"] as? String ?? ""
            self.emoticons = (dictionary["emoticons"] as? [String] ?? []).compactMap(URL.init(string:))
        }
    }

    /// What the app needs to know before offering a compose field.
    struct Composer: Equatable, Sendable {
        var isPresent = false
        /// The site's own send button is disabled until someone is signed in,
        /// which is the only honest signal available — there is no account API
        /// to ask, and the placeholder text ("채팅에 참여하려면 로그인 해주세요")
        /// would be a translation to depend on.
        var canSend = false
        var placeholder = ""

        init() {}

        init?(json: String) {
            guard let data = json.data(using: .utf8),
                  let read = try? JSONDecoder().decode(Read.self, from: data) else {
                return nil
            }
            isPresent = read.present
            canSend = read.canSend ?? false
            placeholder = read.placeholder ?? ""
        }

        private struct Read: Decodable {
            let present: Bool
            let canSend: Bool?
            let placeholder: String?
        }
    }

    /// Reads whether there is a compose field and whether it will accept
    /// anything. Measured on a live stream signed out: a `textarea` that is not
    /// disabled sitting beside a button labelled `채팅` that **is** — so the
    /// button, not the field, is what says whether sending is possible.
    ///
    /// The field is not inside a `<form>`, so there is nothing to submit; the
    /// button is the only way in, with Enter as a fallback.
    static let composerSource = """
    var panel = document.getElementById('aside-chatting');
    var field = panel ? panel.querySelector('textarea') : null;
    if (!field) { return JSON.stringify({ present: false }); }
    var send = null;
    var scope = field.closest('div[class]');
    var buttons = scope && scope.parentElement
      ? [].slice.call(scope.parentElement.querySelectorAll('button'))
      : [];
    for (var i = 0; i < buttons.length; i++) {
      var label = (buttons[i].textContent || '').replace(/\\s+/g, ' ').trim();
      if (label === '채팅') { send = buttons[i]; break; }
    }
    return JSON.stringify({
      present: true,
      canSend: !!send && !send.disabled,
      placeholder: field.getAttribute('placeholder') || ''
    });
    """

    /// Types into the site's own field and presses its own button.
    ///
    /// The value goes through the native setter: React holds the field's value
    /// in its own state and ignores a plain assignment, so a message set that
    /// way is not there when the button is pressed.
    static func sendSource(message: String) -> String {
        let encoded = (try? JSONEncoder().encode(message))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
        return """
        var text = \(encoded);
        var panel = document.getElementById('aside-chatting');
        var field = panel ? panel.querySelector('textarea') : null;
        if (!field || !text) { return false; }

        var setter = Object.getOwnPropertyDescriptor(
          window.HTMLTextAreaElement.prototype, 'value'
        ).set;
        setter.call(field, text);
        field.dispatchEvent(new Event('input', { bubbles: true }));

        var send = null;
        var scope = field.closest('div[class]');
        var buttons = scope && scope.parentElement
          ? [].slice.call(scope.parentElement.querySelectorAll('button'))
          : [];
        for (var i = 0; i < buttons.length; i++) {
          var label = (buttons[i].textContent || '').replace(/\\s+/g, ' ').trim();
          if (label === '채팅') { send = buttons[i]; break; }
        }
        if (send && !send.disabled) { send.click(); return true; }

        // No button to press: the field is not in a form either, so Enter is
        // the only thing left to try.
        field.dispatchEvent(new KeyboardEvent('keydown', {
          key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true
        }));
        return true;
        """
    }

    /// Installed for the life of the web view. It costs nothing off a stream
    /// page: without `#aside-chatting` there is nothing to attach to, and the
    /// keep-alive tick does one `getElementById` a second.
    /// **The world has to match the handler's**, and it has to be
    /// `.defaultClient` like every other injection here. Built first with the
    /// legacy initialiser — which lands in the page world — against a handler
    /// registered for `.page`, this posted nothing at all: `post()` fails open,
    /// so a handler the script cannot see is indistinguishable from a stream
    /// with no chat. The panel simply stayed empty.
    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    static let source = """
    (() => {
      try {
        if (window.__apChzzkChat) return;
        window.__apChzzkChat = true;

        var seen = new WeakSet();
        var attachedTo = null;
        var observer = null;

        function post(payload) {
          try { window.webkit.messageHandlers.\(channel).postMessage(payload); } catch (e) {}
        }
        function visibleText(el) {
          if (!el) return '';
          var clone = el.cloneNode(true);
          var blind = clone.querySelectorAll('.blind');
          for (var i = 0; i < blind.length; i++) blind[i].remove();
          return (clone.textContent || '').replace(/\\s+/g, ' ').trim();
        }

        function readRow(row) {
          if (!row || !row.querySelector) return null;
          var button = row.querySelector('button[aria-haspopup="true"]');
          // Donations and system notices have no nickname button. Their shapes
          // have not been measured, so they are skipped rather than guessed at.
          if (!button) return null;

          var author = visibleText(button);
          // The climb can overshoot onto a container that wraps the panel's
          // "채팅" heading along with a row; that came through as an empty
          // author whose text was the heading. Swift drops it too, but not
          // sending it keeps the bridge quiet.
          if (!author) return null;
          var whole = visibleText(row);
          // The row's text is the author followed by the message; there is no
          // element that holds the message alone across every row shape.
          var text = (whole.indexOf(author) === 0) ? whole.slice(author.length).trim() : whole;

          var colour = '';
          var coloured = row.querySelector('[style*="color"]');
          if (coloured) {
            var match = (coloured.getAttribute('style') || '').match(/color:\\s*rgb\\(([^)]+)\\)/);
            if (match) colour = match[1].replace(/\\s+/g, '');
          }

          var emoticons = [].slice.call(row.querySelectorAll('img'))
            .map(function (img) { return img.getAttribute('src') || ''; })
            .filter(Boolean).slice(0, 8);

          return { author: author, text: text, color: colour, emoticons: emoticons };
        }

        function offer(node) {
          if (!node || node.nodeType !== 1 || seen.has(node)) return;
          var row = node.querySelector && node.querySelector('button[aria-haspopup="true"]') ? node : null;
          if (!row) return;
          seen.add(node);
          var message = readRow(row);
          if (message) post(message);
        }

        function attach() {
          var panel = document.getElementById('aside-chatting');
          if (!panel) {
            if (observer) { observer.disconnect(); observer = null; attachedTo = null; }
            return;
          }
          if (attachedTo === panel) return;
          if (observer) observer.disconnect();
          attachedTo = panel;
          seen = new WeakSet();

          // Seed with what is already on screen, so the panel is not empty
          // until someone happens to type.
          var existing = panel.querySelectorAll('button[aria-haspopup="true"]');
          for (var i = 0; i < existing.length; i++) {
            // Climb to the row, which is the node whose *parent* is the list —
            // recognisable because the list holds many siblings. A fixed number
            // of levels does not work: it lands on a shared ancestor, so the
            // WeakSet collapses most rows into one and the seed came back with
            // 3 of the 33 on screen.
            var row = existing[i];
            for (var up = 0; up < 8 && row.parentElement && row.parentElement !== panel; up++) {
              if (row.parentElement.children.length >= 4) break;
              row = row.parentElement;
            }
            offer(row);
          }

          // Anywhere in the panel: the list element itself is hashed and gets
          // replaced, but an added node carrying a nickname button is a message
          // wherever it lands.
          observer = new MutationObserver(function (records) {
            for (var r = 0; r < records.length; r++) {
              var added = records[r].addedNodes;
              for (var n = 0; n < added.length; n++) offer(added[n]);
            }
          });
          observer.observe(panel, { childList: true, subtree: true });
        }

        attach();
        // The panel is created and destroyed as the viewer moves between
        // streams and browse routes, and none of that is a document load.
        setInterval(attach, 1000);
      } catch (error) {
        // Fail open: no chat bridge is a working page.
      }
    })();
    """
}

final class ChzzkChatBridge: NSObject, WKScriptMessageHandler {
    private let onMessage: (Any) -> Void

    init(onMessage: @escaping (Any) -> Void) {
        self.onMessage = onMessage
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        onMessage(message.body)
    }
}

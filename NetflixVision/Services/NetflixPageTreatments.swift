import WebKit

/// Cosmetic, fail-open treatments for the signed-in Netflix web app.
///
/// Design rules, in priority order:
/// * One `WKUserScript` (`.atDocumentEnd`, main frame only, isolated
///   `.defaultClient` content world) injects a single `<style>` element and
///   keeps a `data-nv-route` attribute on `<html>` in sync with Netflix's
///   SPA route. All hiding is pure CSS (`display: none`); no Netflix DOM is
///   removed or rewritten, and no Netflix JS is called or patched.
/// * Fail open: if Netflix renames a class, the selector stops matching and
///   the page renders exactly as it does today. Every JS block is wrapped in
///   try/catch; a thrown error degrades to current behavior.
/// * Scope: the route classifier only ever emits `browse` (/browse,
///   /latest) and `search` (/search). Login, signup, account, billing,
///   title and watch pages never gain the attribute, so route-scoped rules
///   can never touch them.
/// * Kill switch: `web.pageTreatments` (registered `true`), surfaced in
///   Settings as "Streamlined Web View". Turning it off removes the user
///   script for future loads and disables the live page instantly.
///
/// Selector provenance: cookieless fetches of netflix.com only return the
/// marketing/login DOM, so signed-in selectors come from Netflix's
/// long-stable member UI structure (`.pinning-header` top bar,
/// `.tabbed-primary-navigation` link row, `.member-footer`, `.title-card`
/// et al. — the same hooks years of Netflix userstyles rely on). If any of
/// them drift, the treatment silently degrades — never breaks.
enum NetflixPageTreatments {
    /// UserDefaults key for the kill switch. Registered `true` at session
    /// init; Settings exposes it as "Streamlined Web View".
    static let defaultsKey = "web.pageTreatments"

    static var userScript: WKUserScript {
        WKUserScript(
            source: source,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true,
            in: .defaultClient
        )
    }

    /// Evaluated in `.defaultClient` when the toggle turns off. If the
    /// script never ran, `__nvTreatments` is undefined and this is a no-op.
    static let disableSource = "window.__nvTreatments && window.__nvTreatments.disable(); undefined;"

    static let source: String = #"""
    (function () {
        'use strict';
        try {
            if (window.__nvTreatments) { window.__nvTreatments.enable(); return; }

            var css = [
                /* Duplicate chrome: the app's tab rail owns navigation.    */
                /* The fixed top bar overlays the billboard, so hiding it   */
                /* leaves no hole. The notifications bell goes with it — a  */
                /* deliberate trade; the account ornament owns profile.     */
                ':root[data-nv-route="browse"] .pinning-header { display: none !important; }',

                /* /search keeps its header — the search input lives there  */
                /* and is the only way to type a query. Hide only the       */
                /* duplicate nav links and logo.                            */
                ':root[data-nv-route="search"] .pinning-header .tabbed-primary-navigation,',
                ':root[data-nv-route="search"] .pinning-header .logo { display: none !important; }',

                /* Corporate footer under the browse rows reads "website".  */
                ':root[data-nv-route="browse"] .member-footer { display: none !important; }',

                /* visionOS derives system gaze-highlight regions from      */
                /* interactive elements including cursor:pointer targets.   */
                /* Cards are anchors already; this guarantees div/span      */
                /* controls (carousel handles, jawbone buttons) qualify.    */
                ':root[data-nv-route] .title-card, :root[data-nv-route] .title-card *,',
                ':root[data-nv-route] .slider-refocus, :root[data-nv-route] .boxart-container,',
                ':root[data-nv-route] .handle, :root[data-nv-route] [data-uia*="title-card"]',
                '  { cursor: pointer; }',

                /* :active fires on pinch (gaze never reaches the page), so */
                /* this is real press feedback, not a hover effect.         */
                ':root[data-nv-route] .title-card { transition: transform 120ms ease-out; }',
                ':root[data-nv-route] .title-card:active { transform: scale(0.97); }',

                /* Browser tells: web scrollbars on inner scrollers, blue   */
                /* selection, light form controls, drag-select while        */
                /* swiping a carousel, long-pinch callouts.                 */
                ':root:not([data-nv-off]) ::-webkit-scrollbar { width: 0 !important; height: 0 !important; }',
                ':root:not([data-nv-off]) ::selection { background: rgba(229, 9, 20, 0.35); }',
                ':root[data-nv-route] { color-scheme: dark; }',
                ':root[data-nv-route] .lolomoRow, :root[data-nv-route] .slider, :root[data-nv-route] .title-card',
                '  { -webkit-user-select: none; user-select: none; -webkit-touch-callout: none; }',
                ':root[data-nv-route] input, :root[data-nv-route] textarea',
                '  { -webkit-user-select: auto !important; user-select: auto !important; }'
            ].join('\n');

            var root = document.documentElement;
            var timer = null;

            function classify(path) {
                if (path === '/browse' || path.indexOf('/browse/') === 0) { return 'browse'; }
                if (path === '/latest' || path.indexOf('/latest/') === 0) { return 'browse'; }
                if (path === '/search' || path.indexOf('/search/') === 0) { return 'search'; }
                return null; /* login, signup, account, watch, title… untouched */
            }

            function apply() {
                try {
                    var route = classify(location.pathname);
                    if (route === null) {
                        if (root.hasAttribute('data-nv-route')) { root.removeAttribute('data-nv-route'); }
                    } else if (root.getAttribute('data-nv-route') !== route) {
                        root.setAttribute('data-nv-route', route);
                    }
                } catch (e) { /* fail open */ }
            }

            function ensureStyle() {
                try {
                    if (document.getElementById('nv-page-treatments')) { return; }
                    var style = document.createElement('style');
                    style.id = 'nv-page-treatments';
                    style.textContent = css;
                    (document.head || root).appendChild(style);
                } catch (e) { /* fail open */ }
            }

            window.__nvTreatments = {
                enable: function () {
                    try {
                        root.removeAttribute('data-nv-off');
                        ensureStyle();
                        apply();
                        /* Netflix routes via pushState, which fires no     */
                        /* event; a cheap 400 ms poll of the path covers    */
                        /* it without touching Netflix code. popstate       */
                        /* catches back/forward instantly.                  */
                        if (timer === null) { timer = setInterval(apply, 400); }
                        window.addEventListener('popstate', apply);
                    } catch (e) { /* fail open */ }
                },
                disable: function () {
                    try {
                        root.setAttribute('data-nv-off', '');
                        root.removeAttribute('data-nv-route');
                        if (timer !== null) { clearInterval(timer); timer = null; }
                        window.removeEventListener('popstate', apply);
                    } catch (e) { /* fail open */ }
                }
            };

            window.__nvTreatments.enable();
        } catch (e) { /* fail open: the page behaves exactly as before */ }
    })();
    """#
}

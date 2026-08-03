import SwiftUI
import WebKit

/// The credential flow, in a sheet with a web view of its own.
///
/// **Why a sheet and not the main window.** Sign-in was tried two other ways
/// first and both failed on a real device:
///
/// 1. Handing the URL to Safari. `youtube.com/signin` is a universal link, so
///    on a headset with the YouTube app installed the system gave it to *that*
///    app. Safari was never reached and there was no way to sign in to this one.
/// 2. Loading it in the main web view. Google's flow redirects across hosts the
///    browsing policy refuses, so it fell straight back out to the external
///    notice — and its "Open in Safari" was the same universal link again.
///
/// A sheet with its own web view ends both. Everything inside it is the auth
/// flow by definition, so it does not need the browsing policy's host list; the
/// main web view keeps that policy untouched.
///
/// The app still never handles credentials. Google draws its own form, and
/// because the form is on its real domain visionOS Password AutoFill can offer
/// a saved password for it.
struct YouTubeSignInSheet: View {
    let session: YouTubeWebSession

    var body: some View {
        NavigationStack {
            SignInWebView(session: session)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Google 계정으로 로그인")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("취소") { session.dismissSignIn() }
                            .hoverEffect(.highlight)
                    }
                }
        }
        .frame(minWidth: 720, minHeight: 640)
    }
}

/// Hosts the sheet's own web view.
///
/// A second `WKWebView` sharing `WKWebsiteDataStore.default()`, so the cookies
/// the sign-in produces land in the same place the browsing web view reads
/// them from. That sharing is the whole mechanism: nothing is copied across,
/// the two simply look at one store.
private struct SignInWebView: UIViewRepresentable {
    let session: YouTubeWebSession

    func makeUIView(context: Context) -> WKWebView {
        session.obtainSignInWebView()
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}

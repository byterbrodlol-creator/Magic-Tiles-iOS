#if SPOTIFY_EDITION
import SwiftUI
import WebKit

/// Experimental presentation of Spotify's own website, not a native
/// streaming SDK. No scripts, credentials, DRM or media interception.
struct SpotifyWebPlayerView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    @State private var reload = UUID()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Label(L10n.text("Offline back to player"), systemImage: "chevron.left")
                        .font(.subheadline.bold()).frame(minHeight: 44)
                }.buttonStyle(.plain)
                Spacer()
                Text("Spotify").font(.headline)
                Spacer()
                Button { failed = false; reload = UUID() } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 44, height: 44)
                }.buttonStyle(.plain).accessibilityLabel(L10n.text("Spotify retry"))
            }.padding(.horizontal, 16).background(SpectrumStyle.base)
            if failed {
                Text(L10n.text("Spotify experimental web failure"))
                    .font(.caption).padding(12).frame(maxWidth: .infinity)
                    .background(SpectrumStyle.surface)
            }
            SpotifyWebContent(url: url, failed: $failed).id(reload)
        }.background(SpectrumStyle.base.ignoresSafeArea()).foregroundStyle(.white)
            .preferredColorScheme(.dark)
    }
}

private struct SpotifyWebContent: UIViewRepresentable {
    let url: URL
    @Binding var failed: Bool

    func makeCoordinator() -> Coordinator { Coordinator(failed: $failed) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        // Honor normal user-gesture and browser media requirements.
        config.mediaTypesRequiringUserActionForPlayback = .all
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.stopLoading()
        uiView.pauseAllMediaPlayback(completionHandler: nil)
        uiView.navigationDelegate = nil
        uiView.uiDelegate = nil
    }
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding var failed: Bool
        init(failed: Binding<Bool>) { _failed = failed }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Do not launch an external app or downgrade to insecure transport.
            let scheme = action.request.url?.scheme?.lowercased()
            decisionHandler(scheme == "https" || scheme == "about" || scheme == "blob" ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil, navigationAction.request.url?.scheme == "https" {
                webView.load(navigationAction.request)
            }
            return nil
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { report(error) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { report(error) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed = true }
        private func report(_ error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed = true }
        }
    }
}
#endif

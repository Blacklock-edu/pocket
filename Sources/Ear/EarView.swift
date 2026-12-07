import SwiftUI
import WebKit

/// Earwise ear trainer, bundled and running offline in a web view.
/// Its progress (localStorage "earwise-v1") is mirrored into the app so it survives web-data cleanup.
struct EarView: View {
    var body: some View {
        EarWeb()
            .background(Color.black)
            .ignoresSafeArea(.container, edges: .bottom)
    }
}

private struct EarWeb: UIViewRepresentable {
    static let key = "earwise-v1"

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let saved = UserDefaults.standard.string(forKey: "earwise") ?? ""
        let savedJS = (try? String(data: JSONSerialization.data(withJSONObject: [saved]), encoding: .utf8)) ?? "[\"\"]"
        let js = """
        (function(){
          var KEY = '\(Self.key)', saved = \(savedJS)[0];
          try { if (saved && !localStorage.getItem(KEY)) localStorage.setItem(KEY, saved); } catch (e) {}
          var orig = Storage.prototype.setItem;
          Storage.prototype.setItem = function (k, v) {
            orig.call(this, k, v);
            if (k === KEY) { try { window.webkit.messageHandlers.ew.postMessage(String(v)); } catch (e) {} }
          };
          try { if (navigator.audioSession) navigator.audioSession.type = 'playback'; } catch (e) {}
          document.documentElement.style.setProperty('-webkit-tap-highlight-color', 'transparent');
        })();
        """
        cfg.userContentController.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController.add(context.coordinator, name: "ew")
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.isOpaque = false
        wv.backgroundColor = .black
        wv.scrollView.backgroundColor = .black
        wv.scrollView.contentInsetAdjustmentBehavior = .always
        if #available(iOS 16.4, *) { wv.isInspectable = true }
        if let u = Bundle.main.url(forResource: "earwise", withExtension: "html"), let html = try? String(contentsOf: u) {
            wv.loadHTMLString(html, baseURL: URL(string: "https://earwise.local/"))
        }
        return wv
    }

    func updateUIView(_ wv: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKScriptMessageHandler {
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            if let s = m.body as? String { UserDefaults.standard.set(s, forKey: "earwise") }
        }
    }
}

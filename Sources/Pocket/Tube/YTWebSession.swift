import UIKit
import WebKit

/// A persistent, hidden youtube.com web session.
///
/// Google rotates its login cookies; a saved cookie jar that never visits youtube.com goes stale and the
/// account quietly stops working. This keeps one WebKit cookie store for the account, loads youtube.com in a
/// hidden web view now and then (YouTube's own scripts rotate the cookies), and copies the fresh cookies back.
/// It also switches channels (brand accounts) the same way youtube.com does, then reads the resulting
/// identity from the page config.
@MainActor
final class YTWebSession: NSObject, WKNavigationDelegate {
    static let shared = YTWebSession()

    private static let storeID = UUID(uuidString: "6F1C5E2A-4B7D-4E39-9A0C-2D8E51B7C3F4")!
    let dataStore = WKWebsiteDataStore(forIdentifier: YTWebSession.storeID)

    private var web: WKWebView?
    private var waiting: CheckedContinuation<Void, Never>?
    private var busy = false

    private var lastRefresh: Date? {
        get { UserDefaults.standard.object(forKey: "ytWebRefresh") as? Date }
        set { UserDefaults.standard.set(newValue, forKey: "ytWebRefresh") }
    }

    /// Mobile Safari for the sign-in page, matching this iOS version (Google refuses obviously embedded browsers).
    static var mobileUA: String {
        let v = UIDevice.current.systemVersion.split(separator: ".").prefix(2).joined(separator: "_")
        let major = UIDevice.current.systemVersion.split(separator: ".").first ?? "18"
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(v) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).0 Mobile/15E148 Safari/604.1"
    }

    func configuration() -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = dataStore
        return c
    }

    /// Wipe the stored web login (before a fresh sign-in, and on sign-out).
    func clear() async {
        await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        lastRefresh = nil
    }

    /// youtube.com cookies currently in the web store.
    func cookies() async -> [String: String] {
        let all = await dataStore.httpCookieStore.allCookies()
        var out: [String: String] = [:]
        for c in all where c.domain.hasSuffix("youtube.com") { out[c.name] = c.value }
        return out
    }

    /// Refresh at most every 3 hours (on launch / when the app comes to the front). Loading youtube.com is heavy.
    func refreshIfStale() async {
        guard InnerTube.shared.signedIn else { return }
        if let t = lastRefresh, Date().timeIntervalSince(t) < 3 * 3600 { return }
        await refresh()
    }

    /// Visit youtube.com, save rotated cookies, and read the session (logged in? which channel? client version).
    @discardableResult
    func refresh() async -> Bool {
        guard InnerTube.shared.signedIn else { return false }
        await seedIfNeeded()
        guard let cfg = await visit(URL(string: "https://www.youtube.com/")!) else { return false }
        return await absorb(cfg)
    }

    /// Act as another channel of the account (pageId nil = the main channel). Returns true when YouTube agreed.
    func switchChannel(to pageId: String?) async -> Bool {
        guard InnerTube.shared.signedIn else { return false }
        await seedIfNeeded()
        var q = "action_handle_signin=true&skip_identity_prompt=true&authuser=\(InnerTube.shared.sessionIndex)&next=%2F"
        if let pageId { q += "&pageid=\(pageId)" }
        guard let cfg = await visit(URL(string: "https://www.youtube.com/signin?\(q)")!) else { return false }
        _ = await absorb(cfg)
        let now = InnerTube.shared.pageId
        Log.add("channel switch → \(pageId ?? "main"): page says \(now ?? "main")")
        return now == pageId
    }

    // MARK: -

    /// The old app versions (and cookies.txt imports) only have a saved cookie list: put it in the web store.
    private func seedIfNeeded() async {
        let have = await cookies()
        guard have["SAPISID"] == nil && have["__Secure-3PAPISID"] == nil else { return }
        let store = dataStore.httpCookieStore
        for (name, value) in InnerTube.shared.cookies {
            var p: [HTTPCookiePropertyKey: Any] = [
                .name: name, .value: value, .path: "/", .secure: "TRUE",
                .expires: Date().addingTimeInterval(400 * 86400),
                .domain: name.hasPrefix("__Host-") ? "www.youtube.com" : ".youtube.com",
            ]
            if name.hasPrefix("__Host-") { p[.domain] = "www.youtube.com" }
            if let c = HTTPCookie(properties: p) { await store.setCookie(c) }
        }
    }

    private func absorb(_ cfg: [String: Any]) async -> Bool {
        lastRefresh = Date()
        let fresh = await cookies()
        if fresh["SAPISID"] != nil || fresh["__Secure-3PAPISID"] != nil {
            InnerTube.shared.cookies = InnerTube.shared.cookies.merging(fresh) { _, new in new }
        }
        if let v = cfg["ver"] as? String, !v.isEmpty { InnerTube.shared.webVersion = v }
        if let si = (cfg["si"] as? NSNumber)?.intValue ?? (cfg["si"] as? String).flatMap(Int.init) {
            InnerTube.shared.sessionIndex = si
        }
        let loggedIn = (cfg["li"] as? Bool) ?? true
        if cfg["li"] != nil {
            // DELEGATED_SESSION_ID is the brand-account page id when acting as one.
            let ds = (cfg["ds"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            if loggedIn { InnerTube.shared.pageId = ds }
        }
        TubeStore.shared.sessionExpired = !loggedIn
        if !loggedIn { Log.add("youtube session expired (page says logged out)") }
        return loggedIn
    }

    /// Load a page in the hidden web view; returns ytcfg values, or nil on failure.
    private func visit(_ url: URL) async -> [String: Any]? {
        while busy { try? await Task.sleep(nanoseconds: 200_000_000) }
        busy = true
        defer { busy = false }
        let wv = web ?? makeHidden()
        web = wv
        wv.load(URLRequest(url: url))
        await withCheckedContinuation { c in
            waiting = c
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                self.resume()
            }
        }
        // Give YouTube's scripts a moment to rotate cookies.
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let js = """
        (function(){ try { var g = window.ytcfg && ytcfg.get ? ytcfg.get.bind(ytcfg) : function(){return undefined};
          return JSON.stringify({li: g('LOGGED_IN'), si: g('SESSION_INDEX'), ds: g('DELEGATED_SESSION_ID'),
                                 ver: g('INNERTUBE_CLIENT_VERSION')}); } catch(e) { return '{}' } })()
        """
        let s = (try? await wv.evaluateJavaScript(js)) as? String ?? "{}"
        let cfg = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]
        // Tear the web view down so its web-content process and timers don't linger.
        wv.stopLoading()
        wv.removeFromSuperview()
        web = nil
        return cfg.isEmpty ? nil : cfg
    }

    private func makeHidden() -> WKWebView {
        let wv = WKWebView(frame: CGRect(x: -2000, y: 0, width: 400, height: 800), configuration: configuration())
        wv.customUserAgent = InnerTube.safariUA
        wv.navigationDelegate = self
        wv.alpha = 0.01
        wv.isUserInteractionEnabled = false
        // Web views that aren't in a window get throttled; park it off-screen.
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        window?.insertSubview(wv, at: 0)
        return wv
    }

    private func resume() {
        waiting?.resume()
        waiting = nil
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            // signin?… redirects through accounts pages; wait until we're back on youtube.com.
            if webView.url?.host?.hasSuffix("youtube.com") == true, webView.url?.path != "/signin" { self.resume() }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.resume() }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.resume() }
    }
}

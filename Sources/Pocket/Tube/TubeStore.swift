import Foundation
import CryptoKit
import Observation

struct Segment: Codable, Hashable {
    var cat: String
    var start: Double
    var end: Double
    var action: String
}

enum SponsorBlock {
    /// k-anonymous lookup: only the first 4 hex chars of the hashed video id leave the phone.
    static func segments(_ id: String) async -> [Segment] {
        let prefix = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined().prefix(4)
        let cats = sbCategories.map(\.id) + ["poi_highlight"]
        var c = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments/\(prefix)")!
        c.queryItems = [.init(name: "categories", value: String(data: try! JSONSerialization.data(withJSONObject: cats), encoding: .utf8)),
                        .init(name: "actionTypes", value: #"["skip","mute","poi"]"#)]
        guard let u = c.url, let res = try? await URLSession.shared.data(from: u),
              (res.1 as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        let rows = JV(data: res.0).array
        guard let row = rows.first(where: { $0["videoID"].string == id }) else { return [] }
        return row["segments"].array.compactMap { s in
            guard let a = s["segment"][0].double, let b = s["segment"][1].double, let cat = s["category"].string else { return nil }
            return Segment(cat: cat, start: a, end: b, action: s["actionType"].string ?? "skip")
        }
    }
}

/// YouTube RSS feeds: used for channels you follow locally (works without signing in).
final class RSSParser: NSObject, XMLParserDelegate {
    private var out: [Video] = []
    private var cur: Video?
    private var text = ""
    private var inAuthor = false
    private let channelId: String
    private static let iso = ISO8601DateFormatter()

    init(channelId: String) { self.channelId = channelId }

    static func fetch(_ channelId: String) async -> [Video] {
        let uploads = "UULF" + channelId.dropFirst(2)
        for s in ["https://www.youtube.com/feeds/videos.xml?playlist_id=\(uploads)", "https://www.youtube.com/feeds/videos.xml?channel_id=\(channelId)"] {
            guard let res = try? await InnerTube.shared.anon.data(from: URL(string: s)!),
                  (res.1 as? HTTPURLResponse)?.statusCode == 200 else { continue }
            let p = RSSParser(channelId: channelId)
            let x = XMLParser(data: res.0)
            x.delegate = p
            if x.parse() { return p.out }
        }
        return []
    }

    func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        text = ""
        switch el {
        case "entry": cur = Video(id: "", title: "", channelId: channelId)
        case "author": inAuthor = true
        case "link": if let h = a["href"], h.contains("/shorts/") { cur?.id = "#short" }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }

    func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
        guard cur != nil else { return }
        switch el {
        case "yt:videoId": if cur?.id != "#short" { cur?.id = text }
        case "title": cur?.title = text
        case "name": if inAuthor { cur?.channel = text }
        case "author": inAuthor = false
        case "published": cur?.published = Self.iso.date(from: text)
        case "entry":
            if var v = cur, !v.id.isEmpty, v.id != "#short" {
                if let p = v.published { v.meta = ago(p) }
                out.append(v)
            }
            cur = nil
        default: break
        }
    }
}

/// Local YouTube state: follows, watch later, history, resume positions, and the cached feed.
@Observable final class TubeStore {
    static let shared = TubeStore()

    var follows: [Channel] { didSet { Disk.save(follows, "follows.json") } }
    var later: [Video] { didSet { Disk.save(later, "later.json") } }
    var history: [Video] { didSet { Disk.save(history, "history.json") } }
    var watched: Set<String> { didSet { Disk.save(watched, "watched.json") } }
    var progress: [String: Double] { didSet { saveProgressSoon() } }

    var feed: [Video] = Disk.load("feed.json", as: [Video].self) ?? []
    var feedUpdated: Date? = UserDefaults.standard.object(forKey: "feedUpdated") as? Date
    var feedLoading = false
    var signedIn = InnerTube.shared.signedIn
    /// Cookies are saved but YouTube says they no longer sign in.
    var sessionExpired = false
    var switching = false
    /// Selected channel (brand account) for home and subscriptions; nil = the account's main channel.
    var pageId: String? = InnerTube.shared.pageId
    var channelName: String? = UserDefaults.standard.string(forKey: "ytPageName")

    /// Switch the account's channel the way youtube.com does, then reload the feed.
    @MainActor func useChannel(_ i: InnerTube.Identity) async -> Bool {
        switching = true
        defer { switching = false }
        let want = i.id.isEmpty ? nil : i.id
        let ok = await YTWebSession.shared.switchChannel(to: want)
        if !ok { InnerTube.shared.pageId = want }   // fall back to the headers alone
        pageId = InnerTube.shared.pageId
        channelName = i.name
        UserDefaults.standard.set(i.name, forKey: "ytPageName")
        feed = []
        await refreshFeed()
        return ok
    }

    private init() {
        follows = Disk.load("follows.json", as: [Channel].self) ?? []
        later = Disk.load("later.json", as: [Video].self) ?? []
        history = Disk.load("history.json", as: [Video].self) ?? []
        watched = Disk.load("watched.json", as: Set<String>.self) ?? []
        progress = Disk.load("progress.json", as: [String: Double].self) ?? [:]
    }

    private var progressTask: Task<Void, Never>?
    private func saveProgressSoon() {
        progressTask?.cancel()
        progressTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            Disk.save(self.progress, "progress.json")
        }
    }

    func isFollowing(_ id: String?) -> Bool { follows.contains { $0.id == id } }
    func follow(_ c: Channel) {
        guard !isFollowing(c.id) else { return }
        follows.append(c)
        follows.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    func unfollow(_ id: String) { follows.removeAll { $0.id == id } }

    func isLater(_ id: String) -> Bool { later.contains { $0.id == id } }
    func toggleLater(_ v: Video) {
        if isLater(v.id) { later.removeAll { $0.id == v.id } } else { later.insert(v, at: 0) }
    }

    func addHistory(_ v: Video) {
        history.removeAll { $0.id == v.id }
        history.insert(v, at: 0)
        if history.count > 500 { history.removeLast(history.count - 500) }
    }

    func setWatched(_ id: String, _ on: Bool = true) {
        if on { watched.insert(id) } else { watched.remove(id) }
        if on { progress[id] = nil }
    }

    func signIn(cookies: [String: String]) {
        InnerTube.shared.cookies = cookies
        signedIn = InnerTube.shared.signedIn
        sessionExpired = false
        Task { @MainActor in
            await YTWebSession.shared.refresh()
            self.pageId = InnerTube.shared.pageId
        }
    }

    func signOut() {
        InnerTube.shared.cookies = [:]
        InnerTube.shared.pageId = nil
        pageId = nil; channelName = nil
        UserDefaults.standard.removeObject(forKey: "ytPageName")
        signedIn = false
        sessionExpired = false
        Task { @MainActor in await YTWebSession.shared.clear() }
    }

    /// Takeout subscriptions.csv: "Channel Id,Channel Url,Channel Title".
    func importTakeout(_ text: String) -> Int {
        var n = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let id = f.first, id.range(of: #"^UC[A-Za-z0-9_-]{22}$"#, options: .regularExpression) != nil else { continue }
            if !isFollowing(id) { follows.append(Channel(id: id, name: f.count > 2 ? f[2] : id)); n += 1 }
        }
        follows.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return n
    }

    /// Subscriptions feed: the account's feed (if signed in) followed by local follows' RSS uploads not already in it.
    func refreshFeed() async {
        feedLoading = true
        defer { feedLoading = false }
        let ids = follows.map(\.id)
        async let rss: [Video] = withTaskGroup(of: [Video].self) { g in
            for id in ids { g.addTask { await RSSParser.fetch(id) } }
            var all: [Video] = []
            for await l in g { all += l }
            return all.sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        }
        var acct: [Video] = []
        if signedIn {
            do { acct = try await InnerTube.shared.browse("FEsubscriptions").videos }
            catch { Log.add("subscriptions feed: \(error.localizedDescription)") }
        }
        let local = await rss
        let merged: [Video]
        if acct.isEmpty {
            merged = Array(local.prefix(300))
        } else {
            let seen = Set(acct.map(\.id))
            merged = acct + local.filter { !seen.contains($0.id) }.prefix(150)
        }
        if !merged.isEmpty || (ids.isEmpty && !signedIn) {
            feed = merged
            feedUpdated = Date()
            Disk.save(merged, "feed.json")
            UserDefaults.standard.set(feedUpdated, forKey: "feedUpdated")
        }
    }
}

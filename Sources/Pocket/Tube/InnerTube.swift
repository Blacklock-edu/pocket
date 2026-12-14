import Foundation
import CryptoKit

enum YTError: LocalizedError {
    case http(String, Int)
    case msg(String)
    var errorDescription: String? {
        switch self {
        case .http(let e, let c): return "\(e): HTTP \(c)"
        case .msg(let m): return m
        }
    }
}

/// Talks to YouTube's own API (InnerTube) directly from the phone. No server, no CORS, no userscript bridge.
///  - Anonymous calls (search, player, channel pages) use an ephemeral session that never sends account cookies.
///  - Account calls (home, subscriptions, watch history) send the saved cookies with a SAPISIDHASH header.
final class InnerTube {
    static let shared = InnerTube()

    static let defaultWebVersion = "2.20260708.00.00"
    /// youtube.com's current client version (read from the page by YTWebSession).
    var webVersion: String {
        get { UserDefaults.standard.string(forKey: "ytWebVersion") ?? Self.defaultWebVersion }
        set { UserDefaults.standard.set(newValue, forKey: "ytWebVersion") }
    }
    /// Which signed-in Google account in the cookie jar (X-Goog-AuthUser).
    var sessionIndex: Int {
        get { UserDefaults.standard.integer(forKey: "ytSessionIndex") }
        set { UserDefaults.standard.set(newValue, forKey: "ytSessionIndex") }
    }
    static let safariUA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    static let origin = "https://www.youtube.com"

    let anon: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c)
    }()

    var web: [String: Any] { ["clientName": "WEB", "clientVersion": webVersion, "hl": "en", "gl": "GB"] }
    var visionOS: [String: Any] {
        ["clientName": "VISIONOS", "clientVersion": "1.02", "deviceMake": "Apple", "deviceModel": "RealityDevice17,1",
         "userAgent": Self.safariUA, "osName": "visionOS", "osVersion": "26.5.23O471", "hl": "en", "gl": "GB"]
    }

    // MARK: account

    /// Cookie header for a signed-in YouTube session, stored in Application Support (never leaves the phone except to youtube.com).
    var cookies: [String: String] {
        get { Disk.load("account.json", as: [String: String].self) ?? [:] }
        set {
            Disk.save(newValue, "account.json")
            try? (Paths.support.appendingPathComponent("account.json") as NSURL)
                .setResourceValue(URLFileProtection.completeUntilFirstUserAuthentication, forKey: .fileProtectionKey)
        }
    }
    var signedIn: Bool { let c = cookies; return c["SAPISID"] != nil || c["__Secure-3PAPISID"] != nil }

    /// Which channel of the Google account to act as (brand-account page id); nil = the account's main channel.
    var pageId: String? {
        get { UserDefaults.standard.string(forKey: "ytPageId").flatMap { $0.isEmpty ? nil : $0 } }
        set { UserDefaults.standard.set(newValue ?? "", forKey: "ytPageId") }
    }

    struct Identity: Identifiable, Hashable {
        let id: String          // page id, "" for the main channel
        let name: String
        let handle: String
        let photo: URL?
    }

    /// Channels this Google account can switch to (YouTube's channel switcher).
    func identities() async throws -> [Identity] {
        let r = try await post("account/accounts_list", client: web,
                               body: ["requestType": "ACCOUNTS_LIST_REQUEST_TYPE_CHANNEL_SWITCHER",
                                      "callCircumstance": "SWITCHING_USERS_FULL"], auth: true, asPage: false)
        var seen = Set<String>()
        return r.all("accountItem").compactMap { a in
            let tokens = a["serviceEndpoint"]["selectActiveIdentityEndpoint"]["supportedTokens"].array
            var pid = tokens.first { $0["pageIdToken"].exists }?["pageIdToken"]["pageId"].string ?? ""
            if pid.isEmpty, let u = tokens.compactMap({ $0["accountSigninToken"]["signinUrl"].string }).first,
               let q = URLComponents(string: "https://www.youtube.com" + u)?.queryItems?.first(where: { $0.name == "pageid" })?.value {
                pid = q
            }
            guard seen.insert(pid).inserted else { return nil }
            return Identity(id: pid, name: a["accountName"].text, handle: a["channelHandle"].text,
                            photo: a["accountPhoto"]["thumbnails"][0]["url"].string.flatMap(URL.init(string:)))
        }
    }

    private func authHeaders(asPage: Bool = true) -> [String: String]? {
        let c = cookies
        guard let sapisid = c["SAPISID"] ?? c["__Secure-3PAPISID"] else { return nil }
        let ts = Int(Date().timeIntervalSince1970)
        let hash = Insecure.SHA1.hash(data: Data("\(ts) \(sapisid) \(Self.origin)".utf8)).map { String(format: "%02x", $0) }.joined()
        var h = [
            "Cookie": c.map { "\($0.key)=\($0.value)" }.joined(separator: "; "),
            "Authorization": "SAPISIDHASH \(ts)_\(hash)",
            "X-Origin": Self.origin, "Origin": Self.origin, "Referer": Self.origin + "/",
            "X-Goog-AuthUser": String(sessionIndex), "X-Youtube-Client-Name": "1", "X-Youtube-Client-Version": webVersion,
        ]
        if asPage, let p = pageId { h["X-Goog-PageId"] = p }
        return h
    }

    /// Parses a Netscape cookies.txt (as exported by yt-dlp or a browser extension) into youtube.com cookies.
    static func parseCookiesTxt(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = String(raw)
            if line.hasPrefix("#HttpOnly_") { line.removeFirst("#HttpOnly_".count) }
            if line.hasPrefix("#") || line.isEmpty { continue }
            let f = line.components(separatedBy: "\t")
            guard f.count >= 7, f[0].hasSuffix("youtube.com") else { continue }
            out[f[5]] = f[6]
        }
        return out
    }

    /// Google rotates login cookies in responses; keep the new values (deletions are ignored).
    private func keepRotatedCookies(_ http: HTTPURLResponse) {
        let fields = http.allHeaderFields.reduce(into: [String: String]()) { d, kv in
            if let k = kv.key as? String, let v = kv.value as? String { d[k] = v }
        }
        let set = HTTPCookie.cookies(withResponseHeaderFields: fields, for: URL(string: Self.origin)!)
            .filter { ($0.expiresDate ?? .distantFuture) > Date() && !$0.value.isEmpty }
        guard !set.isEmpty else { return }
        var c = cookies
        var changed = false
        for k in set where c[k.name] != k.value { c[k.name] = k.value; changed = true }
        if changed { cookies = c }
    }

    // MARK: transport

    func post(_ endpoint: String, client: [String: Any], body: [String: Any], auth: Bool = false, asPage: Bool = true) async throws -> JV {
        var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.safariUA, forHTTPHeaderField: "User-Agent")
        var ctx: [String: Any] = ["client": client]
        if auth {
            guard let h = authHeaders(asPage: asPage) else { throw YTError.msg("Not signed in") }
            for (k, v) in h { req.setValue(v, forHTTPHeaderField: k) }
            var user: [String: Any] = ["lockedSafetyMode": false]
            if asPage, let p = pageId { user["onBehalfOfUser"] = p }
            ctx["user"] = user
        }
        var payload = body
        payload["context"] = ctx
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, resp) = try await anon.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if auth, let http = resp as? HTTPURLResponse { keepRotatedCookies(http) }
        guard code == 200 else {
            if auth && (code == 401 || code == 403) { Log.add("\(endpoint): auth rejected (\(code))") }
            throw YTError.http(endpoint, code)
        }
        return JV(data: data)
    }

    func get(_ url: URL) async throws -> String {
        var req = URLRequest(url: url)
        req.setValue(Self.safariUA, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await anon.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw YTError.http(url.host ?? "get", code) }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: visitor id (needed by the visionOS player client)

    private func visitorData() async throws -> String {
        let d = UserDefaults.standard
        if let v = d.string(forKey: "vd"), Date().timeIntervalSince1970 - d.double(forKey: "vdAt") < 12 * 3600 { return v }
        var v: String?
        if let r = try? await post("visitor_id", client: web, body: [:]) { v = r["responseContext"]["visitorData"].string }
        if v == nil, let html = try? await get(URL(string: "https://www.youtube.com/")!) {
            if let r = html.range(of: #""VISITOR_DATA":"([^"]+)""#, options: .regularExpression) {
                v = String(html[r]).replacingOccurrences(of: "\"VISITOR_DATA\":\"", with: "").replacingOccurrences(of: "\"", with: "")
            }
        }
        guard let v else { throw YTError.msg("Couldn't get a visitor id from YouTube") }
        d.set(v, forKey: "vd"); d.set(Date().timeIntervalSince1970, forKey: "vdAt")
        return v
    }

    // MARK: playback

    func stream(_ id: String) async throws -> Stream {
        let vd = try await visitorData()
        var client = visionOS
        client["visitorData"] = vd
        let r = try await post("player", client: client, body: ["videoId": id, "contentCheckOk": true, "racyCheckOk": true])
        let ps = r["playabilityStatus"]
        guard let h = r["streamingData"]["hlsManifestUrl"].string, let url = URL(string: h) else {
            if ps["status"].string == "LOGIN_REQUIRED" { UserDefaults.standard.removeObject(forKey: "vd") }
            throw YTError.msg(ps["reason"].string ?? ps["status"].string ?? "No stream for this video")
        }
        let vd2 = r["videoDetails"]
        return Stream(hls: url, title: vd2["title"].string ?? "", author: vd2["author"].string ?? "",
                      channelId: vd2["channelId"].string, length: vd2["lengthSeconds"].double ?? 0,
                      isLive: (vd2["isLiveContent"].v as? Bool ?? false) && (vd2["isLive"].v as? Bool ?? false))
    }

    /// URL of the audio-only (AAC-LC preferred) rendition inside an HLS master playlist.
    func audioPlaylist(_ master: URL) async throws -> URL {
        let text = try await get(master)
        let lines = text.components(separatedBy: .newlines)
        let lcGroups = lines.filter { $0.hasPrefix("#EXT-X-STREAM-INF") && $0.contains("mp4a.40.2") }
            .compactMap { Self.attr($0, "AUDIO") }
        let media = lines.filter { $0.hasPrefix("#EXT-X-MEDIA") && $0.contains("TYPE=AUDIO") }
        let pick = media.first { l in lcGroups.contains { l.contains("GROUP-ID=\"\($0)\"") } } ?? media.last
        guard let uri = pick.flatMap({ Self.attr($0, "URI") }), let u = URL(string: uri, relativeTo: master) else {
            throw YTError.msg("No audio-only stream")
        }
        return u.absoluteURL
    }

    private static func attr(_ line: String, _ name: String) -> String? {
        guard let r = line.range(of: name + "=\"") else { return nil }
        let rest = line[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    // MARK: lists

    func search(_ q: String, token: String? = nil) async throws -> Page {
        let body: [String: Any] = token.map { ["continuation": $0] } ?? ["query": q, "params": "EgIQAQ=="]
        return Self.page(try await post("search", client: web, body: body))
    }

    /// Home ("what to watch") or subscriptions feed of the signed-in account.
    func browse(_ browseId: String, token: String? = nil) async throws -> Page {
        let body: [String: Any] = token.map { ["continuation": $0] } ?? ["browseId": browseId]
        return Self.page(try await post("browse", client: web, body: body, auth: true))
    }

    func channel(_ id: String, token: String? = nil) async throws -> (name: String, avatar: URL?, page: Page) {
        let body: [String: Any] = token.map { ["continuation": $0] } ?? ["browseId": id, "params": "EgZ2aWRlb3PyBgQKAjoA"]
        let r = try await post("browse", client: web, body: body)
        let md = r["metadata"]["channelMetadataRenderer"]
        let avatar = md["avatar"]["thumbnails"].array.last?["url"].string.flatMap(URL.init(string:))
        var p = Self.page(r)
        let name = md["title"].string ?? ""
        for i in p.videos.indices where p.videos[i].channel.isEmpty { p.videos[i].channel = name; p.videos[i].channelId = id }
        return (name, avatar, p)
    }

    /// Accepts @handle, a channel URL, a UC… id, or a bare handle.
    func resolveChannel(_ input: String) async throws -> Channel {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.range(of: #"^UC[A-Za-z0-9_-]{22}$"#, options: .regularExpression) != nil {
            let c = try await channel(t)
            return Channel(id: t, name: c.name.isEmpty ? t : c.name)
        }
        let url = t.hasPrefix("http") ? t : "https://www.youtube.com/" + (t.hasPrefix("@") ? t : "@" + t)
        let r = try await post("navigation/resolve_url", client: web, body: ["url": url])
        guard let id = r["endpoint"]["browseEndpoint"]["browseId"].string, id.hasPrefix("UC") else {
            throw YTError.msg("Couldn't find that channel")
        }
        let c = try await channel(id)
        return Channel(id: id, name: c.name.isEmpty ? id : c.name)
    }

    // MARK: watch page

    func watch(_ id: String) async throws -> WatchInfo {
        let r = try await post("next", client: web, body: ["videoId": id], auth: signedIn)
        var w = WatchInfo()
        let contents = r["contents"]["twoColumnWatchNextResults"]["results"]["results"]["contents"]
        if let p = contents.first("videoPrimaryInfoRenderer") {
            w.title = p["title"].text
            w.views = p["viewCount"]["videoViewCountRenderer"]["viewCount"].text
            w.date = p["dateText"].text
        }
        if let s = contents.first("videoSecondaryInfoRenderer") {
            let o = s["owner"]["videoOwnerRenderer"]
            w.channel = o["title"].text
            w.channelId = o["navigationEndpoint"]["browseEndpoint"]["browseId"].string
            w.avatar = o["thumbnail"]["thumbnails"].array.last?["url"].string.flatMap(URL.init(string:))
            w.subscribers = o["subscriberCountText"].text
            w.description = s["attributedDescription"]["content"].string ?? s["description"].text
        }
        // Chapters: the player bar's chapter list, falling back to the description's key moments.
        w.chapters = r.all("chapterRenderer").map { Chapter(title: $0["title"].text, start: ($0["timeRangeStartMillis"].double ?? 0) / 1000) }
        if w.chapters.isEmpty {
            w.chapters = r.all("macroMarkersListItemRenderer").compactMap {
                guard let s = $0["onTap"]["watchEndpoint"]["startTimeSeconds"].double else { return nil }
                return Chapter(title: $0["title"].text, start: s)
            }
        }
        var seen = Set<String>()
        w.chapters = w.chapters.filter { seen.insert("\($0.start)").inserted }
        w.related = Self.videos(in: r["contents"]["twoColumnWatchNextResults"]["secondaryResults"]).filter { $0.id != id }
        for sec in contents.all("itemSectionRenderer") where sec["sectionIdentifier"].string == "comment-item-section" {
            w.commentsToken = sec.first("continuationCommand")?["token"].string
        }
        w.commentCount = contents.first("commentsEntryPointHeaderRenderer")?["commentCount"].text ?? ""
        return w
    }

    /// One page of comments, plus the next-page token and (on the first page) the "Newest first" token.
    func comments(_ token: String) async throws -> (items: [Comment], next: String?, newest: String?) {
        let r = try await post("next", client: web, body: ["continuation": token])
        var out: [Comment] = []
        for e in r.all("commentEntityPayload") {
            let p = e["properties"], a = e["author"], t = e["toolbar"]
            out.append(Comment(author: a["displayName"].string ?? "", text: p["content"]["content"].string ?? "",
                               when: p["publishedTime"].string ?? "", likes: t["likeCountNotliked"].string ?? "",
                               replies: t["replyCount"].string ?? "",
                               avatar: a["avatarThumbnailUrl"].string.flatMap(URL.init(string:))))
        }
        if out.isEmpty { // older layout
            for c in r.all("commentRenderer") {
                out.append(Comment(author: c["authorText"].text, text: c["contentText"].text, when: c["publishedTimeText"].text,
                                   likes: c["voteCount"].text, replies: c["replyCount"].int.map(String.init) ?? "",
                                   avatar: c["authorThumbnail"]["thumbnails"].array.last?["url"].string.flatMap(URL.init(string:))))
            }
        }
        // The page's own "load more" token lives in the last continuationItemRenderer of the items list.
        let next = r.all("continuationItemRenderer").last.flatMap { $0.first("continuationCommand")?["token"].string }
        let newest = r.first("sortFilterSubMenuRenderer")?["subMenuItems"][1]["serviceEndpoint"]["continuationCommand"]["token"].string
        return (out, next, newest)
    }

    /// Adds the video to the account's YouTube watch history (keeps the home page recommendations in sync).
    func markWatched(_ id: String) async {
        guard signedIn else { return }
        do {
            let r = try await post("player", client: web, body: ["videoId": id], auth: true)
            guard let base = r["playbackTracking"]["videostatsPlaybackUrl"]["baseUrl"].string,
                  var comps = URLComponents(string: base) else { return }
            let cpn = String((0..<16).map { _ in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_".randomElement()! })
            var items = comps.queryItems ?? []
            items += [.init(name: "ver", value: "2"), .init(name: "cpn", value: cpn), .init(name: "cmt", value: "0"),
                      .init(name: "el", value: "detailpage"), .init(name: "fs", value: "0")]
            comps.queryItems = items
            guard let u = comps.url, let h = authHeaders() else { return }
            var req = URLRequest(url: u)
            for (k, v) in h { req.setValue(v, forHTTPHeaderField: k) }
            req.setValue(Self.safariUA, forHTTPHeaderField: "User-Agent")
            let (_, resp) = try await anon.data(for: req)
            Log.add("history sync \(id): \((resp as? HTTPURLResponse)?.statusCode ?? 0)")
        } catch {
            Log.add("history sync failed: \(error.localizedDescription)")
        }
    }

    // MARK: parsing

    static func page(_ r: JV) -> Page {
        let token = r.all("continuationItemRenderer").last.flatMap { $0.first("continuationCommand")?["token"].string }
        return Page(videos: videos(in: r), token: token)
    }

    /// Pulls videos out of any response: classic videoRenderer/compactVideoRenderer and the newer lockupViewModel. Shorts are dropped.
    static func videos(in r: JV) -> [Video] {
        var out: [Video] = []
        var seen = Set<String>()
        func add(_ v: Video?) { if let v, !v.id.isEmpty, seen.insert(v.id).inserted { out.append(v) } }

        // Collect in document order by walking once for any of the renderer keys.
        var nodes: [(String, JV)] = []
        collect(r.v, ["videoRenderer", "compactVideoRenderer", "gridVideoRenderer", "lockupViewModel"], &nodes)
        for (k, n) in nodes {
            if k == "lockupViewModel" { add(lockup(n)) } else { add(renderer(n)) }
        }
        return out
    }

    private static func collect(_ o: Any?, _ keys: Set<String>, _ out: inout [(String, JV)]) {
        if let a = o as? [Any] {
            for x in a { collect(x, keys, &out) }
        } else if let d = o as? [String: Any] {
            for k in d.keys.sorted() {
                if keys.contains(k) { out.append((k, JV(d[k]))) } else { collect(d[k], keys, &out) }
            }
        }
    }

    private static func renderer(_ v: JV) -> Video? {
        guard let id = v["videoId"].string else { return nil }
        let url = v["navigationEndpoint"]["commandMetadata"]["webCommandMetadata"]["url"].string ?? ""
        if url.contains("/shorts/") { return nil }
        let owner = v["ownerText"].exists ? v["ownerText"] : (v["shortBylineText"].exists ? v["shortBylineText"] : v["longBylineText"])
        let length = v["lengthText"].text.isEmpty
            ? (v.first("thumbnailOverlayTimeStatusRenderer")?["text"].text ?? "") : v["lengthText"].text
        if length.uppercased() == "SHORTS" { return nil }
        let meta = [v["viewCountText"].text.isEmpty ? v["shortViewCountText"].text : v["viewCountText"].text, v["publishedTimeText"].text]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return Video(id: id, title: v["title"].text, channel: owner.text,
                     channelId: owner["runs"][0]["navigationEndpoint"]["browseEndpoint"]["browseId"].string,
                     length: length, meta: meta)
    }

    private static func lockup(_ v: JV) -> Video? {
        guard let id = v["contentId"].string, v["contentType"].string == "LOCKUP_CONTENT_TYPE_VIDEO" else { return nil }
        let md = v["metadata"]["lockupMetadataViewModel"]
        let rows = md["metadata"]["contentMetadataViewModel"]["metadataRows"].array
            .map { $0["metadataParts"].array.map { $0["text"]["content"].string ?? "" }.filter { !$0.isEmpty } }
        let badges = v["contentImage"].all("thumbnailBadgeViewModel").compactMap { $0["text"].string }
        if badges.contains(where: { $0.uppercased() == "SHORTS" }) { return nil }
        let length = badges.first { $0.range(of: #"^\d+(:\d+)+$"#, options: .regularExpression) != nil } ?? (badges.first ?? "")
        let channelId = md.all("browseId").compactMap(\.string).first { $0.hasPrefix("UC") }
        return Video(id: id, title: md["title"]["content"].string ?? "", channel: rows.first?.first ?? "",
                     channelId: channelId, length: length, meta: rows.dropFirst().flatMap { $0 }.joined(separator: " · "))
    }
}

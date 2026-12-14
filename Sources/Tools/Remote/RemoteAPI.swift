import Foundation
import Observation

/// A computer running claude-remote (server.js), reached over Tailscale.
/// Over `tailscale serve` the server trusts your tailnet identity, so the token is usually empty.
struct RHost: Codable, Hashable, Identifiable {
    var url: String
    var token: String
    var name: String
    var id: String { url }
}

struct RSession: Decodable, Hashable, Identifiable {
    let name: String
    let attached: Int
    let activity: Double
    let cmd: String
    let cwd: String
    var id: String { name }
}

@Observable final class RemoteHosts {
    var hosts: [RHost] { didSet { save() } }

    init() {
        hosts = UserDefaults.standard.data(forKey: "cr.hosts").flatMap { try? JSONDecoder().decode([RHost].self, from: $0) } ?? []
    }
    private func save() { if let d = try? JSONEncoder().encode(hosts) { UserDefaults.standard.set(d, forKey: "cr.hosts") } }

    struct APIError: LocalizedError { let errorDescription: String? }

    static func call<T: Decodable>(_ h: RHost, _ path: String, method: String = "GET", body: [String: String]? = nil,
                                   timeout: TimeInterval = 6) async throws -> T {
        guard let url = URL(string: h.url + path) else { throw APIError(errorDescription: "bad URL") }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        if !h.token.isEmpty { req.setValue("Bearer " + h.token, forHTTPHeaderField: "Authorization") }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { req.httpBody = try JSONEncoder().encode(body) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(code) {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIError(errorDescription: msg ?? (code == 401 ? "Not authorised (token or tailnet login)" : "HTTP \(code)"))
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    struct Info: Decodable { let name: String }
    struct Peers: Decodable { let peers: [String] }
    struct Sessions: Decodable { let name: String?; let sessions: [RSession] }
    struct OK: Decodable { let ok: Bool? }

    /// Accepts "https://host", "host.tailnet.ts.net" or a pairing link "https://host/#t=TOKEN".
    static func parse(_ s: String) -> (url: String, token: String)? {
        var str = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !str.isEmpty else { return nil }
        if !str.contains("://") { str = "https://" + str }
        guard var c = URLComponents(string: str), c.host != nil else { return nil }
        var token = ""
        if let f = c.fragment, f.hasPrefix("t=") { token = String(f.dropFirst(2)) }
        c.fragment = nil; c.path = ""; c.query = nil
        guard let u = c.string else { return nil }
        return (u, token)
    }

    func add(url: String, token: String) async throws {
        let probe = RHost(url: url, token: token, name: url)
        let info: Info = try await Self.call(probe, "/api/info", timeout: 4)
        hosts.removeAll { $0.url == url }
        hosts.append(RHost(url: url, token: token, name: info.name))
    }

    /// Adds every other online computer of yours running claude-remote (via /api/peers).
    func discover() async {
        for h in hosts {
            guard let p: Peers = try? await Self.call(h, "/api/peers") else { continue }
            for url in p.peers where !hosts.contains(where: { $0.url == url }) {
                try? await add(url: url, token: "")
            }
        }
    }
}

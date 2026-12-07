import Foundation

/// Loose read-only view over JSONSerialization output, for digging through InnerTube responses.
struct JV {
    let v: Any?
    init(_ v: Any?) { self.v = v }
    init(data: Data) { v = try? JSONSerialization.jsonObject(with: data) }

    subscript(_ k: String) -> JV { JV((v as? [String: Any])?[k]) }
    subscript(_ i: Int) -> JV {
        guard let a = v as? [Any], a.indices.contains(i) else { return JV(nil) }
        return JV(a[i])
    }

    var exists: Bool { v != nil && !(v is NSNull) }
    var string: String? { v as? String }
    var array: [JV] { (v as? [Any])?.map(JV.init) ?? [] }
    var dict: [String: Any]? { v as? [String: Any] }
    var int: Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) }
        return nil
    }
    var double: Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// Text from the many shapes YouTube uses: {simpleText}, {runs:[{text}]}, {content}, or a plain string.
    var text: String {
        if let s = v as? String { return s }
        if let s = self["simpleText"].string { return s }
        if let runs = self["runs"].v as? [Any] { return runs.compactMap { ($0 as? [String: Any])?["text"] as? String }.joined() }
        if let s = self["content"].string { return s }
        return ""
    }

    /// Every value stored under `key`, anywhere below this node (does not descend into matches).
    func all(_ key: String) -> [JV] {
        var out: [JV] = []
        JV.walk(v, key, &out)
        return out
    }

    func first(_ key: String) -> JV? { all(key).first }

    private static func walk(_ o: Any?, _ key: String, _ out: inout [JV]) {
        if let a = o as? [Any] {
            for x in a { walk(x, key, &out) }
        } else if let d = o as? [String: Any] {
            // Sorted so the traversal is deterministic; arrays (where order matters) keep their order.
            for k in d.keys.sorted() {
                if k == key { out.append(JV(d[k])) } else { walk(d[k], key, &out) }
            }
        }
    }
}

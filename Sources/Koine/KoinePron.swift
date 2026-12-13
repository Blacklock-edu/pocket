import Foundation

/// Greek pronunciation: polytonic → monotonic (for TTS) and rule-based IPA.
enum PronSystem: String, Codable, CaseIterable { case modern, erasmian }

enum KoinePron {
    private static let acute: Unicode.Scalar = "\u{301}", grave: Unicode.Scalar = "\u{300}", circ: Unicode.Scalar = "\u{342}"
    private static let smooth: Unicode.Scalar = "\u{313}", rough: Unicode.Scalar = "\u{314}", isub: Unicode.Scalar = "\u{345}"
    private static let dia: Unicode.Scalar = "\u{308}", macron: Unicode.Scalar = "\u{304}", breve: Unicode.Scalar = "\u{306}"

    /// Polytonic → modern monotonic spelling (what Greek TTS voices expect).
    static func toMonotonic(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for u in s.decomposedStringWithCanonicalMapping.unicodeScalars {
            if [smooth, rough, isub, macron, breve].contains(u) { continue }
            if u == grave || u == circ { out.append(acute); continue }
            if "’ʼ'᾽".unicodeScalars.contains(u) { continue }
            out.append(u)
        }
        return String(out).precomposedStringWithCanonicalMapping
    }

    private struct L { var c: Character; var stress = false; var dia = false; var rough = false }
    private struct P { var s: String; var v: Bool; var stress = false }

    private static func letters(_ word: String) -> [L] {
        var out: [L] = []
        for u in word.decomposedStringWithCanonicalMapping.lowercased().unicodeScalars {
            if (0x300...0x36F).contains(u.value) || u == circ || u == isub {
                guard !out.isEmpty else { continue }
                if u == acute || u == grave || u == circ { out[out.count - 1].stress = true }
                else if u == dia { out[out.count - 1].dia = true }
                else if u == rough { out[out.count - 1].rough = true }
            } else if (0x3B1...0x3C9).contains(u.value) {
                let ch = Character(u)
                out.append(L(c: ch == "ς" ? "σ" : ch))
            }
        }
        return out
    }

    private static let vowels: Set<Character> = Set("αεηιουω")
    private static let voiceless: Set<Character> = Set("θκξπστφχψ")
    private static let voicedC: Set<Character> = Set("βγδζλμνρ")

    private static func modernPhones(_ L: [L]) -> [P] {
        var P: [P] = []
        func at(_ i: Int) -> Character? { i < L.count ? L[i].c : nil }
        func front(_ i: Int) -> Bool {
            guard let a = at(i) else { return false }
            if "εηιυ".contains(a) { return true }
            return (a == "α" || a == "ο") && at(i + 1) == "ι" && !L[i + 1].dia
        }
        var i = 0
        while i < L.count {
            defer { i += 1 }
            let a = L[i].c, b = at(i + 1)
            let nb: L? = i + 1 < L.count ? L[i + 1] : nil
            if vowels.contains(a) {
                if let nb, !nb.dia, let b {
                    let st = L[i].stress || nb.stress
                    if b == "ι" && "αεου".contains(a) { P.append(.init(s: a == "α" ? "e" : "i", v: true, stress: st)); i += 1; continue }
                    if a == "ο" && b == "υ" { P.append(.init(s: "u", v: true, stress: st)); i += 1; continue }
                    if b == "υ" && "αεη".contains(a) {
                        let next = at(i + 2)
                        let v = a == "α" ? "a" : a == "ε" ? "e" : "i"
                        P.append(.init(s: v + (next == nil || voiceless.contains(next!) ? "f" : "v"), v: true, stress: st))
                        i += 1; continue
                    }
                }
                let m: [Character: String] = ["α": "a", "ε": "e", "η": "i", "ι": "i", "ο": "o", "υ": "i", "ω": "o"]
                P.append(.init(s: m[a]!, v: true, stress: L[i].stress))
                continue
            }
            let initial = i == 0
            let two = b.map { String(a) + String($0) } ?? ""
            let multi = ["γγ": "ŋɡ", "γχ": "ŋx", "γξ": "ŋks", "τζ": "dz", "τσ": "ts"]
            if let m = multi[two] { P.append(.init(s: m, v: false)); i += 1; continue }
            if two == "γκ" { P.append(.init(s: initial ? "ɡ" : "ŋɡ", v: false)); i += 1; continue }
            if two == "μπ" { P.append(.init(s: initial ? "b" : "mb", v: false)); i += 1; continue }
            if two == "ντ" { P.append(.init(s: initial ? "d" : "nd", v: false)); i += 1; continue }
            if a == b { continue } // geminates are pronounced single
            switch a {
            case "γ": P.append(.init(s: front(i + 1) ? "ʝ" : "ɣ", v: false))
            case "κ": P.append(.init(s: front(i + 1) ? "c" : "k", v: false))
            case "χ": P.append(.init(s: front(i + 1) ? "ç" : "x", v: false))
            case "σ": P.append(.init(s: b.map { voicedC.contains($0) } == true ? "z" : "s", v: false))
            default:
                let m: [Character: String] = ["β": "v", "δ": "ð", "ζ": "z", "θ": "θ", "λ": "l", "μ": "m", "ν": "n",
                                              "ξ": "ks", "π": "p", "ρ": "r", "τ": "t", "φ": "f", "ψ": "ps"]
                P.append(.init(s: m[a] ?? String(a), v: false))
            }
        }
        return P
    }

    private static func erasmianPhones(_ L: [L]) -> [P] {
        var P: [P] = []
        let simple: [Character: String] = ["α": "a", "β": "b", "γ": "ɡ", "δ": "d", "ε": "e", "ζ": "dz", "η": "ɛː", "θ": "θ",
                                           "ι": "i", "κ": "k", "λ": "l", "μ": "m", "ν": "n", "ξ": "ks", "ο": "o", "π": "p",
                                           "ρ": "r", "σ": "s", "τ": "t", "υ": "y", "φ": "f", "χ": "x", "ψ": "ps", "ω": "ɔː"]
        let diph = ["αι": "ai̯", "ει": "ei̯", "οι": "oi̯", "υι": "yi̯", "ου": "uː", "αυ": "au̯", "ευ": "eu̯", "ηυ": "ɛːu̯"]
        var i = 0
        while i < L.count {
            defer { i += 1 }
            let a = L[i].c
            let nb: L? = i + 1 < L.count ? L[i + 1] : nil
            if i == 0 && (L[0].rough || nb?.rough == true) && vowels.contains(a) { P.append(.init(s: "h", v: false)) }
            if let nb, !nb.dia, let d = diph[String(a) + String(nb.c)] {
                P.append(.init(s: d, v: true, stress: L[i].stress || nb.stress)); i += 1; continue
            }
            if a == "γ", let nb, "γκχξ".contains(nb.c) { P.append(.init(s: "ŋ", v: false)); continue }
            P.append(.init(s: simple[a] ?? String(a), v: vowels.contains(a), stress: L[i].stress))
        }
        return P
    }

    private static func render(_ P: [P]) -> String {
        let nv = P.filter(\.v).count
        let si = nv > 1 ? (P.firstIndex { $0.v && $0.stress } ?? -1) : -1
        if si < 0 { return P.map(\.s).joined() }
        var on = si
        while on > 0 && !P[on - 1].v && si - on < 2 { on -= 1 }
        return P[..<on].map(\.s).joined() + "ˈ" + P[on...].map(\.s).joined()
    }

    static func ipaWord(_ word: String, _ sys: PronSystem) -> String {
        let L = letters(word)
        return render(sys == .modern ? modernPhones(L) : erasmianPhones(L))
    }

    static func ipa(_ text: String, _ sys: PronSystem) -> String {
        text.split(whereSeparator: \.isWhitespace).map { ipaWord(String($0), sys) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

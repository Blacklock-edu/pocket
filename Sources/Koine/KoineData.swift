import Foundation

struct KForm: Decodable { let w: String; let p: String; let n: Int }

struct KWord: Decodable, Identifiable, Hashable {
    let id: Int
    let lemma: String
    let gloss: String
    let pos: String
    let freq: Int
    let forms: [KForm]
    static func == (a: KWord, b: KWord) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Token: surface text, lemma rank (= KWord.id), pos, parse code. Stored as a JSON array.
struct KToken: Decodable {
    let surf: String, rank: Int, pos: String, parse: String
    init(from d: Decoder) throws {
        var c = try d.unkeyedContainer()
        surf = try c.decode(String.self)
        rank = try c.decode(Int.self)
        pos = try c.decode(String.self)
        parse = try c.decode(String.self)
    }
}

struct KVerse: Decodable { let ref: String; let maxRank: Int; let t: [KToken] }

enum KoineData {
    static let ntTokens = 137_554 // MorphGNT token count
    static let root = Bundle.main.resourceURL!.appendingPathComponent("Koine")

    nonisolated(unsafe) static var vocab: [KWord] = []
    nonisolated(unsafe) static var verses: [KVerse] = []

    static func load() async throws {
        if !vocab.isEmpty { return }
        let (v, vs) = try await Task.detached(priority: .userInitiated) {
            let dec = JSONDecoder()
            let v = try dec.decode([KWord].self, from: Data(contentsOf: root.appendingPathComponent("data/vocab.json")))
            let vs = try dec.decode([KVerse].self, from: Data(contentsOf: root.appendingPathComponent("data/verses.json")))
            return (v, vs)
        }.value
        vocab = v
        verses = vs
    }

    /// First 3 senses of a gloss, for compact answer choices.
    static func shortGloss(_ g: String) -> String {
        g.split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .prefix(3).joined(separator: ", ")
    }

    /// Lemma without MorphGNT's optional-letter notation, e.g. οὕτω(ς) → οὕτως
    static func cleanLemma(_ l: String) -> String {
        l.replacingOccurrences(of: #"\((.)\)$"#, with: "$1", options: .regularExpression)
    }

    // MorphGNT POS + parse codes → readable labels.
    static let posNames: [String: String] = [
        "A-": "adjective", "C-": "conjunction", "D-": "adverb", "I-": "interjection", "N-": "noun",
        "P-": "preposition", "RA": "article", "RD": "demonstrative", "RI": "interrogative/indefinite",
        "RP": "personal pronoun", "RR": "relative pronoun", "V-": "verb", "X-": "particle",
    ]
    static let fields: [[Character: String]] = [
        ["1": "1st", "2": "2nd", "3": "3rd"],
        ["P": "present", "I": "imperfect", "F": "future", "A": "aorist", "X": "perfect", "Y": "pluperfect"],
        ["A": "active", "M": "middle", "P": "passive"],
        ["I": "indicative", "D": "imperative", "S": "subjunctive", "O": "optative", "N": "infinitive", "P": "participle"],
        ["N": "nominative", "G": "genitive", "D": "dative", "A": "accusative", "V": "vocative"],
        ["S": "singular", "P": "plural"],
        ["M": "masculine", "F": "feminine", "N": "neuter"],
        ["C": "comparative", "S": "superlative"],
    ]
    static func posLabel(_ p: String) -> String { posNames[p] ?? p }
    static func parseLabel(_ code: String) -> String {
        code.enumerated().compactMap { i, ch in i < fields.count ? fields[i][ch] : nil }.joined(separator: " ")
    }
}

import Foundation
import Observation

let NN = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
func noteName(_ m: Int) -> String { NN[((m % 12) + 12) % 12] + String(Int(floor(Double(m) / 12)) - 1) }

struct EarItem: Identifiable { let id: String; let label: String; var sub = ""; var semis = 0; var ints: [Int] = [] }

enum EarMode: String, CaseIterable, Codable, CodingKeyRepresentable, Identifiable {
    case notes, intervals, chords, scales
    var id: String { rawValue }

    var label: String { rawValue.capitalized }
    var noun: String { String(rawValue.dropLast()) }
    var ask: String {
        switch self {
        case .notes: "Which note is this?"
        case .intervals: "Which interval is this?"
        case .chords: "Which chord quality is this?"
        case .scales: "Which scale is this?"
        }
    }

    var items: [EarItem] {
        switch self {
        case .notes: return NN.enumerated().map { EarItem(id: String($0.offset), label: $0.element) }
        case .intervals:
            let raw: [(String, String, Int)] = [("m2", "Minor 2nd", 1), ("M2", "Major 2nd", 2), ("m3", "Minor 3rd", 3), ("M3", "Major 3rd", 4), ("P4", "Perfect 4th", 5),
                    ("TT", "Tritone", 6), ("P5", "Perfect 5th", 7), ("m6", "Minor 6th", 8), ("M6", "Major 6th", 9), ("m7", "Minor 7th", 10),
                    ("M7", "Major 7th", 11), ("P8", "Octave", 12)]
            return raw.map { t -> EarItem in EarItem(id: t.0, label: t.1, sub: "\(t.0) · \(t.2) st", semis: t.2) }
        case .chords:
            let raw: [(String, String, [Int])] = [("maj", "Major", [0, 4, 7]), ("min", "Minor", [0, 3, 7]), ("dim", "Diminished", [0, 3, 6]), ("aug", "Augmented", [0, 4, 8]),
                    ("sus2", "Sus2", [0, 2, 7]), ("sus4", "Sus4", [0, 5, 7]), ("dom7", "Dominant 7", [0, 4, 7, 10]), ("maj7", "Major 7", [0, 4, 7, 11]),
                    ("min7", "Minor 7", [0, 3, 7, 10]), ("m7b5", "Half-diminished", [0, 3, 6, 10]), ("dim7", "Diminished 7", [0, 3, 6, 9])]
            return raw.map { t -> EarItem in EarItem(id: t.0, label: t.1, sub: t.2.map { String($0) }.joined(separator: "-"), ints: t.2) }
        case .scales:
            let raw: [(String, String, [Int])] = [("major", "Major", [0, 2, 4, 5, 7, 9, 11, 12]), ("nmin", "Natural minor", [0, 2, 3, 5, 7, 8, 10, 12]),
                    ("majp", "Major pentatonic", [0, 2, 4, 7, 9, 12]), ("minp", "Minor pentatonic", [0, 3, 5, 7, 10, 12]),
                    ("hmin", "Harmonic minor", [0, 2, 3, 5, 7, 8, 11, 12]), ("mmin", "Melodic minor", [0, 2, 3, 5, 7, 9, 11, 12]),
                    ("dor", "Dorian", [0, 2, 3, 5, 7, 9, 10, 12]), ("mix", "Mixolydian", [0, 2, 4, 5, 7, 9, 10, 12]),
                    ("lyd", "Lydian", [0, 2, 4, 6, 7, 9, 11, 12]), ("phr", "Phrygian", [0, 1, 3, 5, 7, 8, 10, 12]),
                    ("blues", "Blues", [0, 3, 5, 6, 7, 10, 12]), ("loc", "Locrian", [0, 1, 3, 5, 6, 8, 10, 12])]
            return raw.map { t -> EarItem in EarItem(id: t.0, label: t.1, sub: "\(t.2.count - 1) notes", ints: t.2) }
        }
    }

    var levels: [[String]] {
        let l: [[String]]
        switch self {
        case .notes: l = [["0", "7"], ["0", "4", "7"], ["0", "2", "4", "7", "9"], ["0", "2", "4", "5", "7", "9", "11"],
                             ["0", "2", "4", "5", "6", "7", "9", "10", "11"], (0..<12).map(String.init)]
        case .intervals: l = [["P4", "P5", "P8"], ["m3", "M3", "P4", "P5", "P8"], ["M2", "m3", "M3", "P4", "P5", "M6", "P8"],
                                 ["m2", "M2", "m3", "M3", "P4", "P5", "m6", "M6", "P8"], ["m2", "M2", "m3", "M3", "P4", "P5", "m6", "M6", "m7", "M7", "P8"],
                                 ["m2", "M2", "m3", "M3", "P4", "TT", "P5", "m6", "M6", "m7", "M7", "P8"]]
        case .chords: l = [["maj", "min"], ["maj", "min", "dim", "aug"], ["maj", "min", "dim", "aug", "sus2", "sus4"],
                              ["maj", "min", "dim", "aug", "sus4", "dom7", "maj7"], ["maj", "min", "dim", "aug", "sus2", "sus4", "dom7", "maj7", "min7"],
                              ["maj", "min", "dim", "aug", "sus2", "sus4", "dom7", "maj7", "min7", "m7b5", "dim7"]]
        case .scales: l = [["major", "nmin"], ["major", "nmin", "majp", "minp"], ["major", "nmin", "majp", "minp", "hmin", "mmin"],
                              ["major", "nmin", "hmin", "mmin", "dor", "mix"], ["major", "nmin", "dor", "mix", "lyd", "phr"],
                              ["major", "nmin", "majp", "minp", "hmin", "mmin", "dor", "mix", "lyd", "phr", "blues", "loc"]]
        }
        return l
    }

    func item(_ id: String) -> EarItem { items.first { $0.id == id }! }
}

/// Saved state (UserDefaults JSON).
struct EarStore: Codable {
    struct Stat: Codable { var c = 0; var t = 0; var rs = 0.0; var rn = 0 }
    struct Day: Codable { var c = 0; var t = 0; var l = 1; var rs = 0.0; var rn = 0 }
    struct Prog: Codable { var level = 1; var max = 0; var recent: [Int] = [] }
    struct Settings: Codable {
        var notesRef = true, notesRange = "1", intervalsDir = "asc", chordsStyle = "block", scalesDir = "up"
        var sound = "piano", auto = true
    }
    var mode = EarMode.notes
    var best = 0
    var settings = Settings()
    var prog: [EarMode: Prog] = [:]
    var stats: [EarMode: [String: Stat]] = [:]
    var days: [EarMode: [String: Day]] = [:]
    var conf: [EarMode: [String: Int]] = [:]
}

struct EarQuestion {
    let mode: EarMode
    let id: String
    let only: [String]?
    var drill: Bool { only != nil }
    var inst: String
    var answered = false
    var picked: String?
    var correct: Bool?
    var base = 0, root = 0
    var dir = "", style = ""
    var t0: Date?
    var rt: Double?
}

@Observable final class EarwiseModel {
    var store: EarStore { didSet { save() } }
    var q: EarQuestion?
    var session = (correct: 0, total: 0, streak: 0)
    var toast: String?
    var flash: (id: String, at: Date)?
    var playing = false
    private var autoTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var playTask: Task<Void, Never>?

    static let instruments = Instrument.all.map { ($0.0, $0.1.label) } + [("mix", "Random")]
    static let PAL = ["#FF8A1F", "#A34D00", "#FFC21A", "#006A84", "#2ED3F0", "#4D94FF", "#1F3FCC", "#9B82FF", "#7E1CA3", "#D67AFF", "#9E0068", "#FF5CC8"]
    static let darkInk: Set<Int> = [1, 3, 6, 8, 10]

    init() {
        if let d = UserDefaults.standard.data(forKey: "earwise-v1"), let s = try? JSONDecoder().decode(EarStore.self, from: d) { store = s }
        else { store = Self.migrateWeb() ?? EarStore() }
    }

    /// Imports progress from the earlier web-view Earwise (its localStorage JSON, mirrored under "earwise").
    private static func migrateWeb() -> EarStore? {
        guard let str = UserDefaults.standard.string(forKey: "earwise"), !str.isEmpty,
              let j = try? JSONSerialization.jsonObject(with: Data(str.utf8)) as? [String: Any] else { return nil }
        var s = EarStore()
        func num(_ x: Any?) -> Double { (x as? NSNumber)?.doubleValue ?? 0 }
        func int(_ x: Any?) -> Int { (x as? NSNumber)?.intValue ?? 0 }
        if let m = (j["mode"] as? String).flatMap(EarMode.init(rawValue:)) { s.mode = m }
        s.best = int(j["best"])
        if let st = j["settings"] as? [String: Any] {
            let n = st["notes"] as? [String: Any], i = st["intervals"] as? [String: Any], c = st["chords"] as? [String: Any]
            let sc = st["scales"] as? [String: Any], a = st["all"] as? [String: Any]
            if let v = n?["ref"] as? Bool { s.settings.notesRef = v }
            if let v = n?["range"] as? String { s.settings.notesRange = v }
            if let v = i?["dir"] as? String { s.settings.intervalsDir = v }
            if let v = c?["style"] as? String { s.settings.chordsStyle = v }
            if let v = sc?["dir"] as? String { s.settings.scalesDir = v }
            if let v = a?["sound"] as? String { s.settings.sound = v }
            if let v = a?["auto"] as? Bool { s.settings.auto = v }
        }
        for m in EarMode.allCases {
            if let p = (j["prog"] as? [String: Any])?[m.rawValue] as? [String: Any] {
                s.prog[m] = .init(level: max(1, min(6, int(p["level"]))), max: int(p["max"]), recent: (p["recent"] as? [NSNumber])?.map(\.intValue) ?? [])
            }
            if let st = (j["stats"] as? [String: Any])?[m.rawValue] as? [String: [String: Any]] {
                s.stats[m] = st.mapValues { .init(c: int($0["c"]), t: int($0["t"]), rs: num($0["rs"]), rn: int($0["rn"])) }
            }
            if let ds = (j["days"] as? [String: Any])?[m.rawValue] as? [String: [String: Any]] {
                s.days[m] = ds.mapValues { .init(c: int($0["c"]), t: int($0["t"]), l: int($0["l"]), rs: num($0["rs"]), rn: int($0["rn"])) }
            }
            if let cf = (j["conf"] as? [String: Any])?[m.rawValue] as? [String: Any] {
                s.conf[m] = cf.mapValues { int($0) }
            }
        }
        return s
    }
    private func save() { if let d = try? JSONEncoder().encode(store) { UserDefaults.standard.set(d, forKey: "earwise-v1") } }

    var mode: EarMode { store.mode }
    var prog: EarStore.Prog {
        get { store.prog[mode] ?? .init() }
        set { store.prog[mode] = newValue }
    }
    var pool: [String] { mode.levels[prog.level - 1] }
    var stats: [String: EarStore.Stat] { store.stats[mode] ?? [:] }

    static func today() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date())
    }

    // MARK: questions

    private func resolveInst() -> String { store.settings.sound == "mix" ? Instrument.all.randomElement()!.0 : store.settings.sound }

    private func pickId() -> String {
        let ids = pool, st = stats
        let cands = ids.count > 2 && q != nil ? ids.filter { $0 != q!.id } : ids
        let w = cands.map { id -> Double in
            if let s = st[id], s.t > 0 { return 1 + 2 * (1 - Double(s.c) / Double(s.t)) }
            return 1.5
        }
        var r = Double.random(in: 0..<w.reduce(0, +))
        for (i, x) in w.enumerated() { r -= x; if r <= 0 { return cands[i] } }
        return cands.last!
    }

    /// Confusion pairs inside the current level, both directions merged.
    func confPairs() -> [(String, Int)] {
        let c = store.conf[mode] ?? [:], ids = pool
        var agg: [String: Int] = [:]
        for (k, n) in c where n > 0 {
            let ab = k.split(separator: ">").map(String.init)
            guard ab.count == 2, ids.contains(ab[0]), ids.contains(ab[1]) else { continue }
            agg[ab.sorted().joined(separator: "|"), default: 0] += n
        }
        return agg.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.prefix(5).map { ($0.key, $0.value) }
    }

    func newQuestion() {
        autoTask?.cancel()
        let s = store.settings
        var id: String, only: [String]? = nil
        let pairs = confPairs()
        if !pairs.isEmpty && Double.random(in: 0..<1) < 0.3 {
            var r = Double.random(in: 0..<Double(pairs.reduce(0) { $0 + $1.1 }))
            var chosen = pairs[0]
            for p in pairs { r -= Double(p.1); if r <= 0 { chosen = p; break } }
            only = chosen.0.split(separator: "|").map(String.init)
            id = only!.randomElement()!
        } else { id = pickId() }
        var nq = EarQuestion(mode: mode, id: id, only: only, inst: resolveInst())
        switch mode {
        case .notes: nq.base = ((s.notesRange == "3" ? Int.random(in: 3...5) : 4) + 1) * 12
        case .intervals:
            nq.root = Int.random(in: 50...64)
            nq.dir = s.intervalsDir == "mix" ? ["asc", "desc", "harm"].randomElement()! : s.intervalsDir
        case .chords: nq.root = Int.random(in: 48...59); nq.style = s.chordsStyle
        case .scales: nq.root = Int.random(in: 55...62); nq.dir = s.scalesDir
        }
        q = nq
        playQuestion()
    }

    func events(_ id: String, withRef: Bool) -> [NoteEvent] {
        guard let q else { return [] }
        let it = q.mode.item(id)
        switch q.mode {
        case .notes:
            let m = q.base + Int(id)!
            if withRef && store.settings.notesRef { return [.init(m: 60, t: 0, d: 0.9), .init(m: m, t: 1.15, d: 1.3)] }
            return [.init(m: m, t: 0, d: 1.3)]
        case .intervals:
            let lo = q.root, hi = lo + it.semis
            if q.dir == "harm" { return [.init(m: lo, t: 0, d: 1.6), .init(m: hi, t: 0, d: 1.6)] }
            let (a, b) = q.dir == "desc" ? (hi, lo) : (lo, hi)
            return [.init(m: a, t: 0, d: 0.75), .init(m: b, t: 0.8, d: 1.1)]
        case .chords:
            let ns = it.ints.map { q.root + $0 }
            var out: [NoteEvent] = []
            if q.style != "block" { for (i, m) in ns.enumerated() { out.append(.init(m: m, t: Double(i) * 0.33, d: 0.4)) } }
            if q.style != "arp" {
                let t = q.style == "both" ? Double(ns.count) * 0.33 + 0.3 : 0
                for m in ns { out.append(.init(m: m, t: t, d: 1.8)) }
            }
            return out
        case .scales:
            let ns = it.ints.map { q.root + $0 }
            let seq = q.dir == "updown" ? ns + ns.dropLast().reversed() : ns
            return seq.enumerated().map { .init(m: $0.element, t: Double($0.offset) * 0.3, d: $0.offset == seq.count - 1 ? 0.9 : 0.34) }
        }
    }

    private func play(_ evts: [NoteEvent], _ inst: String) {
        EarSynth.shared.play(evts, instrument: inst)
        let end = evts.map { $0.t + $0.d }.max() ?? 0
        playing = true
        playTask?.cancel()
        playTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(end + 0.3))
            if !Task.isCancelled { playing = false }
        }
    }

    func playQuestion() {
        guard let cur = q else { return }
        // Answer time counts from when the target sound first starts.
        if cur.t0 == nil {
            q!.t0 = Date().addingTimeInterval(0.06 + (cur.mode == .notes && store.settings.notesRef ? 1.15 : 0))
        }
        play(events(cur.id, withRef: true), cur.inst)
    }

    func describe(_ id: String) -> String {
        guard let q else { return "" }
        let it = q.mode.item(id)
        switch q.mode {
        case .notes: return noteName(q.base + Int(id)!) + " · " + Instrument.named(q.inst).label.lowercased()
        case .intervals:
            let lo = q.root, hi = lo + it.semis
            if q.dir == "harm" { return noteName(lo) + " + " + noteName(hi) + ", together" }
            return q.dir == "desc" ? noteName(hi) + " → " + noteName(lo) + ", down" : noteName(lo) + " → " + noteName(hi) + ", up"
        case .chords: return NN[q.root % 12] + " " + it.label.lowercased() + ": " + it.ints.map { NN[(q.root + $0) % 12] }.joined(separator: " ")
        case .scales: return NN[q.root % 12] + " " + it.label.lowercased() + ": " + it.ints.dropLast().map { NN[(q.root + $0) % 12] }.joined(separator: " ")
        }
    }

    func enabled(_ id: String) -> Bool {
        pool.contains(id) && (q == nil || q!.answered || q!.only == nil || q!.only!.contains(id))
    }

    func answer(_ id: String) {
        autoTask?.cancel()
        guard var cur = q, enabled(id) else { return }
        if cur.answered { play(events(id, withRef: false), cur.inst); flash = (id, Date()); return }
        cur.answered = true; cur.picked = id; cur.correct = id == cur.id
        cur.rt = cur.t0.map { max(0, Date().timeIntervalSince($0)) }
        let ok = cur.correct!
        let timed = ok && (cur.rt ?? 99) < 20
        session.total += 1
        if ok { session.correct += 1; session.streak += 1; store.best = max(store.best, session.streak) }
        else { session.streak = 0 }

        var s = store
        var conf = s.conf[mode] ?? [:]
        if let only = cur.only {
            // Confusion check: only adjusts the pair's count, so a 2-choice question can't inflate levels or accuracy.
            let other = only.first { $0 != cur.id } ?? cur.id
            if ok {
                let k1 = cur.id + ">" + other, k2 = other + ">" + cur.id
                if (conf[k1] ?? 0) > 0 { conf[k1]! -= 1 } else if (conf[k2] ?? 0) > 0 { conf[k2]! -= 1 }
            } else { conf[cur.id + ">" + id, default: 0] += 1 }
        } else {
            var st = s.stats[mode] ?? [:]
            var p = s.prog[mode] ?? .init()
            var stat = st[cur.id] ?? .init()
            stat.t += 1; if ok { stat.c += 1 }
            if timed, let rt = cur.rt { stat.rs += rt; stat.rn += 1 }
            st[cur.id] = stat
            var days = s.days[mode] ?? [:]
            let d = Self.today()
            var day = days[d] ?? .init(c: 0, t: 0, l: 0)
            day.t += 1; if ok { day.c += 1 }
            if timed, let rt = cur.rt { day.rs += rt; day.rn += 1 }
            day.l = max(day.l, p.level)
            days[d] = day
            if !ok { conf[cur.id + ">" + id, default: 0] += 1 }
            p.recent.append(ok ? 1 : 0)
            if p.recent.count > 10 { p.recent = Array(p.recent.suffix(10)) }
            if p.recent.count == 10 && p.recent.reduce(0, +) >= 9 {
                p.max = max(p.max, p.level)
                if p.level < 6 {
                    p.level += 1; p.recent = []
                    let added = mode.levels[p.level - 1].filter { !mode.levels[p.level - 2].contains($0) }.map { mode.item($0).label }
                    showToast("Level \(p.level) unlocked" + (added.isEmpty ? "" : ". New: " + added.joined(separator: ", ")))
                } else {
                    p.recent = []
                    showToast("Level 6 passed. You have mastered \(mode.label.lowercased()).")
                }
            }
            s.stats[mode] = st; s.days[mode] = days; s.prog[mode] = p
        }
        s.conf[mode] = conf
        store = s
        q = cur
        if !ok { play(events(cur.id, withRef: false), cur.inst) }
        flash = (cur.id, Date())
        if ok && store.settings.auto {
            autoTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.3))
                if !Task.isCancelled { newQuestion() }
            }
        }
    }

    func showToast(_ m: String) {
        toast = m
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.2))
            if !Task.isCancelled { toast = nil }
        }
    }

    func setMode(_ m: EarMode) {
        guard m != store.mode else { return }
        EarSynth.shared.stopAll(); autoTask?.cancel()
        store.mode = m; q = nil
    }

    func setLevel(_ n: Int) {
        var p = prog; p.level = n; p.recent = []; prog = p
        q = nil; autoTask?.cancel()
    }

    /// Called after any setting changes. `scoped` = a per-mode setting (invalidates the current question).
    func settingChanged(scoped: Bool, sound: Bool = false) {
        if sound {
            let inst = resolveInst()
            q?.inst = inst
            play([.init(m: 60, t: 0, d: 0.8)], inst)
        } else if scoped, let cur = q, !cur.answered { q = nil }
    }

    func reset() {
        var f = EarStore(); f.mode = store.mode; f.settings = store.settings
        store = f
        session = (0, 0, 0); q = nil
        showToast("Progress erased")
    }

    /// Identity colour per answer; fades toward white as accuracy rises.
    func popColor(_ id: String) -> (bg: (Double, Double, Double), darkText: Bool) {
        let i = max(0, mode.items.firstIndex { $0.id == id } ?? 0)
        var k = 1.0
        if let s = stats[id], s.t >= 5 { k = min(1, max(0, (0.95 - Double(s.c) / Double(s.t)) / 0.35)) }
        let c = Self.rgb(Self.PAL[i % Self.PAL.count])
        let m = (1 + (c.0 - 1) * k, 1 + (c.1 - 1) * k, 1 + (c.2 - 1) * k)
        let lum = 0.2126 * m.0 + 0.7152 * m.1 + 0.0722 * m.2
        return (m, lum >= 0.55)
    }

    static func rgb(_ hex: String) -> (Double, Double, Double) {
        let v = Int(hex.dropFirst(), radix: 16)!
        return (Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255)
    }
}

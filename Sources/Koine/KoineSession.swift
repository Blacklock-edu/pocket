import Foundation
import AVFoundation

enum KDrill { case meaning, greek, listen, form }

enum KExercise {
    case intro(KWord)
    case choice(kind: KDrill, word: KWord, form: String?, parse: String?, choices: [String], answer: String)
    case verse(Int)
}

enum KoineLessons {
    static let lessonSize = 8

    private static func pool(_ w: KWord, _ p: KoineProgress) -> [KWord] {
        let vocab = KoineData.vocab
        var ids = Set(p.d.cards.keys)
        for i in max(0, w.id - 40)..<min(vocab.count, w.id + 40) { ids.insert(i) }
        ids.remove(w.id)
        let all = ids.map { vocab[$0] }
        let same = all.filter { $0.pos == w.pos }
        return same.count >= 6 ? same : all
    }

    private static func choices(_ w: KWord, _ p: KoineProgress, key: (KWord) -> String) -> [String] {
        var out = [key(w)]
        for x in pool(w, p).shuffled() where out.count < 4 {
            let k = key(x)
            if !out.contains(k) { out.append(k) }
        }
        return out.shuffled()
    }

    private static let greekKey = { (x: KWord) in KoineData.cleanLemma(x.lemma) }
    private static let glossKey = { (x: KWord) in KoineData.shortGloss(x.gloss) }

    static func drill(_ w: KWord, _ kind: KDrill, _ p: KoineProgress) -> KExercise {
        var kind = kind
        if kind == .form {
            if let f = w.forms.first(where: { $0.w != w.lemma.lowercased() && $0.p != "--------" }) {
                return .choice(kind: .form, word: w, form: f.w, parse: f.p, choices: choices(w, p, key: greekKey), answer: greekKey(w))
            }
            kind = .meaning
        }
        return kind == .meaning
            ? .choice(kind: kind, word: w, form: nil, parse: nil, choices: choices(w, p, key: glossKey), answer: glossKey(w))
            : .choice(kind: kind, word: w, form: nil, parse: nil, choices: choices(w, p, key: greekKey), answer: greekKey(w))
    }

    /// Next unread verse readable with the learned vocabulary (prefers ones using the newest words).
    static func nextVerse(_ p: KoineProgress) -> Int? {
        let known = p.d.lessonsDone * lessonSize
        let read = Set(p.d.versesRead)
        var best: Int?
        for (i, v) in KoineData.verses.enumerated() {
            if v.maxRank >= known { break }
            if !read.contains(i) && v.t.count >= 3 { best = i }
        }
        return best
    }

    static func lessonWords(_ n: Int) -> [KWord] {
        let v = KoineData.vocab
        let lo = min(n * lessonSize, v.count), hi = min((n + 1) * lessonSize, v.count)
        return Array(v[lo..<hi])
    }

    static func buildLesson(_ n: Int, _ p: KoineProgress) -> [KExercise] {
        let words = lessonWords(n)
        var q: [KExercise] = []
        // Introduce in pairs, drilling each pair right away, then a mixed round.
        for i in stride(from: 0, to: words.count, by: 2) {
            let pair = Array(words[i..<min(i + 2, words.count)])
            pair.forEach { q.append(.intro($0)) }
            q += pair.flatMap { [drill($0, .meaning, p), drill($0, .listen, p)] }.shuffled()
        }
        q += words.map { drill($0, Bool.random() ? .greek : .form, p) }.shuffled()
        return q
    }

    static func buildReview(_ ids: [Int], _ p: KoineProgress) -> [KExercise] {
        let kinds: [KDrill] = [.meaning, .greek, .listen, .form]
        return ids.map { drill(KoineData.vocab[$0], kinds.randomElement()!, p) }.shuffled()
    }
}

/// Speaks Greek with the iPhone's own Greek voice (best quality installed), which pronounces modern Greek
/// correctly; the bundled MMS-TTS clips are only a fallback for phones without a Greek voice.
final class KoineAudio {
    static let shared = KoineAudio()
    private var player: AVAudioPlayer?
    private let synth = AVSpeechSynthesizer()

    private lazy var voice: AVSpeechSynthesisVoice? = AVSpeechSynthesisVoice.speechVoices()
        .filter { $0.language.hasPrefix("el") }
        .max { $0.quality.rawValue < $1.quality.rawValue }

    var voiceNote: String {
        guard let v = voice else { return "Audio uses modern Greek pronunciation." }
        let q = v.quality == .default ? " For a more natural voice, download an Enhanced or Premium Greek voice in Settings › Accessibility › Read & Speak › Voices › Greek." : ""
        return "Audio: \(v.name), modern Greek pronunciation.\(q)"
    }

    private func activate() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .spokenAudio)
        try? s.setActive(true)
    }

    private func play(_ path: String, text: String, rate: Float) {
        player?.stop()
        synth.stopSpeaking(at: .immediate)
        activate()
        if let voice {
            let u = AVSpeechUtterance(string: KoinePron.toMonotonic(text))
            u.voice = voice
            u.rate = AVSpeechUtteranceDefaultSpeechRate * rate
            u.preUtteranceDelay = 0.05
            synth.speak(u)
            return
        }
        let url = KoineData.root.appendingPathComponent(path)
        if let p = try? AVAudioPlayer(contentsOf: url) {
            player = p
            p.prepareToPlay()
            // Start slightly in the future so the audio route is up before the first syllable.
            p.play(atTime: p.deviceCurrentTime + 0.12)
        }
    }

    func word(_ w: KWord) { play("audio/w/\(w.id).mp3", text: KoineData.cleanLemma(w.lemma), rate: 0.85) }
    func verse(_ i: Int, text: String) { play("audio/v/\(i).mp3", text: text, rate: 0.9) }
}

import AVFoundation
import Foundation
import Speech

/// On-device speech recognition, fuzzy-aligned against the script to find where you are.
/// Port of black-prompter's VoiceFollower (Vosk) to Apple's Speech framework.
final class VoiceFollower {
    /// UTF-16 offset of the last word you said (main thread).
    var onPosition: ((Int) -> Void)?
    /// Any speech recognised (main thread).
    var onHeard: (() -> Void)?
    var onError: ((String) -> Void)?

    private let words: [String]
    private let starts: [Int]
    private(set) var cursor = 0

    private let recognizer: SFSpeechRecognizer?
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var active = false

    init(script: String) {
        let ns = script as NSString
        let re = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}']+")
        var w: [String] = []
        var s: [Int] = []
        for m in re.matches(in: script, range: NSRange(location: 0, length: ns.length)) {
            w.append(Self.norm(ns.substring(with: m.range)))
            s.append(m.range.location)
        }
        words = w
        starts = s
        recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    static func authorize(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async { done(status == .authorized) }
        }
    }

    func sync(toOffset off: Int) {
        var lo = 0, hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid] < off { lo = mid + 1 } else { hi = mid }
        }
        cursor = lo
    }

    var isActive: Bool { active }

    func start() {
        guard let recognizer, recognizer.isAvailable else {
            onError?("Speech recognition isn't available right now.")
            return
        }
        active = true
        begin()
    }

    func stop() {
        active = false
        generation += 1
        lock.withLock { request?.endAudio(); request = nil }
        task?.cancel()
        task = nil
    }

    /// Called on the camera's data queue.
    func append(_ sb: CMSampleBuffer) {
        let r = lock.withLock { request }
        r?.appendAudioSampleBuffer(sb)
    }

    private func begin() {
        guard active, let recognizer else { return }
        generation += 1
        let gen = generation
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        req.contextualStrings = Array(Set(words.filter { $0.count >= 6 }).prefix(100))
        lock.withLock { request = req }
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, gen == self.generation, self.active else { return }
                if let result {
                    let heard = result.bestTranscription.segments.suffix(5)
                        .map { Self.norm($0.substring) }
                        .filter { !$0.isEmpty }
                    if !heard.isEmpty {
                        self.onHeard?()
                        self.align(Array(heard))
                    }
                }
                if error != nil || result?.isFinal == true {
                    // Recognition tasks end on silence or after a while; keep listening.
                    self.lock.withLock { self.request?.endAudio(); self.request = nil }
                    self.task = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                        guard let self, gen == self.generation else { return }
                        self.begin()
                    }
                }
            }
        }
    }

    /// Find where the tail of what was heard best lines up with the script, near the cursor.
    private func align(_ tail: [String]) {
        guard !words.isEmpty else { return }
        let lo = max(0, cursor - 8)
        let hi = min(words.count - 1, cursor + 60)
        guard lo <= hi else { return }
        var best = -1
        var bestScore: Float = 0
        for j in lo...hi {
            var score: Float = 0
            for k in tail.indices {
                let si = j - (tail.count - 1 - k)
                if si >= 0 { score += Self.sim(words[si], tail[k]) }
            }
            score -= Float(abs(j - cursor)) * 0.015
            if score > bestScore { bestScore = score; best = j }
        }
        let needed: Float = tail.count == 1 ? 0.9 : 1.6
        guard best >= 0, bestScore >= needed, best + 1 != cursor else { return }
        // don't jump backwards on a weak match
        if best + 1 < cursor && bestScore < min(3, Float(tail.count)) - 0.2 { return }
        cursor = best + 1
        onPosition?(starts[best])
    }

    static func norm(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "'’.,!?;:\"“”"))
            .replacingOccurrences(of: "’", with: "'")
    }

    private static func sim(_ a: String, _ b: String) -> Float {
        if a == b { return 1 }
        if a.count < 4 || b.count < 4 { return 0 }
        let r = 1 - Float(lev(Array(a), Array(b))) / Float(max(a.count, b.count))
        return r >= 0.7 ? r : 0
    }

    private static func lev(_ a: [Character], _ b: [Character]) -> Int {
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [Int](repeating: 0, count: b.count + 1)
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}

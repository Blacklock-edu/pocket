import AVFoundation
import Foundation
import Speech

/// Follows your reading: on-device speech recognition, aligned against the script to find where you are.
///
/// Recognition: SpeechAnalyzer + SpeechTranscriber on iOS 26+ (long-form, low-latency volatile results, no
/// one-minute task limit); SFSpeechRecognizer on older systems.
///
/// Matching: a local alignment (Smith–Waterman style) of the last few heard words against a window of the
/// script around the cursor. It tolerates skipped script words, filler words ("um", repeats), misheard words
/// (edit-distance similarity), half-finished words in live results (prefix matches), numbers said as words,
/// and weighs common words ("the", "and") lightly so they can't drag the position around on their own.
final class VoiceFollower {
    /// UTF-16 offset of the last word you said (main thread).
    var onPosition: ((Int) -> Void)?
    /// Any speech recognised (main thread).
    var onHeard: (() -> Void)?
    var onError: ((String) -> Void)?

    private let words: [String]
    private let starts: [Int]
    private let weights: [Float]
    private let hints: [String]
    private(set) var cursor = 0

    private var backend: SpeechBackend?
    private var active = false

    /// Recent finalized words, plus the current live (volatile) guess.
    private var finalTail: [String] = []
    private var volatileTail: [String] = []

    init(script: String) {
        let ns = script as NSString
        let re = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}'’]+")
        var w: [String] = [], s: [Int] = [], raw: [String] = []
        for m in re.matches(in: script, range: NSRange(location: 0, length: ns.length)) {
            let token = ns.substring(with: m.range)
            raw.append(token)
            w.append(Self.norm(token))
            s.append(m.range.location)
        }
        words = w
        starts = s
        weights = w.map { Self.stop.contains($0) ? 0.35 : ($0.count <= 2 ? 0.5 : 1) }
        // Hints: unusual words (long, or capitalised mid-sentence = names), most frequent first.
        var counts: [String: Int] = [:]
        for (i, t) in raw.enumerated() {
            let isName = i > 0 && t.first?.isUppercase == true && !(raw[i - 1].last.map { ".!?".contains($0) } ?? true)
            if t.count >= 7 || (isName && t.count >= 3) { counts[t, default: 0] += 1 }
        }
        hints = counts.sorted { $0.value > $1.value }.prefix(100).map(\.key)
    }

    static func authorize(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async { done(status == .authorized) }
        }
    }

    /// Move the cursor to a script position (after you scroll by hand).
    func sync(toOffset off: Int) {
        var lo = 0, hi = starts.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if starts[mid] < off { lo = mid + 1 } else { hi = mid }
        }
        cursor = lo
        finalTail = []; volatileTail = []
    }

    var isActive: Bool { active }

    func start() {
        guard !active else { return }
        active = true
        finalTail = []; volatileTail = []
        let b: SpeechBackend
        if #available(iOS 26.0, *), SpeechTranscriber.isAvailable {
            b = AnalyzerBackend()
        } else {
            b = LegacyBackend()
        }
        b.onText = { [weak self] final, live in self?.heard(final: final, live: live) }
        b.onError = { [weak self] in self?.onError?($0) }
        backend = b
        b.start(hints: hints)
    }

    func stop() {
        active = false
        backend?.stop()
        backend = nil
    }

    /// Called on the camera's data queue.
    func append(_ sb: CMSampleBuffer) { backend?.append(sb) }

    // MARK: - matching

    private func heard(final: String?, live: String) {
        guard active else { return }
        if let final {
            finalTail = Array((finalTail + Self.tokens(final)).suffix(12))
            volatileTail = []
        } else {
            volatileTail = Self.tokens(live)
        }
        let tail = Array((finalTail + volatileTail).suffix(10))
        guard !tail.isEmpty else { return }
        onHeard?()
        align(tail, lastIsPartial: final == nil && !volatileTail.isEmpty)
    }

    private func align(_ heard: [String], lastIsPartial: Bool) {
        guard !words.isEmpty else { return }
        let lo = max(0, cursor - 12)
        let hi = min(words.count - 1, cursor + 80)
        guard lo <= hi else { return }
        let n = heard.count, m = hi - lo + 1
        let gapHeard: Float = 0.45   // an extra word you said (filler, repeat)
        let gapScript: Float = 0.3   // a script word you skipped
        // H[i][j]: best local alignment ending at heard[i-1] and script[lo+j-1].
        var prev = [Float](repeating: 0, count: m + 1)
        var cur = prev
        var content = [Float](repeating: 0, count: m + 1) // total weight of matched words on the best path
        var contentPrev = content
        for i in 1...n {
            cur[0] = 0; content[0] = 0
            let h = heard[i - 1]
            let partial = lastIsPartial && i == n
            for j in 1...m {
                let wi = lo + j - 1
                let s = Self.sim(words[wi], h, partial: partial) * weights[wi]
                let diag = prev[j - 1] + (s > 0 ? s : -0.25)
                let up = prev[j] - gapHeard
                let left = cur[j - 1] - gapScript
                var best: Float = 0, c: Float = 0
                if diag > best { best = diag; c = contentPrev[j - 1] + max(s, 0) }
                if up > best { best = up; c = contentPrev[j] }
                if left > best { best = left; c = content[j - 1] }
                cur[j] = best; content[j] = c
            }
            swap(&prev, &cur); swap(&contentPrev, &content)
        }
        // prev now holds row n: alignments ending at the last heard word.
        var bestJ = -1
        var bestScore: Float = 0
        for j in 1...m {
            let wi = lo + j - 1
            // Prefer staying close to (and ahead of) where you were.
            let dist = wi + 1 - cursor
            let penalty = dist >= 0 ? Float(dist) * 0.012 : Float(-dist) * 0.05
            let score = prev[j] - penalty
            if score > bestScore, contentPrev[j] >= 0.9 { bestScore = score; bestJ = wi }
        }
        guard bestJ >= 0 else { return }
        let need: Float = n == 1 ? 0.95 : 1.5
        guard bestScore >= need else { return }
        let target = bestJ + 1
        if target == cursor { return }
        // Going backwards (re-reading a line) needs clear evidence; so do big jumps forward.
        if target < cursor && bestScore < 2.4 { return }
        if target > cursor + 25 && bestScore < 2.8 { return }
        cursor = target
        // Put the words you're about to say on the reading line, not the one you just said.
        onPosition?(starts[min(bestJ + 2, starts.count - 1)])
    }

    // MARK: - text helpers

    private static let stop: Set<String> = [
        "the", "a", "an", "and", "or", "but", "of", "to", "in", "on", "at", "for", "with", "is", "are", "was", "were",
        "be", "it", "its", "that", "this", "as", "by", "from", "so", "we", "you", "i", "he", "she", "they", "them",
        "his", "her", "our", "your", "my", "me", "us", "not", "no", "do", "did", "have", "has", "had", "will", "can",
        "if", "then", "there", "their", "what", "who", "which", "when", "all", "just", "into", "up", "out", "about",
    ]

    private static let numberWords: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6", "seven": "7",
        "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12", "thirteen": "13", "fourteen": "14",
        "fifteen": "15", "sixteen": "16", "seventeen": "17", "eighteen": "18", "nineteen": "19", "twenty": "20",
        "thirty": "30", "forty": "40", "fifty": "50", "hundred": "100", "thousand": "1000",
        "first": "1st", "second": "2nd", "third": "3rd",
    ]

    static func norm(_ s: String) -> String {
        let t = s.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: CharacterSet(charactersIn: "'.,!?;:\"“”"))
        return numberWords[t] ?? t
    }

    private static func tokens(_ s: String) -> [String] {
        s.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") })
            .map { norm(String($0)) }
            .filter { !$0.isEmpty && !["um", "uh", "erm", "er", "hmm", "mm"].contains($0) }
    }

    /// 0…1 similarity. `partial`: the heard word may be cut off mid-word (live result).
    private static func sim(_ script: String, _ heard: String, partial: Bool) -> Float {
        if script == heard { return 1 }
        if partial && heard.count >= 3 && script.hasPrefix(heard) { return 0.8 }
        // Contractions / possessives: "don't" ~ "dont", "god's" ~ "gods"
        let a = script.replacingOccurrences(of: "'", with: ""), b = heard.replacingOccurrences(of: "'", with: "")
        if a == b { return 0.95 }
        if a.count < 4 || b.count < 4 { return 0 }
        let r = 1 - Float(lev(Array(a), Array(b))) / Float(max(a.count, b.count))
        return r >= 0.68 ? r : 0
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

// MARK: - Recognition backends

private protocol SpeechBackend: AnyObject {
    /// (finalized text or nil, current live text) — main thread.
    var onText: ((String?, String) -> Void)? { get set }
    var onError: ((String) -> Void)? { get set }
    func start(hints: [String])
    func stop()
    func append(_ sb: CMSampleBuffer)
}

/// Copies a capture sample buffer into a PCM buffer and converts it to the recognizer's format.
private final class AudioConverterBox {
    private var converter: AVAudioConverter?
    private var inFormat: AVAudioFormat?

    func convert(_ sb: CMSampleBuffer, to out: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let desc = CMSampleBufferGetFormatDescription(sb),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sb))
        guard frames > 0 else { return nil }
        var a = asbd.pointee
        if inFormat == nil || inFormat!.streamDescription.pointee.mSampleRate != a.mSampleRate
            || inFormat!.channelCount != a.mChannelsPerFrame || inFormat!.streamDescription.pointee.mFormatFlags != a.mFormatFlags {
            inFormat = AVAudioFormat(streamDescription: &a)
            converter = inFormat.flatMap { AVAudioConverter(from: $0, to: out) }
        }
        guard let inFormat, let converter,
              let src = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: frames) else { return nil }
        src.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(frames), into: src.mutableAudioBufferList) == noErr
        else { return nil }
        if inFormat == out { return src }
        let cap = AVAudioFrameCount(Double(frames) * out.sampleRate / inFormat.sampleRate) + 64
        guard let dst = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: cap) else { return nil }
        var fed = false
        var err: NSError?
        converter.convert(to: dst, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return src
        }
        return err == nil && dst.frameLength > 0 ? dst : nil
    }
}

@available(iOS 26.0, *)
private final class AnalyzerBackend: SpeechBackend {
    var onText: ((String?, String) -> Void)?
    var onError: ((String) -> Void)?

    private let lock = NSLock()
    private var format: AVAudioFormat?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzer: SpeechAnalyzer?
    private var tasks: [Task<Void, Never>] = []
    private let conv = AudioConverterBox()

    func start(hints: [String]) {
        tasks.append(Task { [weak self] in
            do { try await self?.run(hints: hints) }
            catch {
                let msg = "Voice follow: \(error.localizedDescription)"
                await MainActor.run { self?.onError?(msg) }
            }
        })
    }

    private func run(hints: [String]) async throws {
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let req = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            await MainActor.run { self.onError?("Downloading the speech model…") }
            try await req.downloadAndInstall()
        }
        guard let fmt = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw NSError(domain: "VoiceFollower", code: 1, userInfo: [NSLocalizedDescriptionKey: "no audio format"])
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !hints.isEmpty {
            let ctx = AnalysisContext()
            ctx.contextualStrings[.general] = hints
            try? await analyzer.setContext(ctx)
        }
        let (stream, cont) = AsyncStream<AnalyzerInput>.makeStream()
        lock.withLock { format = fmt; input = cont; self.analyzer = analyzer }

        tasks.append(Task { [weak self] in
            do {
                for try await r in transcriber.results {
                    let text = String(r.text.characters)
                    let final = r.isFinal
                    await MainActor.run { self?.onText?(final ? text : nil, final ? "" : text) }
                }
            } catch {}
        })
        try await analyzer.start(inputSequence: stream)
    }

    func append(_ sb: CMSampleBuffer) {
        let (fmt, cont) = lock.withLock { (format, input) }
        guard let fmt, let cont, let buf = conv.convert(sb, to: fmt) else { return }
        cont.yield(AnalyzerInput(buffer: buf))
    }

    func stop() {
        let (cont, an) = lock.withLock { () -> (AsyncStream<AnalyzerInput>.Continuation?, SpeechAnalyzer?) in
            let r = (input, analyzer)
            input = nil; format = nil; analyzer = nil
            return r
        }
        cont?.finish()
        let ts = tasks
        tasks = []
        Task {
            await an?.cancelAndFinishNow()
            ts.forEach { $0.cancel() }
        }
    }
}

/// SFSpeechRecognizer (pre-iOS 26). Tasks end on silence or after about a minute, so it restarts itself.
private final class LegacyBackend: SpeechBackend {
    var onText: ((String?, String) -> Void)?
    var onError: ((String) -> Void)?

    private let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var active = false
    private var hints: [String] = []

    func start(hints: [String]) {
        guard let recognizer, recognizer.isAvailable else {
            onError?("Speech recognition isn't available right now.")
            return
        }
        self.hints = hints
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
        req.contextualStrings = hints
        lock.withLock { request = req }
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, gen == self.generation, self.active else { return }
                if let result {
                    let tail = result.bestTranscription.segments.suffix(10).map(\.substring).joined(separator: " ")
                    self.onText?(nil, tail)
                }
                if error != nil || result?.isFinal == true {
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
}

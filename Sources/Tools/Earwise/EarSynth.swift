import AVFoundation
import os

/// Additive-synthesis instruments matching the web version's PeriodicWave patches.
struct Instrument {
    let label: String
    let h: [Double]          // harmonic amplitudes, index 0 = DC (unused)
    let a: Double            // attack (s)
    let tau: Double          // decay time constant toward sustain
    let sus: Double
    let rel: Double
    let lp: (Double, Double) // lowpass cutoff as a multiple of f: start, end (ramped over tau)
    let chorus: Double       // cents of the detuned second oscillator (0 = none)
    var vib = false

    static let saw: [Double] = [0] + (1...14).map { 1.0 / Double($0) }
    static let all: [(String, Instrument)] = [
        ("piano", .init(label: "Piano", h: [0, 1, 0.55, 0.32, 0.22, 0.14, 0.09, 0.06, 0.04, 0.025], a: 0.006, tau: 0.8, sus: 0, rel: 0.2, lp: (10, 2), chorus: 4)),
        ("guitar", .init(label: "Guitar", h: [0, 1, 0.8, 0.55, 0.42, 0.3, 0.22, 0.15, 0.1, 0.07, 0.05, 0.03], a: 0.003, tau: 0.45, sus: 0, rel: 0.15, lp: (8, 1.5), chorus: 3)),
        ("strings", .init(label: "Strings", h: saw, a: 0.12, tau: 3, sus: 0.85, rel: 0.3, lp: (5, 5), chorus: 7, vib: true)),
        ("organ", .init(label: "Organ", h: [0, 1, 0.8, 0, 0.5, 0, 0.3, 0, 0.25], a: 0.012, tau: 5, sus: 1, rel: 0.07, lp: (12, 12), chorus: 0)),
        ("mallet", .init(label: "Mallet", h: [0, 1, 0, 0, 0.3, 0, 0, 0, 0, 0, 0.08], a: 0.002, tau: 0.3, sus: 0, rel: 0.12, lp: (14, 3), chorus: 0)),
        ("sine", .init(label: "Sine", h: [0, 1], a: 0.02, tau: 1.5, sus: 0.4, rel: 0.15, lp: (20, 20), chorus: 0)),
    ]
    static func named(_ k: String) -> Instrument { all.first { $0.0 == k }?.1 ?? all[0].1 }
}

struct NoteEvent { var m: Int; var t: Double; var d: Double }

/// Small polyphonic synth on AVAudioEngine. Voices are scheduled in sample time.
final class EarSynth {
    static let shared = EarSynth()

    private final class Voice {
        let inst: Instrument
        let f: Double, amp: Double, start: Int, off: Int, lf: Double
        var phase = 0.0, phase2 = 0.0, vibPhase = 0.0
        var level = 0.0
        var released = false, killTau: Double? = nil
        var gains: [Double] = []
        var done = false
        init(inst: Instrument, midi: Int, start: Int, dur: Int, amp: Double) {
            self.inst = inst
            f = 440 * pow(2, Double(midi - 69) / 12)
            self.amp = amp; self.start = start; off = start + dur
            lf = min(1.6, max(0.6, 1 + Double(60 - midi) * 0.02))
        }
    }

    private let engine = AVAudioEngine()
    private var node: AVAudioSourceNode!
    private var sr = 44_100.0
    private let lock = OSAllocatedUnfairLock()
    private var voices: [Voice] = []
    private var clock = 0 // samples rendered
    private var started = false
    /// Pauses the audio engine once everything has rung out, so an idle Earwise uses no audio power.
    private var idleStop: DispatchWorkItem?

    private func scheduleIdleStop(after seconds: Double) {
        idleStop?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let busy = self.lock.withLockUnchecked { self.voices.contains { !$0.done } }
            if busy { self.scheduleIdleStop(after: 1) } else { self.engine.pause() }
        }
        idleStop = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    private init() {}

    private func ensureStarted() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default)
        try? s.setActive(true)
        if started { if !engine.isRunning { try? engine.start() }; return }
        sr = engine.outputNode.outputFormat(forBus: 0).sampleRate
        if sr <= 0 { sr = 44_100 }
        let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
        node = AVAudioSourceNode(format: fmt) { [unowned self] _, _, frames, abl in
            let buf = UnsafeMutableAudioBufferListPointer(abl)[0]
            let out = buf.mData!.assumingMemoryBound(to: Float.self)
            self.render(out, Int(frames))
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: fmt)
        engine.mainMixerNode.outputVolume = 0.9
        try? engine.start()
        started = true
    }

    /// Plays events (times in seconds from now). Cuts off whatever was sounding.
    func play(_ events: [NoteEvent], instrument key: String) {
        ensureStarted()
        let inst = Instrument.named(key)
        var groups: [Double: Int] = [:]
        for e in events { groups[e.t, default: 0] += 1 }
        lock.withLockUnchecked {
        for v in voices { v.killTau = 0.03 }
        let t0 = clock + Int(0.06 * sr)
        for e in events {
            voices.append(Voice(inst: inst, midi: e.m, start: t0 + Int(e.t * sr), dur: Int(e.d * sr),
                                amp: 0.32 / sqrt(Double(groups[e.t] ?? 1))))
        }
        }
        let end = events.map { $0.t + $0.d }.max() ?? 0
        scheduleIdleStop(after: end + 2.5)
    }

    func stopAll() {
        lock.withLockUnchecked { for v in voices { v.killTau = 0.03 } }
    }

    private func render(_ out: UnsafeMutablePointer<Float>, _ n: Int) {
        for i in 0..<n { out[i] = 0 }
        let (now, vs): (Int, [Voice]) = lock.withLockUnchecked {
            let r = (clock, voices)
            clock += n
            return r
        }

        let dt = 1 / sr
        for v in vs where !v.done {
            let I = v.inst
            // Per-block harmonic gains from the moving lowpass (2nd-order Butterworth magnitude).
            let tBlock = Double(max(0, now - v.start)) / sr
            let span = I.tau * v.lf
            let k = min(1, tBlock / max(span, 0.001))
            let c0 = min(v.f * I.lp.0, 16_000)
            let cutoff = I.lp.0 == I.lp.1 ? c0 : c0 * pow(max(v.f * I.lp.1, 300) / c0, k)
            v.gains = I.h.enumerated().map { j, a in
                guard j > 0, a != 0, v.f * Double(j) < sr / 2 else { return 0 }
                let r = v.f * Double(j) / max(cutoff, 1)
                return a / sqrt(1 + r * r * r * r)
            }
            let inc = 2 * Double.pi * v.f * dt
            let inc2 = I.chorus > 0 ? inc * pow(2, I.chorus / 1200) : 0
            for i in 0..<n {
                let s = now + i
                if s < v.start { continue }
                let t = Double(s - v.start) * dt
                // Envelope: linear attack, exponential decay to sustain, exponential release.
                if let kt = v.killTau {
                    v.level *= exp(-dt / kt)
                } else if s >= v.off {
                    v.level *= exp(-dt / I.rel)
                } else if t < I.a {
                    v.level = v.amp * t / I.a
                } else {
                    let target = v.amp * I.sus
                    v.level = target + (v.level - target) * exp(-dt / (I.tau * v.lf))
                }
                if (s >= v.off || v.killTau != nil) && v.level < 1e-4 { v.done = true; break }
                var fm = 1.0
                if I.vib {
                    v.vibPhase += 2 * Double.pi * 5.4 * dt
                    fm = 1 + 0.004 * min(1, t / 0.4) * sin(v.vibPhase)
                }
                v.phase += inc * fm
                if v.phase > 2 * Double.pi { v.phase -= 2 * Double.pi }
                var x = 0.0
                for j in 1..<v.gains.count where v.gains[j] != 0 { x += v.gains[j] * sin(Double(j) * v.phase) }
                if inc2 > 0 {
                    v.phase2 += inc2 * fm
                    if v.phase2 > 2 * Double.pi { v.phase2 -= 2 * Double.pi }
                    var y = 0.0
                    for j in 1..<v.gains.count where v.gains[j] != 0 { y += v.gains[j] * sin(Double(j) * v.phase2) }
                    x += 0.35 * y
                }
                out[i] += Float(x * v.level)
            }
        }
        // Soft limiter in place of the web version's compressor.
        for i in 0..<n { out[i] = tanhf(out[i] * 1.2) }

        lock.withLockUnchecked { voices.removeAll { $0.done } }
    }
}

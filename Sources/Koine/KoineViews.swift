import SwiftUI

private enum K {
    static let bg = Color(red: 0.09, green: 0.08, blue: 0.07)
    static let surface = Color(red: 0.13, green: 0.125, blue: 0.11)
    static let line = Color(red: 0.21, green: 0.2, blue: 0.17)
    static let accent = Color(red: 0.98, green: 0.57, blue: 0.24)
    static let ok = Color(red: 0.29, green: 0.87, blue: 0.5)
    static let okBg = Color(red: 0.07, green: 0.19, blue: 0.11)
    static let bad = Color(red: 0.97, green: 0.44, blue: 0.44)
    static let badBg = Color(red: 0.23, green: 0.09, blue: 0.09)
    static func greek(_ size: CGFloat) -> Font { .system(size: size, design: .serif) }
}

struct KoineRoot: View {
    var close: (() -> Void)? = nil
    @State private var progress = KoineProgress()
    @State private var loaded = !KoineData.vocab.isEmpty
    @State private var error: String?
    @State private var run: KoineRun?

    var body: some View {
        NavigationStack {
            Group {
                if let error { Text("Failed to load data: \(error)").padding() }
                else if !loaded { ProgressView() }
                else { KoineHome(progress: progress, start: { run = $0 }) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(K.bg)
            .navigationTitle("Koine")
            .toolbar {
                if let close { ToolbarItem(placement: .topBarLeading) { Button("Close", action: close) } }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 14) {
                        Text("🔥 \(progress.liveStreak)")
                        Text("⭐ \(progress.d.xp)")
                    }.font(.subheadline.weight(.semibold))
                }
            }
        }
        .tint(K.accent)
        .task {
            do { try await KoineData.load(); loaded = true } catch { self.error = error.localizedDescription }
        }
        .fullScreenCover(item: $run) { r in KoineSessionView(run: r) }
    }
}

private struct KoineHome: View {
    let progress: KoineProgress
    let start: (KoineRun) -> Void

    var body: some View {
        let p = progress.d
        let due = progress.dueIds().count
        let learned = p.cards.count
        let preview = KoineLessons.lessonWords(p.lessonsDone).map { KoineData.cleanLemma($0.lemma) }.joined(separator: " · ")
        let coverage = Double(KoineData.vocab.prefix(learned).reduce(0) { $0 + $1.freq }) / Double(KoineData.ntTokens) * 100

        ScrollView {
            VStack(spacing: 14) {
                card {
                    label("Lesson \(p.lessonsDone + 1)")
                    Text(preview.isEmpty ? "All words learned 🎉" : preview).font(K.greek(22))
                    if !preview.isEmpty {
                        Button("Start lesson") { start(KoineRun(progress: progress, lesson: true)) }.buttonStyle(KPrimary())
                    }
                }
                card {
                    label("Review")
                    Text(due > 0 ? "\(due) word\(due > 1 ? "s" : "") due" : "Nothing due — nice.")
                    if due > 0 {
                        Button("Review now") { start(KoineRun(progress: progress, lesson: false)) }.buttonStyle(KSecondary())
                    }
                }
                card {
                    label("Progress")
                    Text(verbatim: "\(learned) / \(KoineData.vocab.count) words · " + String(format: "%.1f", coverage) + "% of NT words · \(p.versesRead.count) verses read")
                    ProgressView(value: min(coverage, 100), total: 100).tint(K.accent)
                }
                card {
                    label("Pronunciation")
                    Picker("IPA", selection: Binding(get: { progress.d.ipaSystem }, set: { progress.d.ipaSystem = $0 })) {
                        Text("Modern").tag(PronSystem.modern)
                        Text("Erasmian").tag(PronSystem.erasmian)
                    }.pickerStyle(.segmented)
                    Toggle("Show IPA", isOn: Binding(get: { progress.d.showIpa }, set: { progress.d.showIpa = $0 }))
                    Text("Audio uses modern Greek pronunciation.").font(.footnote).foregroundStyle(.secondary)
                }
                Text("Text: SBLGNT · Morphology: MorphGNT (CC BY-SA) · Glosses: Dodson (public domain) · Voice: MMS-TTS (CC BY-NC)")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
        }
    }

    private func label(_ s: String) -> some View {
        Text(s.uppercased()).font(.caption.weight(.semibold)).kerning(0.8).foregroundStyle(.secondary)
    }
    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10, content: c)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16).fill(K.surface))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(K.line))
    }
}

struct KPrimary: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.bold()).frame(maxWidth: .infinity).padding(14)
            .background(RoundedRectangle(cornerRadius: 12).fill(K.accent))
            .foregroundStyle(Color(red: 0.1, green: 0.07, blue: 0.04))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}
struct KSecondary: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.body.bold()).frame(maxWidth: .infinity).padding(14)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(K.accent, lineWidth: 2))
            .foregroundStyle(K.accent)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - Session

@Observable final class KoineRun: Identifiable {
    enum Phase { case exercise(KExercise), verse(Int, reward: Bool), complete }

    let id = UUID()
    let progress: KoineProgress
    let lesson: Bool
    private let lessonN: Int
    private var queue: [KExercise]
    let total: Int
    var done = 0
    var missed = Set<Int>()
    var seen = Set<Int>()
    var phase: Phase = .complete
    var picked: String?
    var step = 0 // bumps on every new screen (drives autoplay)
    var tokenInfo: KToken?

    init(progress: KoineProgress, lesson: Bool) {
        self.progress = progress
        self.lesson = lesson
        lessonN = progress.d.lessonsDone
        let q = lesson ? KoineLessons.buildLesson(progress.d.lessonsDone, progress) : KoineLessons.buildReview(progress.dueIds(), progress)
        queue = q
        total = max(q.count, 1)
        next()
    }

    func next() {
        picked = nil
        tokenInfo = nil
        step += 1
        guard !queue.isEmpty else { return finish() }
        let ex = queue.removeFirst()
        if case .verse(let i) = ex { phase = .verse(i, reward: false) } else { phase = .exercise(ex) }
    }

    func introDone() { done += 1; next() }

    func pick(_ c: String) {
        guard picked == nil, case .exercise(let ex) = phase,
              case .choice(let kind, let w, _, _, _, let answer) = ex else { return }
        picked = c
        seen.insert(w.id)
        if c == answer { done += 1; progress.addXp(5) } else { missed.insert(w.id); queue.append(ex) }
        if kind != .meaning { KoineAudio.shared.word(w) }
    }

    private func finish() {
        for id in seen { progress.grade(id, correct: !missed.contains(id)) }
        var verse: Int?
        if lesson {
            progress.d.lessonsDone = lessonN + 1
            progress.addXp(20)
            verse = KoineLessons.nextVerse(progress)
        }
        step += 1
        if let verse { phase = .verse(verse, reward: true) } else { phase = .complete }
    }

    func finishVerse(_ i: Int, reward: Bool) {
        if !progress.d.versesRead.contains(i) { progress.d.versesRead.append(i) }
        progress.addXp(10)
        if reward { step += 1; phase = .complete } else { next() }
    }
}

extension KoineRun.Phase {
    var isComplete: Bool { if case .complete = self { true } else { false } }
}

private struct KoineSessionView: View {
    let run: KoineRun
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            if !run.phase.isComplete {
                HStack(spacing: 12) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.title3) }
                        .foregroundStyle(.secondary)
                    ProgressView(value: Double(run.done), total: Double(run.total)).tint(K.accent)
                }
                .padding()
            }
            content
        }
        .background(K.bg.ignoresSafeArea())
        .tint(K.accent)
    }

    @ViewBuilder private var content: some View {
        switch run.phase {
        case .complete: CompleteView(run: run, close: { dismiss() })
        case .verse(let i, let reward): VerseView(run: run, index: i, reward: reward)
        case .exercise(let ex):
            switch ex {
            case .intro(let w): IntroView(run: run, w: w)
            case .choice: ChoiceView(run: run, ex: ex)
            case .verse: EmptyView()
            }
        }
    }
}

private struct Footer<C: View>: View {
    var tint: Color? = nil
    var bg: Color = K.surface
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .foregroundStyle(tint ?? .primary)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bg.ignoresSafeArea(edges: .bottom))
    }
}

private func speaker(_ f: @escaping () -> Void) -> some View {
    Button(action: f) { Image(systemName: "speaker.wave.2.fill") }.font(.title3)
}

private struct IntroView: View {
    let run: KoineRun
    let w: KWord
    var body: some View {
        let p = run.progress.d
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("NEW WORD").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    HStack {
                        Text(KoineData.cleanLemma(w.lemma)).font(K.greek(48))
                        speaker { KoineAudio.shared.word(w) }
                    }
                    if p.showIpa { Text("/\(KoinePron.ipaWord(w.lemma, p.ipaSystem))/").foregroundStyle(.secondary) }
                    Text(w.gloss).font(.title3)
                    Text("\(KoineData.posLabel(w.pos)) · appears \(w.freq.formatted())× in the NT").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            Footer { Button("Continue") { run.introDone() }.buttonStyle(KPrimary()) }
        }
        .task(id: run.step) { KoineAudio.shared.word(w) }
    }
}

private struct ChoiceView: View {
    let run: KoineRun
    let ex: KExercise

    var body: some View {
        if case .choice(let kind, let w, let form, let parse, let choices, let answer) = ex {
            let p = run.progress.d
            let greekChoices = kind != .meaning
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(label(kind).uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        switch kind {
                        case .meaning:
                            HStack { Text(KoineData.cleanLemma(w.lemma)).font(K.greek(32)); speaker { KoineAudio.shared.word(w) } }
                            if p.showIpa { Text("/\(KoinePron.ipaWord(w.lemma, p.ipaSystem))/").foregroundStyle(.secondary) }
                        case .greek:
                            Text(KoineData.shortGloss(w.gloss)).font(.title)
                        case .listen:
                            Button { KoineAudio.shared.word(w) } label: {
                                Image(systemName: "speaker.wave.3.fill").font(.system(size: 44))
                                    .frame(maxWidth: .infinity).padding(.vertical, 22)
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(K.line, lineWidth: 2))
                            }
                        case .form:
                            Text(form ?? "").font(K.greek(32))
                            if p.showIpa { Text("/\(KoinePron.ipaWord(form ?? "", p.ipaSystem))/").foregroundStyle(.secondary) }
                        }
                        VStack(spacing: 10) {
                            ForEach(choices, id: \.self) { c in
                                Button { run.pick(c) } label: {
                                    Text(c).font(greekChoices ? K.greek(22) : .body)
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                                        .background(RoundedRectangle(cornerRadius: 12).fill(fill(c, answer)))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(stroke(c, answer), lineWidth: 2))
                                }
                                .buttonStyle(.plain)
                                .disabled(run.picked != nil)
                            }
                        }
                        .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                if let picked = run.picked {
                    let ok = picked == answer
                    let detail = kind == .form
                        ? "\(form ?? "") = \(KoineData.parseLabel(parse ?? "")) of \(KoineData.cleanLemma(w.lemma)) “\(KoineData.shortGloss(w.gloss))”"
                        : "\(KoineData.cleanLemma(w.lemma)) = \(KoineData.shortGloss(w.gloss))"
                    Footer(tint: ok ? K.ok : K.bad, bg: ok ? K.okBg : K.badBg) {
                        (Text(ok ? "Correct! " : "Not quite. ").bold() + Text(detail))
                        Button("Continue") { run.next() }.buttonStyle(KPrimary())
                    }
                }
            }
            .task(id: run.step) {
                if kind == .meaning || kind == .listen { KoineAudio.shared.word(w) }
            }
        }
    }

    private func label(_ k: KDrill) -> String {
        switch k {
        case .meaning: "What does this mean?"
        case .greek: "Pick the Greek word"
        case .listen: "What do you hear?"
        case .form: "This is a form of…"
        }
    }
    private func fill(_ c: String, _ answer: String) -> Color {
        guard let p = run.picked else { return K.surface }
        if c == answer { return K.okBg }
        return c == p ? K.badBg : K.surface
    }
    private func stroke(_ c: String, _ answer: String) -> Color {
        guard let p = run.picked else { return K.line }
        if c == answer { return K.ok }
        return c == p ? K.bad : K.line
    }
}

private struct VerseView: View {
    let run: KoineRun
    let index: Int
    let reward: Bool

    var body: some View {
        let v = KoineData.verses[index]
        let text = v.t.map(\.surf).joined(separator: " ")
        let p = run.progress.d
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(((reward ? "You can read this now" : "Read") + " · " + v.ref).uppercased())
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    FlowLayout(spacing: 6, lineSpacing: 10) {
                        ForEach(Array(v.t.enumerated()), id: \.offset) { _, tok in
                            Button { run.tokenInfo = tok } label: {
                                Text(tok.surf).font(K.greek(26))
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(.secondary).frame(height: 1).opacity(0.5).offset(y: 2)
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if p.showIpa { Text(KoinePron.ipa(text, p.ipaSystem)).foregroundStyle(.secondary) }
                    speaker { KoineAudio.shared.verse(index, text: text) }
                    Group {
                        if let t = run.tokenInfo, t.rank < KoineData.vocab.count {
                            let w = KoineData.vocab[t.rank]
                            let parse = t.parse.replacingOccurrences(of: "-", with: "")
                            VStack(alignment: .leading, spacing: 4) {
                                (Text(KoineData.cleanLemma(w.lemma)).font(K.greek(20)).bold() + Text(" — \(KoineData.shortGloss(w.gloss))"))
                                Text(KoineData.posLabel(t.pos) + (parse.isEmpty ? "" : " · " + KoineData.parseLabel(t.parse)))
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("Tap a word for its meaning.").foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: 60, alignment: .top)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            Footer { Button("Continue") { run.finishVerse(index, reward: reward) }.buttonStyle(KPrimary()) }
        }
        .task(id: run.step) { KoineAudio.shared.verse(index, text: text) }
    }
}

private struct CompleteView: View {
    let run: KoineRun
    let close: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Text(run.lesson ? "Lesson complete!" : "Review complete!").font(.largeTitle.bold())
            Text("\(run.seen.count - run.missed.count)/\(run.seen.count) words without a mistake · 🔥 \(run.progress.liveStreak) day streak")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Spacer()
            Button("Continue", action: close).buttonStyle(KPrimary())
        }
        .padding()
    }
}

/// Wrapping row layout (for verse tokens).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width { x = 0; y += lineH + lineSpacing; lineH = 0 }
            x += sz.width + spacing
            maxX = max(maxX, x - spacing)
            lineH = max(lineH, sz.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += lineH + lineSpacing; lineH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            lineH = max(lineH, sz.height)
        }
    }
}

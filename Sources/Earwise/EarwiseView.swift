import SwiftUI
import Charts

private enum E {
    static let surface2 = Color(red: 0.043, green: 0.047, blue: 0.063)
    static let line = Color(red: 0.18, green: 0.196, blue: 0.23)
    static let muted = Color(red: 0.655, green: 0.686, blue: 0.737)
    static let accent = Color(red: 0.557, green: 0.612, blue: 1.0)
    static let good = Color(red: 0.298, green: 0.757, blue: 0.518)
    static let goodSoft = Color(red: 0.04, green: 0.12, blue: 0.08)
    static let bad = Color(red: 1.0, green: 0.482, blue: 0.424)
    static let badSoft = Color(red: 0.14, green: 0.063, blue: 0.055)
    static let keyW = Color(red: 0.77, green: 0.78, blue: 0.81)
    static func pal(_ i: Int) -> Color { let c = EarwiseModel.rgb(EarwiseModel.PAL[i % 12]); return Color(red: c.0, green: c.1, blue: c.2) }
    static func ink(_ i: Int) -> Color { EarwiseModel.darkInk.contains(i % 12) ? .white : .black }
}

struct EarwiseRoot: View {
    @State private var m = EarwiseModel()
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    tally
                    Picker("Mode", selection: Binding(get: { m.mode }, set: { m.setMode($0) })) {
                        ForEach(EarMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    listening
                    settings
                    levels
                    accuracy
                    confusions
                    charts
                    resetRow
                }
                .padding()
            }
            .background(Color.black)
            .navigationTitle("Earwise")
            .navigationBarTitleDisplayMode(.inline)
            .overlay(alignment: .bottom) {
                if let t = m.toast {
                    Text(t).font(.subheadline.weight(.medium)).padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Capsule().fill(Color.white)).foregroundStyle(.black)
                        .padding(.bottom, 20).transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.2), value: m.toast)
        }
        .tint(E.accent)
        .onDisappear { EarSynth.shared.stopAll() }
    }

    // MARK: header

    private var tally: some View {
        HStack(spacing: 22) {
            stat("\(m.session.correct)/\(m.session.total)", "Score")
            stat("\(m.session.streak)", "Streak")
            stat("\(m.store.best)", "Best")
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }
    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(v).font(.system(size: 18, weight: .semibold, design: .monospaced))
            Text(l.uppercased()).font(.system(size: 10)).kerning(0.8).foregroundStyle(E.muted)
        }
    }

    // MARK: listening card

    private var listening: some View {
        let q = m.q, M = m.mode
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text("\(M.label) · Level \(m.prog.level)".uppercased()).font(.caption2.weight(.semibold)).kerning(1.2).foregroundStyle(E.muted)
                if q?.drill == true {
                    Text("Confusion check").font(.caption2.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(E.accent.opacity(0.18))).foregroundStyle(E.accent)
                }
            }
            prompt
            HStack(spacing: 10) {
                Button { m.q == nil ? m.newQuestion() : m.playQuestion() } label: {
                    Label(m.playing ? "Playing" : "Play", systemImage: m.playing ? "waveform" : "play.fill")
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Capsule().fill(E.accent)).foregroundStyle(Color(red: 0.02, green: 0.03, blue: 0.1))
                }
                Button { m.newQuestion() } label: {
                    Text(q == nil ? "Start" : q!.answered ? "Next" : "Skip")
                        .frame(minWidth: 80).padding(.vertical, 12).padding(.horizontal, 8)
                        .overlay(Capsule().stroke(E.line))
                }
            }
            .font(.body.weight(.semibold))
            .buttonStyle(.plain)
            answers
            Text(q?.answered == true ? "Tap any answer to hear it for comparison." : "Listen as often as you like, then choose.")
                .font(.footnote).foregroundStyle(E.muted)
        }
        .padding(18)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(E.line))
    }

    @ViewBuilder private var prompt: some View {
        let M = m.mode
        if let q = m.q {
            if !q.answered {
                if let only = q.only {
                    Text("\(M.item(only[0]).label) or \(M.item(only[1]).label)?").font(.system(size: 24, design: .serif))
                    Text("You've mixed these two up before. The other answers are greyed out for this one.").foregroundStyle(E.muted)
                } else {
                    Text(M.ask).font(.system(size: 24, design: .serif))
                }
            } else {
                let ix = (M.items.firstIndex { $0.id == q.id } ?? 0) % 12
                let tm = q.rt.map { String(format: " · %.1f s", $0) } ?? ""
                HStack(spacing: 8) {
                    Text(q.correct == true ? "Correct." : "It was").font(.system(size: 24, design: .serif))
                    Text(M.item(q.id).label).font(.headline).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(E.pal(ix))).foregroundStyle(E.ink(ix))
                }
                Text(m.describe(q.id) + (q.correct == true ? "" : " · you chose " + M.item(q.picked ?? q.id).label) + tm)
                    .font(.subheadline).foregroundStyle(q.correct == true ? E.good : E.bad)
            }
        } else {
            Text("Press play to hear your first \(M.noun).").font(.system(size: 24, design: .serif))
            Text("\(m.pool.count) possible answers at this level.").foregroundStyle(E.muted)
        }
    }

    // MARK: answers

    @ViewBuilder private var answers: some View {
        if m.mode == .notes { piano } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(m.pool, id: \.self) { id in
                    let it = m.mode.item(id)
                    Button { m.answer(id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            FlashLabel(text: it.label, id: id, m: m).font(.body.weight(.semibold))
                            Text(it.sub).font(.caption.monospaced()).foregroundStyle(E.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                        .background(RoundedRectangle(cornerRadius: 10).fill(optFill(id)))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(optStroke(id), lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .disabled(!m.enabled(id))
                    .opacity(m.enabled(id) ? 1 : 0.35)
                }
            }
        }
    }

    private func optFill(_ id: String) -> Color {
        guard let q = m.q, q.answered else { return E.surface2 }
        return id == q.id ? E.goodSoft : id == q.picked ? E.badSoft : E.surface2
    }
    private func optStroke(_ id: String) -> Color {
        guard let q = m.q, q.answered else { return E.line }
        return id == q.id ? E.good : id == q.picked ? E.bad : E.line
    }

    private var piano: some View {
        let whites = [0, 2, 4, 5, 7, 9, 11], blacks = [(1, 1), (3, 2), (6, 4), (8, 5), (10, 6)]
        return GeometryReader { g in
            let ww = g.size.width / 7
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(whites, id: \.self) { pc in key(pc, black: false).frame(width: ww) }
                }
                ForEach(blacks, id: \.0) { pc, pos in
                    key(pc, black: true).frame(width: ww * 0.62, height: g.size.height * 0.6)
                        .offset(x: ww * CGFloat(pos) - ww * 0.31)
                }
            }
        }
        .frame(height: 190)
    }

    private func key(_ pc: Int, black: Bool) -> some View {
        let id = String(pc)
        let s = m.stats[id]
        let q = m.q
        let ring: Color? = q?.answered == true ? (id == q!.id ? E.good : id == q!.picked ? E.bad : nil) : nil
        return Button { m.answer(id) } label: {
            VStack(spacing: 6) {
                Spacer()
                FlashLabel(text: NN[pc], id: id, m: m, base: E.pal(pc), baseInk: E.ink(pc))
                    .font(.system(size: black ? 11 : 13, weight: .semibold))
                if let s, s.t > 0 {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.gray.opacity(0.3))
                            Capsule().fill(E.accent).frame(width: g.size.width * CGFloat(s.c) / CGFloat(s.t))
                        }
                    }
                    .frame(height: 3).padding(.horizontal, 6)
                }
            }
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(black ? Color.black : E.keyW))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(ring ?? (black ? E.line : .black), lineWidth: ring == nil ? 1 : 3))
        }
        .buttonStyle(.plain)
        .disabled(!m.enabled(id))
        .opacity(m.enabled(id) ? 1 : 0.4)
        .accessibilityLabel(NN[pc] + (s.map { $0.t > 0 ? ", \(100 * $0.c / $0.t)% right" : "" } ?? ""))
    }

    // MARK: settings

    private var settings: some View {
        @Bindable var m = m
        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Settings")
            switch m.mode {
            case .notes:
                seg("Reference", $m.store.settings.notesRef, [(true, "Play C first"), (false, "None")], scoped: true)
                seg("Range", $m.store.settings.notesRange, [("1", "1 octave"), ("3", "3 octaves")], scoped: true)
            case .intervals:
                seg("Direction", $m.store.settings.intervalsDir, [("asc", "Up"), ("desc", "Down"), ("harm", "Together"), ("mix", "Mixed")], scoped: true)
            case .chords:
                seg("Playback", $m.store.settings.chordsStyle, [("block", "Block"), ("arp", "Arpeggio"), ("both", "Both")], scoped: true)
            case .scales:
                seg("Direction", $m.store.settings.scalesDir, [("up", "Up"), ("updown", "Up & down")], scoped: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Instrument").font(.subheadline).foregroundStyle(E.muted)
                Picker("Instrument", selection: Binding(get: { m.store.settings.sound },
                                                        set: { m.store.settings.sound = $0; m.settingChanged(scoped: false, sound: true) })) {
                    ForEach(EarwiseModel.instruments, id: \.0) { Text($0.1).tag($0.0) }
                }
                .pickerStyle(.menu)
            }
            seg("After a right answer", $m.store.settings.auto, [(true, "Auto next"), (false, "Wait")], scoped: false)
        }
    }

    private func seg<V: Hashable>(_ label: String, _ b: Binding<V>, _ opts: [(V, String)], scoped: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(E.muted)
            Picker(label, selection: Binding(get: { b.wrappedValue }, set: { b.wrappedValue = $0; m.settingChanged(scoped: scoped) })) {
                ForEach(opts.indices, id: \.self) { i in Text(opts[i].1).tag(opts[i].0) }
            }
            .pickerStyle(.segmented)
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s.uppercased()).font(.caption2.weight(.semibold)).kerning(1.2).foregroundStyle(E.muted)
    }

    // MARK: levels

    private var levels: some View {
        let p = m.prog
        let got = p.recent.reduce(0, +)
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Level")
            HStack(spacing: 8) {
                ForEach(1...6, id: \.self) { n in
                    Button { m.setLevel(n) } label: {
                        Text("\(n)").font(.body.monospaced().weight(.semibold)).frame(width: 40, height: 40)
                            .background(Circle().fill(n == p.level ? Color.white : n <= p.max ? E.goodSoft : Color.clear))
                            .foregroundStyle(n == p.level ? Color.black : n <= p.max ? E.good : Color.white)
                            .overlay(Circle().stroke(n <= p.max ? E.good : E.line))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(levelNote(p, got))
                .font(.footnote).foregroundStyle(E.muted)
            HStack(spacing: 6) {
                ForEach(0..<10, id: \.self) { i in
                    Circle().fill(i < p.recent.count ? (p.recent[i] == 1 ? E.good : E.bad) : E.line).frame(width: 10, height: 10)
                }
            }
        }
    }

    private func levelNote(_ p: EarStore.Prog, _ got: Int) -> String {
        let passed: String = p.level <= p.max ? "Passed. " : ""
        let goal: String = p.level < 6 ? "unlock level \(p.level + 1)" : "master this exercise"
        let sofar: String = p.recent.isEmpty ? "" : "\(got) of \(p.recent.count) so far."
        return passed + "Get 9 of the last 10 right to " + goal + ". " + sofar
    }

    // MARK: stats

    private var accuracy: some View {
        let st = m.stats, ids = m.pool
        let shown = m.mode.items.filter { ids.contains($0.id) || (st[$0.id]?.t ?? 0) > 0 }
        let any = shown.contains { (st[$0.id]?.t ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Accuracy")
            if !any {
                Text("Answer a few questions to see which ones you miss most.").font(.footnote).foregroundStyle(E.muted)
            }
            else {
                ForEach(shown) { it in
                    let s = st[it.id] ?? .init()
                    let pct = s.t > 0 ? 100 * s.c / s.t : 0
                    let ix = m.mode.items.firstIndex { $0.id == it.id } ?? 0
                    let pc = m.popColor(it.id).bg
                    VStack(spacing: 4) {
                        HStack {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(m.mode == .notes ? E.pal(ix) : Color(red: pc.0, green: pc.1, blue: pc.2))
                                .frame(width: 12, height: 12)
                            Text(it.label)
                            Spacer()
                            Text(s.t > 0 ? "\(pct)% · \(s.c)/\(s.t)" + (s.rn > 0 ? String(format: " · %.1fs", s.rs / Double(s.rn)) : "") : "not heard yet")
                                .font(.caption.monospaced()).foregroundStyle(E.muted)
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(E.line)
                                Capsule().fill(s.t > 0 && pct < 70 ? E.bad : E.accent).frame(width: g.size.width * CGFloat(pct) / 100)
                            }
                        }
                        .frame(height: 4)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private var confusions: some View {
        let conf = (m.store.conf[m.mode] ?? [:]).filter { $0.value > 0 }.sorted { $0.value > $1.value }.prefix(4)
        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Mix-ups")
            if conf.isEmpty {
                Text("Nothing yet. Pairs you mix up twice or more come back as confusion checks.").font(.footnote).foregroundStyle(E.muted)
            }
            ForEach(Array(conf), id: \.key) { k, n in
                let ab = k.split(separator: ">").map(String.init)
                HStack {
                    Text("\(m.mode.item(ab[0]).label) heard as \(m.mode.item(ab[1]).label)")
                    Spacer()
                    Text("×\(n)").font(.caption.monospaced()).foregroundStyle(E.muted)
                }
                .font(.subheadline)
            }
        }
    }

    private struct DayPoint: Identifiable { let id: String; let date: Date; let v: Double }

    private var charts: some View {
        let days = m.store.days[m.mode] ?? [:]
        let keys = days.keys.filter { (days[$0]?.t ?? 0) > 0 }.sorted().suffix(14)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let acc = keys.map { k in DayPoint(id: k, date: f.date(from: k) ?? Date(), v: Double(days[k]!.c) / Double(days[k]!.t)) }
        let spd = keys.filter { (days[$0]?.rn ?? 0) > 0 }.map { k in DayPoint(id: k, date: f.date(from: k) ?? Date(), v: days[k]!.rs / Double(days[k]!.rn)) }
        return VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Daily accuracy")
            if acc.isEmpty {
                Text("Your daily accuracy shows here from today on, one point for each day you practise.").font(.footnote).foregroundStyle(E.muted)
            } else {
                Chart(acc) {
                    LineMark(x: .value("Day", $0.date, unit: .day), y: .value("Accuracy", $0.v))
                    PointMark(x: .value("Day", $0.date, unit: .day), y: .value("Accuracy", $0.v))
                }
                .chartYScale(domain: 0...1)
                .chartYAxis { AxisMarks(values: [0, 0.5, 1]) { v in AxisGridLine(); AxisValueLabel { Text("\(Int((v.as(Double.self) ?? 0) * 100))%") } } }
                .foregroundStyle(E.accent)
                .frame(height: 140)
            }
            sectionTitle("Average answer time")
            if spd.isEmpty {
                Text("Time per right answer shows here, counted from when the sound starts.").font(.footnote).foregroundStyle(E.muted)
            } else {
                Chart(spd) {
                    LineMark(x: .value("Day", $0.date, unit: .day), y: .value("Seconds", $0.v))
                    PointMark(x: .value("Day", $0.date, unit: .day), y: .value("Seconds", $0.v))
                }
                .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { Text(String(format: "%.1fs", v.as(Double.self) ?? 0)) } } }
                .foregroundStyle(E.accent)
                .frame(height: 140)
            }
            if let first = acc.first, let last = acc.last, acc.count > 1 {
                Text("\(acc.count) practice days. Accuracy went from \(Int(first.v * 100))% to \(Int(last.v * 100))%; it usually dips right after a level up. Lower answer time is better.")
                    .font(.footnote).foregroundStyle(E.muted)
            } else if let k = keys.last, let d = days[k] {
                Text("Today: \(d.c) of \(d.t) right. Come back tomorrow to start the trend lines.").font(.footnote).foregroundStyle(E.muted)
            }
        }
    }

    private var resetRow: some View {
        HStack {
            if confirmReset {
                Text("Erase all levels and stats?").font(.footnote)
                Button("Erase", role: .destructive) { m.reset(); confirmReset = false }
                Button("Keep") { confirmReset = false }
            } else {
                Button("Reset progress") { confirmReset = true }.foregroundStyle(E.muted)
            }
        }
        .font(.footnote)
        .padding(.top, 8)
    }
}

/// Answer label that briefly lights up in its identity colour when answered/compared.
private struct FlashLabel: View {
    let text: String
    let id: String
    let m: EarwiseModel
    var base: Color? = nil
    var baseInk: Color? = nil
    @State private var on = false

    var body: some View {
        let c = m.popColor(id)
        Text(text)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color(red: c.bg.0, green: c.bg.1, blue: c.bg.2) : (base ?? .clear)))
            .foregroundStyle(on ? (c.darkText ? Color.black : Color.white) : (baseInk ?? .primary))
            .scaleEffect(on ? 1.15 : 1)
            .onChange(of: m.flash?.at) { _, _ in
                guard m.flash?.id == id else { return }
                withAnimation(.easeOut(duration: 0.12)) { on = true }
                withAnimation(.easeIn(duration: 0.5).delay(0.6)) { on = false }
            }
    }
}

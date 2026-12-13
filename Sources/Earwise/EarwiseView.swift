import SwiftUI
import Charts
import CoreText

/// Palette and type from the web version (single OLED theme: true black, hairline borders, keys in note colours).
private enum E {
    static let bg = Color.black
    static let surface2 = hex(0x0B0C10)
    static let ink = Color.white
    static let muted = hex(0xA7AFBC)
    static let line = hex(0x2E323B)
    static let grid = hex(0x1C1F25)
    static let accent = hex(0x8E9CFF)
    static let accentSoft = hex(0x171C3A)
    static let onAccent = hex(0x05071A)
    static let good = hex(0x4CC184)
    static let goodSoft = hex(0x0A1F15)
    static let bad = hex(0xFF7B6C)
    static let badSoft = hex(0x24100E)

    static func hex(_ v: Int) -> Color {
        Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    static func rgb(_ c: (Double, Double, Double)) -> Color { Color(red: c.0, green: c.1, blue: c.2) }
    static func palRGB(_ i: Int) -> (Double, Double, Double) { EarwiseModel.rgb(EarwiseModel.PAL[((i % 12) + 12) % 12]) }
    static func pal(_ i: Int) -> Color { rgb(palRGB(i)) }
    /// Text on a key/chip: white on sharps/flats, black on naturals.
    static func ink(_ i: Int) -> Color { EarwiseModel.darkInk.contains(((i % 12) + 12) % 12) ? .white : .black }
    /// The key colour mixed toward black (`amount` = share of key colour kept).
    static func shade(_ i: Int, _ amount: Double) -> Color { let c = palRGB(i); return rgb((c.0 * amount, c.1 * amount, c.2 * amount)) }

    static func display(_ s: CGFloat) -> Font { registerFonts; return .custom("Young Serif", size: s) }
    static func body(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { registerFonts; return .custom("Instrument Sans", size: s).weight(w) }
    static func mono(_ s: CGFloat, _ w: Font.Weight = .regular) -> Font { registerFonts; return .custom("JetBrains Mono", size: s).weight(w) }

    static let registerFonts: Void = {
        for name in ["YoungSerif-Regular", "InstrumentSans", "JetBrainsMono"] {
            if let u = Bundle.main.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil)
            }
        }
    }()
}

struct EarwiseRoot: View {
    var close: (() -> Void)? = nil
    @State private var m = EarwiseModel()
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                tabs
                card
                panel("Level") { levels }
                panel("Progress") { progress }
                panel("Accuracy") { accuracy }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
        .background(E.bg.ignoresSafeArea())
        .foregroundStyle(E.ink)
        .tint(E.accent)
        .overlay(alignment: .bottom) {
            if let t = m.toast {
                Text(t).font(E.body(15, .medium)).multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(E.ink)).foregroundStyle(E.bg)
                    .padding(.horizontal, 16).padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: m.toast)
        .preferredColorScheme(.dark)
        .onDisappear { EarSynth.shared.stopAll() }
    }

    // MARK: header + tabs

    private var header: some View {
        HStack(alignment: .center) {
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(E.muted)
                        .frame(width: 34, height: 34).overlay(Circle().stroke(E.line))
                }
                .accessibilityLabel("Close")
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Earwise").font(E.display(30))
                Text("ear training").font(E.body(13)).foregroundStyle(E.muted)
            }
            Spacer()
            HStack(spacing: 12) {
                tally("\(m.session.correct)/\(m.session.total)", "Session")
                tally("\(m.session.streak)", "Streak")
                tally("\(m.store.best)", "Best")
            }
        }
    }

    private func tally(_ v: String, _ l: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(v).font(E.mono(18, .semibold)).monospacedDigit()
            Text(l.uppercased()).font(E.body(10)).kerning(0.8).foregroundStyle(E.muted)
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(EarMode.allCases) { mode in
                let on = mode == m.mode
                Button { m.setMode(mode) } label: {
                    Text(mode.label).font(E.body(15, .medium))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(Capsule().fill(on ? E.ink : .clear))
                        .foregroundStyle(on ? E.bg : E.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .overlay(Capsule().stroke(E.line))
    }

    // MARK: listening card

    private var card: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 8) {
                Text("\(m.mode.label) · Level \(m.prog.level)".uppercased()).font(E.body(11, .semibold)).kerning(1.3).foregroundStyle(E.muted)
                if m.q?.drill == true {
                    Text("CONFUSION CHECK").font(E.body(11, .semibold)).kerning(0.6)
                        .padding(.horizontal, 8).padding(.vertical, 1)
                        .background(Capsule().fill(E.ink)).foregroundStyle(E.bg)
                }
            }
            HStack(alignment: .center, spacing: 18) {
                PlayButton(playing: m.playing) { m.q == nil ? m.newQuestion() : m.playQuestion() }
                prompt
            }
            answers
            HStack(spacing: 10) {
                Button { m.playQuestion() } label: { btnLabel("Replay", primary: false) }
                    .disabled(m.q == nil).opacity(m.q == nil ? 0.45 : 1)
                Button { m.newQuestion() } label: {
                    btnLabel(m.q == nil ? "Start" : m.q!.answered ? "Next" : "Skip", primary: true)
                }
                Spacer(minLength: 0)
            }
            .buttonStyle(.plain)
            Text(m.q?.answered == true ? "Tap any answer to hear it for comparison." : "Listen as often as you like, then choose.")
                .font(E.body(13)).foregroundStyle(E.muted)
            settings
        }
        .padding(22)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(E.line))
    }

    private func btnLabel(_ s: String, primary: Bool) -> some View {
        Text(s).font(E.body(15, .medium))
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10).fill(primary ? E.ink : E.surface2))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(primary ? E.ink : E.line))
            .foregroundStyle(primary ? E.bg : E.ink)
    }

    @ViewBuilder private var prompt: some View {
        let M = m.mode
        VStack(alignment: .leading, spacing: 4) {
            if let q = m.q {
                if !q.answered {
                    if let only = q.only {
                        Text("\(M.item(only[0]).label) or \(M.item(only[1]).label)?").font(E.display(22))
                        Text("You've mixed these two up before. The other answers are greyed out for this one.")
                            .font(E.body(15)).foregroundStyle(E.muted)
                    } else {
                        Text(M.ask).font(E.display(22))
                        Text("Listen as often as you like, then choose.").font(E.body(15)).foregroundStyle(E.muted)
                    }
                } else {
                    let ok = q.correct == true
                    let ix = M.items.firstIndex { $0.id == q.id } ?? 0
                    let tm = q.rt.map { String(format: " · %.1f s", $0) } ?? ""
                    HStack(spacing: 8) {
                        Text(ok ? "Correct." : "It was").font(E.display(22)).foregroundStyle(ok ? E.good : E.bad)
                        Text(M.item(q.id).label).font(E.body(18, .bold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 6).fill(E.pal(ix)))
                            .foregroundStyle(E.ink(ix))
                    }
                    Text(m.describe(q.id) + (ok ? "" : " · you chose " + M.item(q.picked ?? q.id).label) + tm)
                        .font(E.mono(13)).foregroundStyle(E.ink)
                }
            } else {
                Text("Press play to hear your first \(M.noun).").font(E.display(22))
                Text("\(m.pool.count) possible answers at this level.").font(E.body(15)).foregroundStyle(E.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: answers

    @ViewBuilder private var answers: some View {
        if m.mode == .notes {
            Piano(m: m).frame(height: 170).frame(maxWidth: 560).frame(maxWidth: .infinity)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(Array(m.pool.enumerated()), id: \.element) { idx, id in
                    OptionButton(m: m, id: id, key: idx < 9 ? "\(idx + 1)" : idx == 9 ? "0" : "")
                }
            }
        }
    }

    // MARK: settings

    private var settings: some View {
        @Bindable var m = m
        return VStack(alignment: .leading, spacing: 14) {
            Rectangle().fill(E.line).frame(height: 1)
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
            seg("Instrument", $m.store.settings.sound, EarwiseModel.instruments.map { ($0.0, $0.1) }, scoped: false, sound: true)
            seg("After a right answer", $m.store.settings.auto, [(true, "Auto next"), (false, "Wait")], scoped: false)
        }
    }

    private func seg<V: Hashable>(_ label: String, _ b: Binding<V>, _ opts: [(V, String)], scoped: Bool, sound: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased()).font(E.body(11, .semibold)).kerning(1.1).foregroundStyle(E.muted)
            FlowRow(spacing: 1) {
                ForEach(opts.indices, id: \.self) { i in
                    let on = b.wrappedValue == opts[i].0
                    Button {
                        b.wrappedValue = opts[i].0
                        m.settingChanged(scoped: scoped, sound: sound)
                    } label: {
                        Text(opts[i].1).font(E.body(13, on ? .semibold : .regular))
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(on ? E.accentSoft : E.bg)
                            .foregroundStyle(on ? E.ink : E.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(E.line)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(E.line))
        }
    }

    // MARK: side panels

    private func panel<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(E.display(19))
            c()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(E.line))
    }

    private func h4(_ s: String) -> some View {
        Text(s.uppercased()).font(E.body(11, .semibold)).kerning(1.1).foregroundStyle(E.muted).padding(.top, 6)
    }

    @ViewBuilder private var levels: some View {
        let p = m.prog
        let got = p.recent.reduce(0, +)
        HStack(spacing: 6) {
            ForEach(1...6, id: \.self) { n in
                let on = n == p.level, passed = n <= p.max
                Button { m.setLevel(n) } label: {
                    Text("\(n)").font(E.mono(14, .semibold)).frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(on ? E.ink : E.surface2))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? E.ink : passed ? E.good : E.line))
                        .foregroundStyle(on ? E.bg : passed ? E.good : E.ink)
                }
                .buttonStyle(.plain)
            }
        }
        Text(levelNote(p, got)).font(E.body(13)).foregroundStyle(E.muted)
        HStack(spacing: 5) {
            ForEach(0..<10, id: \.self) { i in
                RoundedRectangle(cornerRadius: 4)
                    .fill(i < p.recent.count ? (p.recent[i] == 1 ? E.good : E.bad) : E.line)
                    .frame(height: 8)
            }
        }
    }

    private func levelNote(_ p: EarStore.Prog, _ got: Int) -> String {
        let passed: String = p.level <= p.max ? "Passed. " : ""
        let goal: String = p.level < 6 ? "unlock level \(p.level + 1)" : "master this exercise"
        let sofar: String = p.recent.isEmpty ? "" : "\(got) of \(p.recent.count) so far."
        return passed + "Get 9 of the last 10 right to " + goal + ". " + sofar
    }

    private struct DayPoint: Identifiable { let id: String; let date: Date; let v: Double; let level: Int }

    @ViewBuilder private var progress: some View {
        let days = m.store.days[m.mode] ?? [:]
        let keys = Array(days.keys.filter { (days[$0]?.t ?? 0) > 0 }.sorted().suffix(14))
        let f: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()
        let acc: [DayPoint] = keys.map { k in
            let d = days[k]!
            return DayPoint(id: k, date: f.date(from: k) ?? Date(), v: Double(d.c) / Double(d.t), level: max(1, d.l))
        }
        let spd: [DayPoint] = keys.compactMap { k in
            guard let d = days[k], d.rn > 0 else { return nil }
            return DayPoint(id: k, date: f.date(from: k) ?? Date(), v: d.rs / Double(d.rn), level: max(1, d.l))
        }
        h4("Accuracy per day")
        if acc.isEmpty {
            Text("Your daily accuracy shows here from today on, one point for each day you practise.").font(E.body(13)).foregroundStyle(E.muted)
        } else {
            lineChart(acc, max: 1, ticks: [0, 0.5, 1]) { "\(Int(($0 * 100).rounded()))%" }
        }
        h4("Average answer time")
        if spd.isEmpty {
            Text("Time per right answer shows here, counted from when the sound starts.").font(E.body(13)).foregroundStyle(E.muted)
        } else {
            let top = max(3, (spd.map(\.v).max() ?? 0).rounded(.up))
            lineChart(spd, max: top, ticks: [0, top / 2, top]) { String(format: $0.truncatingRemainder(dividingBy: 1) == 0 ? "%.0fs" : "%.1fs", $0) }
        }
        if let first = acc.first, let last = acc.last {
            Text(acc.count > 1
                 ? "\(acc.count) practice days. Accuracy went from \(Int(first.v * 100))% (level \(first.level)) to \(Int(last.v * 100))% (level \(last.level)); it usually dips right after a level up. Lower answer time is better."
                 : "Today: \(days[last.id]?.c ?? 0) of \(days[last.id]?.t ?? 0) right. Come back tomorrow to start the trend lines.")
                .font(E.body(13)).foregroundStyle(E.muted)
        }
    }

    private func lineChart(_ pts: [DayPoint], max top: Double, ticks: [Double], fmt: @escaping (Double) -> String) -> some View {
        Chart(pts) { p in
            AreaMark(x: .value("Day", p.date, unit: .day), y: .value("v", min(p.v, top)))
                .foregroundStyle(E.accent.opacity(0.1))
            LineMark(x: .value("Day", p.date, unit: .day), y: .value("v", min(p.v, top)))
                .foregroundStyle(E.accent).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            PointMark(x: .value("Day", p.date, unit: .day), y: .value("v", min(p.v, top)))
                .foregroundStyle(E.accent).symbolSize(p.id == pts.last?.id ? 70 : 45)
                .annotation(position: .top, alignment: .trailing) {
                    if p.id == pts.last?.id { Text(fmt(p.v)).font(E.mono(11, .semibold)).foregroundStyle(E.ink) }
                }
        }
        .chartYScale(domain: 0...top)
        .chartYAxis {
            AxisMarks(position: .leading, values: ticks) { v in
                AxisGridLine().foregroundStyle(E.grid)
                AxisValueLabel { Text(fmt(v.as(Double.self) ?? 0)).font(E.mono(10)).foregroundStyle(E.muted) }
            }
        }
        .chartXAxis {
            AxisMarks(values: pts.count > 1 ? [pts.first!.date, pts.last!.date] : [pts[0].date]) { v in
                AxisValueLabel { Text(v.as(Date.self)?.formatted(.dateTime.month(.abbreviated).day()) ?? "").font(E.mono(10)).foregroundStyle(E.muted) }
            }
        }
        .frame(height: 130)
    }

    @ViewBuilder private var accuracy: some View {
        let st = m.stats, ids = m.pool
        let shown = m.mode.items.filter { ids.contains($0.id) || (st[$0.id]?.t ?? 0) > 0 }
        if !shown.contains(where: { (st[$0.id]?.t ?? 0) > 0 }) {
            Text("Answer a few questions to see which ones you miss most.").font(E.body(13)).foregroundStyle(E.muted)
        } else {
            VStack(spacing: 8) {
                ForEach(shown) { it in accRow(it, st[it.id] ?? .init()) }
            }
        }
        h4("Most confused")
        let conf = (m.store.conf[m.mode] ?? [:]).filter { $0.value > 0 }.sorted { $0.value > $1.value }.prefix(4)
        if conf.isEmpty {
            Text("Nothing yet. Pairs you mix up twice or more come back as confusion checks.").font(E.body(13)).foregroundStyle(E.muted)
        }
        ForEach(Array(conf), id: \.key) { k, n in
            let ab = k.split(separator: ">").map(String.init)
            HStack {
                Text("\(m.mode.item(ab[0]).label) heard as \(m.mode.item(ab[1]).label)").font(E.body(13))
                Spacer()
                Text("×\(n)").font(E.mono(12)).foregroundStyle(E.muted)
            }
        }
        HStack(spacing: 8) {
            if confirmReset {
                Text("Erase all levels and stats?").font(E.body(13))
                Button("Erase") { m.reset(); confirmReset = false }.foregroundStyle(E.bad).underline()
                Button("Keep") { confirmReset = false }.foregroundStyle(E.muted).underline()
            } else {
                Button("Reset progress") { confirmReset = true }.foregroundStyle(E.muted).underline()
            }
        }
        .font(E.body(13))
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    private func accRow(_ it: EarItem, _ s: EarStore.Stat) -> some View {
        let pct = s.t > 0 ? 100 * s.c / s.t : 0
        let ix = m.mode.items.firstIndex { $0.id == it.id } ?? 0
        let sw = m.mode == .notes ? E.pal(ix) : E.rgb(m.popColor(it.id).bg)
        let num = s.t > 0 ? "\(pct)% · \(s.c)/\(s.t)" + (s.rn > 0 ? String(format: " · %.1fs", s.rs / Double(s.rn)) : "") : "not heard yet"
        return VStack(spacing: 3) {
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 3).fill(sw).frame(width: 10, height: 10).padding(.trailing, 8)
                Text(it.label).font(E.body(13))
                Spacer()
                Text(num).font(E.mono(12)).foregroundStyle(E.muted)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(E.surface2)
                    RoundedRectangle(cornerRadius: 3).fill(s.t > 0 && pct < 70 ? E.bad : E.accent)
                        .frame(width: g.size.width * CGFloat(pct) / 100)
                }
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(E.line))
            }
            .frame(height: 6)
        }
    }
}

// MARK: - Pieces

/// Big white play button; rings ripple out while sound is playing.
private struct PlayButton: View {
    let playing: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if playing {
                    ring(delay: 0)
                    ring(delay: 0.6)
                }
                Circle().fill(Color.white)
                Image(systemName: "play.fill").font(.system(size: 30)).foregroundStyle(.black).offset(x: 3)
            }
            .frame(width: 80, height: 80)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play sound")
    }

    private func ring(delay: Double) -> some View {
        TimelineView(.animation) { ctx in
            let p = ((ctx.date.timeIntervalSinceReferenceDate + delay).truncatingRemainder(dividingBy: 1.2)) / 1.2
            Circle().stroke(Color.white, lineWidth: 2)
                .scaleEffect(1 + 0.7 * p)
                .opacity(0.7 * (1 - p))
        }
    }
}

/// Answer label that pops in a colour when answered or replayed for comparison.
private struct PopLabel: View {
    let text: String
    let id: String
    let m: EarwiseModel
    var onKey = false
    @State private var amount: CGFloat = 0

    var body: some View {
        let c = m.popColor(id)
        let bg: Color = onKey ? .white : E.rgb(c.bg)
        let fg: Color = onKey || c.darkText ? .black : .white
        Text(text)
            .padding(.horizontal, onKey ? 3 : 6).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 6).fill(bg.opacity(Double(amount))))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.black.opacity(onKey ? Double(amount) : 0), lineWidth: 2))
            .foregroundStyle(amount > 0.5 ? AnyShapeStyle(fg) : AnyShapeStyle(HierarchicalShapeStyle.primary))
            .scaleEffect(1 + 0.35 * amount)
            .onChange(of: m.flash?.at) { _, _ in
                guard m.flash?.id == id else { return }
                amount = 1
                withAnimation(.easeOut(duration: 0.55)) { amount = 0 }
            }
    }
}

private struct OptionButton: View {
    let m: EarwiseModel
    let id: String
    let key: String

    var body: some View {
        let it = m.mode.item(id)
        let q = m.q
        let correct = q?.answered == true && id == q?.id
        let wrong = q?.answered == true && id == q?.picked && !correct
        Button { m.answer(id) } label: {
            VStack(alignment: .leading, spacing: 2) {
                PopLabel(text: it.label, id: id, m: m).font(E.body(15, .semibold)).padding(.leading, -6)
                Text(it.sub).font(E.mono(12)).foregroundStyle(E.muted)
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 11).fill(correct ? E.goodSoft : wrong ? E.badSoft : E.surface2))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(correct ? E.good : wrong ? E.bad : E.line))
            .overlay(alignment: .topTrailing) {
                if !key.isEmpty {
                    Text(key).font(E.mono(11)).foregroundStyle(E.muted).padding(.horizontal, 5)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(E.line)).padding(8)
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(E.ink)
        .disabled(!m.enabled(id))
        .opacity(m.enabled(id) ? 1 : 0.3)
    }
}

/// One-octave keyboard. Keys always wear their note colour; state only changes the shade.
/// Right/wrong use shape and pattern (ring + ✓, stripes + ✕), never red or green.
private struct Piano: View {
    let m: EarwiseModel
    private let whites = [0, 2, 4, 5, 7, 9, 11]
    private let blacks = [(1, 1), (3, 2), (6, 4), (8, 5), (10, 6)]

    var body: some View {
        GeometryReader { g in
            let ww = g.size.width / 7
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(whites, id: \.self) { pc in
                        key(pc, black: false).frame(width: ww, height: g.size.height)
                            .overlay(alignment: .trailing) { if pc != 11 { Rectangle().fill(.black).frame(width: 2) } }
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 0).stroke(.black, lineWidth: 2))
                ForEach(blacks, id: \.0) { pc, pos in
                    key(pc, black: true)
                        .frame(width: g.size.width * 0.095, height: g.size.height * 0.58)
                        .overlay(UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6).stroke(.black, lineWidth: 3))
                        .offset(x: ww * CGFloat(pos) - g.size.width * 0.0475)
                }
            }
        }
    }

    private func key(_ pc: Int, black: Bool) -> some View {
        let id = String(pc)
        let q = m.q
        let enabled = m.enabled(id)
        let correct = q?.answered == true && id == q?.id
        let wrong = q?.answered == true && id == q?.picked && !correct
        let s = m.stats[id]
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: black ? 6 : 8, bottomTrailingRadius: black ? 6 : 8)
        let fg: Color = wrong ? .white : enabled ? E.ink(pc) : E.shade(pc, 0.7)
        return Button { m.answer(id) } label: {
            ZStack(alignment: .bottom) {
                shape.fill(enabled ? E.pal(pc) : E.shade(pc, 0.2))
                if wrong { Stripes(a: E.shade(pc, black ? 0.25 : 0.3), b: E.shade(pc, black ? 0.55 : 0.6), w: black ? 5 : 6).clipShape(shape) }
                if correct { shape.inset(by: black ? 1.5 : 2.5).stroke(.white, lineWidth: black ? 3 : 5) }
                VStack(spacing: 0) {
                    if correct || wrong {
                        Text(correct ? "✓" : "✕").font(.system(size: black ? 13 : 17, weight: .semibold)).padding(.top, black ? 7 : 10)
                    }
                    Spacer()
                    PopLabel(text: NN[pc], id: id, m: m, onKey: true).font(E.body(black ? 11 : 15, .bold))
                    if let s, s.t > 0 {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(fg.opacity(0.16))
                                Capsule().fill(fg.opacity(0.55)).frame(width: g.size.width * CGFloat(s.c) / CGFloat(s.t))
                            }
                        }
                        .frame(height: black ? 3 : 4)
                        .padding(.horizontal, black ? 3 : 10)
                        .padding(.top, black ? 5 : 6)
                    }
                }
                .padding(.bottom, black ? 6 : 8)
                .foregroundStyle(fg)
            }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(NN[pc] + (s.map { $0.t > 0 ? ", \(100 * $0.c / $0.t)% right" : "" } ?? ""))
    }
}

private struct Stripes: View {
    let a: Color, b: Color, w: CGFloat
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(a))
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0))
                ctx.stroke(p, with: .color(b), lineWidth: 2.5)
                x += w + 2.5
            }
        }
    }
}

/// Wrapping row (segmented settings wrap on narrow screens, like the web version).
private struct FlowRow: Layout {
    var spacing: CGFloat = 1
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width { x = 0; y += lineH + spacing; lineH = 0 }
            x += sz.width + spacing; maxX = max(maxX, x - spacing); lineH = max(lineH, sz.height)
        }
        return CGSize(width: maxX, height: y + lineH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += lineH + spacing; lineH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; lineH = max(lineH, sz.height)
        }
    }
}

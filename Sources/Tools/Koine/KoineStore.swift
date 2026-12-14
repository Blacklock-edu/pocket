import Foundation
import Observation

/// FSRS-5 memory state for one word (default parameters, learning steps 1m/10m like ts-fsrs).
struct KCard: Codable {
    enum State: Int, Codable { case new, learning, review, relearning }
    var due = Date()
    var stability = 0.0
    var difficulty = 0.0
    var state = State.new
    var lastReview: Date?
    var reps = 0
    var lapses = 0
}

enum FSRS {
    static let w: [Double] = [0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192,
                              1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621]
    static let decay = -0.5, factor = 19.0 / 81.0, retention = 0.9, maxInterval = 36500.0

    private static func clampD(_ d: Double) -> Double { min(max(d, 1), 10) }
    private static func initS(_ g: Int) -> Double { max(w[g - 1], 0.1) }
    private static func initD(_ g: Int) -> Double { clampD(w[4] - exp(w[5] * Double(g - 1)) + 1) }
    private static func nextD(_ d: Double, _ g: Int) -> Double {
        let delta = -w[6] * Double(g - 3)
        let nd = d + delta * (10 - d) / 9
        return clampD(w[7] * initD(4) + (1 - w[7]) * nd)
    }
    private static func r(_ t: Double, _ s: Double) -> Double { pow(1 + factor * t / s, decay) }
    private static func recallS(_ d: Double, _ s: Double, _ r: Double, _ g: Int) -> Double {
        let hard = g == 2 ? w[15] : 1, easy = g == 4 ? w[16] : 1
        return s * (1 + exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp((1 - r) * w[10]) - 1) * hard * easy)
    }
    private static func forgetS(_ d: Double, _ s: Double, _ r: Double) -> Double {
        min(s, w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp((1 - r) * w[14]))
    }
    private static func shortS(_ s: Double, _ g: Int) -> Double { s * exp(w[17] * (Double(g - 3) + w[18])) }
    private static func interval(_ s: Double) -> Double {
        var days = (s / factor * (pow(retention, 1 / decay) - 1)).rounded()
        if days >= 3 { days = (days * Double.random(in: 0.95...1.05)).rounded() } // fuzz
        return min(max(days, 1), maxInterval)
    }

    /// Grade: correct → Good (3), wrong → Again (1).
    static func next(_ c: KCard, correct: Bool, now: Date = Date()) -> KCard {
        var c = c
        let g = correct ? 3 : 1
        let minute = 60.0, day = 86_400.0
        switch c.state {
        case .new:
            c.stability = initS(g); c.difficulty = initD(g)
            c.state = .learning
            c.due = now.addingTimeInterval(correct ? 10 * minute : minute)
        case .learning, .relearning:
            c.difficulty = nextD(c.difficulty, g)
            c.stability = shortS(c.stability, g)
            if correct { c.state = .review; c.due = now.addingTimeInterval(interval(c.stability) * day) }
            else { c.due = now.addingTimeInterval(5 * minute) }
        case .review:
            let t = max(0, now.timeIntervalSince(c.lastReview ?? now) / day)
            let ret = r(t, c.stability)
            c.difficulty = nextD(c.difficulty, g)
            if correct {
                c.stability = recallS(c.difficulty, c.stability, ret, g)
                c.due = now.addingTimeInterval(interval(c.stability) * day)
            } else {
                c.stability = forgetS(c.difficulty, c.stability, ret)
                c.state = .relearning; c.lapses += 1
                c.due = now.addingTimeInterval(10 * minute)
            }
        }
        c.lastReview = now
        c.reps += 1
        return c
    }
}

/// Learner progress, saved as JSON in Application Support.
@Observable final class KoineProgress {
    struct Data: Codable {
        var lessonsDone = 0
        var cards: [Int: KCard] = [:]
        var versesRead: [Int] = []
        var xp = 0
        var streak = 0
        var lastDay = ""
        var ipaSystem = PronSystem.modern
        var showIpa = true
    }

    var d: Data { didSet { save() } }

    private static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("koine-progress.json")
    }()

    init() {
        d = (try? JSONDecoder().decode(Data.self, from: Foundation.Data(contentsOf: Self.url))) ?? Data()
    }

    private func save() {
        if let b = try? JSONEncoder().encode(d) { try? b.write(to: Self.url, options: .atomic) }
    }

    private static func dayString(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }
    private var today: String { Self.dayString(Date()) }
    private var yesterday: String { Self.dayString(Date().addingTimeInterval(-86_400)) }

    func grade(_ id: Int, correct: Bool) {
        d.cards[id] = FSRS.next(d.cards[id] ?? KCard(), correct: correct)
    }

    func dueIds(limit: Int = 20) -> [Int] {
        let now = Date()
        return d.cards.filter { $0.value.due <= now }.sorted { $0.value.due < $1.value.due }.prefix(limit).map(\.key)
    }

    func addXp(_ n: Int) {
        d.xp += n
        if d.lastDay != today {
            d.streak = d.lastDay == yesterday ? d.streak + 1 : 1
            d.lastDay = today
        }
    }

    /// Streak shown on home: 0 if a day was missed.
    var liveStreak: Int { d.lastDay == today || d.lastDay == yesterday ? d.streak : 0 }
}

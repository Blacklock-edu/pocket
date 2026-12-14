import SwiftUI
import SwiftTerm

/// Owns the WebSocket to claude-remote's /ws and the SwiftTerm view.
/// Protocol: text/binary frames = keystrokes; "\0" + JSON = control ({resize}, {scroll}, {exitCopy}).
@MainActor @Observable final class TermConnection: NSObject, TerminalViewDelegate {
    enum Status { case wait, ok, bad }
    var status = Status.wait
    @ObservationIgnored let view: SwiftTerm.TerminalView
    @ObservationIgnored private var task: URLSessionWebSocketTask?
    @ObservationIgnored private var retry = 0
    @ObservationIgnored private var retryWork: DispatchWorkItem?
    @ObservationIgnored private var wanted = true
    @ObservationIgnored private var scrollAcc: CGFloat = 0
    @ObservationIgnored private var lastPanY: CGFloat = 0
    @ObservationIgnored private var cols = 80
    @ObservationIgnored private var rows = 24
    let host: RHost
    let session: String
    var fontSize: CGFloat {
        didSet { UserDefaults.standard.set(Double(fontSize), forKey: "cr.fontSize"); view.font = Self.font(fontSize) }
    }

    static func font(_ s: CGFloat) -> UIFont { .monospacedSystemFont(ofSize: s, weight: .regular) }

    init(host: RHost, session: String) {
        self.host = host
        self.session = session
        let fs = UserDefaults.standard.double(forKey: "cr.fontSize")
        fontSize = fs > 0 ? CGFloat(fs) : 12
        view = SwiftTerm.TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), font: Self.font(fs > 0 ? CGFloat(fs) : 12))
        super.init()
        view.terminalDelegate = self
        view.nativeBackgroundColor = .black
        view.nativeForegroundColor = UIColor(red: 0.925, green: 0.925, blue: 0.925, alpha: 1)
        view.backgroundColor = .black
        // tmux owns the scrollback: swipes go to tmux copy-mode instead of local scrolling.
        view.isScrollEnabled = false
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        view.addGestureRecognizer(pan)
    }

    // MARK: socket

    func connect() {
        retryWork?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        guard wanted, var c = URLComponents(string: host.url) else { return }
        status = .wait
        c.scheme = c.scheme == "http" ? "ws" : "wss"
        c.path = "/ws"
        c.queryItems = [.init(name: "t", value: host.token), .init(name: "s", value: session),
                        .init(name: "cols", value: String(cols)), .init(name: "rows", value: String(rows))]
        guard let url = c.url else { return }
        let ws = URLSession.shared.webSocketTask(with: url)
        task = ws
        ws.resume()
        receive(ws)
        // First successful frame marks the connection as up; also push our size.
        sendCtl(["resize": [cols, rows]])
    }

    private func receive(_ ws: URLSessionWebSocketTask) {
        ws.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, ws === self.task else { return }
                switch result {
                case .success(let msg):
                    self.status = .ok
                    self.retry = 0
                    switch msg {
                    case .string(let s): self.view.feed(text: s)
                    case .data(let d): self.view.feed(byteArray: ArraySlice(d))
                    @unknown default: break
                    }
                    self.receive(ws)
                case .failure:
                    self.status = .bad
                    self.scheduleRetry()
                }
            }
        }
    }

    private func scheduleRetry() {
        guard wanted, UIApplication.shared.applicationState == .active else { return }
        let delay = min(8.0, 0.5 * pow(2, Double(retry)))
        retry += 1
        let w = DispatchWorkItem { [weak self] in self?.connect() }
        retryWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    func resumeIfNeeded() {
        guard wanted else { return }
        if task == nil || task?.state != .running || status == .bad { retry = 0; connect() }
    }

    func close() {
        wanted = false
        retryWork?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    func send(_ s: String) { task?.send(.string(s)) { _ in } }

    func sendCtl(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj), let j = String(data: d, encoding: .utf8) else { return }
        send("\u{0}" + j)
    }

    /// Compose box: multi-line text goes as a bracketed paste, then Enter.
    func submit(_ text: String) {
        sendCtl(["exitCopy": true])
        if !text.isEmpty { send(text.contains("\n") ? "\u{1b}[200~\(text)\u{1b}[201~" : text) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.send("\r") }
    }

    func key(_ k: String) {
        if k == "\u{1b}" || k == "\u{3}" { sendCtl(["exitCopy": true]) }
        send(k)
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let y = g.translation(in: view).y
        switch g.state {
        case .began: lastPanY = 0; scrollAcc = 0
        case .changed:
            scrollAcc += y - lastPanY
            lastPanY = y
            let lineH = fontSize * 1.2
            let n = Int(scrollAcc / lineH)
            if n != 0 { scrollAcc -= CGFloat(n) * lineH; sendCtl(["scroll": n]) } // down = older output
        default: break
        }
    }

    // MARK: TerminalViewDelegate

    func send(source: SwiftTerm.TerminalView, data: ArraySlice<UInt8>) {
        sendCtl(["exitCopy": true])
        send(String(decoding: data, as: UTF8.self))
    }
    func sizeChanged(source: SwiftTerm.TerminalView, newCols: Int, newRows: Int) {
        cols = newCols; rows = newRows
        sendCtl(["resize": [newCols, newRows]])
    }
    func scrolled(source: SwiftTerm.TerminalView, position: Double) {}
    func setTerminalTitle(source: SwiftTerm.TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: SwiftTerm.TerminalView, directory: String?) {}
    func requestOpenLink(source: SwiftTerm.TerminalView, request: TerminalLinkRequest) {
        if let u = URL(string: request.link) { UIApplication.shared.open(u) }
    }
    func rangeChanged(source: SwiftTerm.TerminalView, startY: Int, endY: Int) {}
}

private struct TermView: UIViewRepresentable {
    let conn: TermConnection
    func makeUIView(context: Context) -> SwiftTerm.TerminalView { conn.view }
    func updateUIView(_ v: SwiftTerm.TerminalView, context: Context) {}
}

struct TerminalScreen: View {
    let host: RHost
    let session: String
    @State private var conn: TermConnection
    @State private var text = ""
    @FocusState private var composing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase

    init(host: RHost, session: String) {
        self.host = host
        self.session = session
        _conn = State(initialValue: TermConnection(host: host, session: session))
    }

    private let keys: [(String, String)] = [("esc", "\u{1b}"), ("⇧⇥", "\u{1b}[Z"), ("⇥", "\t"), ("^C", "\u{3}"),
                                            ("↑", "\u{1b}[A"), ("↓", "\u{1b}[B"), ("←", "\u{1b}[D"), ("→", "\u{1b}[C"), ("⏎", "\r")]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { conn.close(); dismiss() } label: { Image(systemName: "chevron.left").font(.title3.weight(.semibold)) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(session).font(.subheadline.monospaced().weight(.semibold))
                    Text(host.name).font(.caption2).foregroundStyle(.secondary)
                }
                Circle().fill(conn.status == .ok ? Color.green : conn.status == .bad ? Color.red : Color.yellow).frame(width: 8, height: 8)
                Spacer()
                Button("A−") { conn.fontSize = max(8, conn.fontSize - 1) }
                Button("A+") { conn.fontSize = min(22, conn.fontSize + 1) }
            }
            .padding(.horizontal).padding(.vertical, 8)
            TermView(conn: conn)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(keys, id: \.0) { label, seq in
                        Button(label) { conn.key(seq) }
                            .font(.system(size: 15, design: .monospaced))
                            .frame(minWidth: 40, minHeight: 34)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.12)))
                    }
                    Button { if conn.view.isFirstResponder { _ = conn.view.resignFirstResponder() } else { _ = conn.view.becomeFirstResponder() } } label: {
                        Image(systemName: "keyboard")
                    }
                    .frame(minWidth: 40, minHeight: 34)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.12)))
                }
                .padding(.horizontal, 8)
            }
            .buttonStyle(.plain)
            .padding(.vertical, 6)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("message", text: $text)
                    .focused($composing)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.1)))
                    .onSubmit(send)
                    .submitLabel(.send)
                Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title) }
            }
            .padding(.horizontal, 8).padding(.bottom, 8)
        }
        .background(Color.black)
        .tint(Color(red: 0.85, green: 0.47, blue: 0.34))
        .onAppear { conn.connect() }
        .onDisappear { conn.close() }
        .onChange(of: phase) { _, p in if p == .active { conn.resumeIfNeeded() } }
    }

    private func send() {
        conn.submit(text)
        text = ""
    }
}

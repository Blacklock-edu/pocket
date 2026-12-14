import SwiftUI
import UIKit

/// Scrolling script. The "reading line" is `readingY` points from the top of the view;
/// insets let the first line start there and the last line scroll up to it.
final class PrompterTextView: UITextView, UITextViewDelegate {
    var speed: CGFloat = 40 // points per second
    var readingY: CGFloat = 16 { didSet { if oldValue != readingY { setNeedsLayout() } } }
    var onTap: (() -> Void)?
    var onPlayingChanged: ((Bool) -> Void)?
    var onUserScrolled: (() -> Void)?
    var pendingOffset: Int?

    private(set) var playing = false
    private let storage = NSTextStorage()
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0
    private var glideTarget: CGFloat? { didSet { wake() } }
    private var styleKey = ""
    private var lastWidth: CGFloat = 0

    init() {
        // TextKit 1 stack so NSLayoutManager geometry queries work.
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        let tc = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        tc.widthTracksTextView = true
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        super.init(frame: .zero, textContainer: tc)
        isEditable = false
        isSelectable = false
        backgroundColor = .clear
        showsVerticalScrollIndicator = false
        alwaysBounceVertical = true
        contentInsetAdjustmentBehavior = .never
        delegate = self
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func tapped() { onTap?() }

    /// The display link only runs while the text is moving (scrolling or gliding), not every frame while idle.
    private func wake() {
        if (playing || glideTarget != nil), link?.isPaused == true { lastTick = 0; link?.isPaused = false }
    }

    func setPlaying(_ p: Bool) {
        guard p != playing else { return }
        playing = p
        wake()
        if p { glideTarget = nil }
        onPlayingChanged?(p)
    }

    func apply(text: String, font: UIFont, color: UIColor, lineSpacing: CGFloat, alignment: NSTextAlignment) {
        let key = "\(text.hashValue)|\(font.fontName)|\(font.pointSize)|\(color)|\(lineSpacing)|\(alignment.rawValue)"
        guard key != styleKey else { return }
        let keep = storage.length > 0 ? readingOffset() : nil
        styleKey = key
        let ps = NSMutableParagraphStyle()
        ps.lineHeightMultiple = lineSpacing
        ps.alignment = alignment
        ps.paragraphSpacing = font.pointSize * 0.4
        attributedText = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: ps,
        ])
        if let keep { layoutIfNeeded(); scroll(toChar: keep) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let inset = UIEdgeInsets(top: readingY, left: 0, bottom: max(bounds.height - readingY, 0), right: 0)
        if textContainerInset != inset || lastWidth != bounds.width {
            let keep = storage.length > 0 && lastWidth > 0 ? readingOffset() : nil
            textContainerInset = inset
            lastWidth = bounds.width
            if let keep { layoutManager.ensureLayout(for: textContainer); scroll(toChar: keep) }
        }
        if let p = pendingOffset, bounds.width > 0 {
            pendingOffset = nil
            layoutManager.ensureLayout(for: textContainer)
            scroll(toChar: p)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, link == nil {
            let l = CADisplayLink(target: WeakTarget(self), selector: #selector(WeakTarget.tick(_:)))
            // Smooth scrolling doesn't need ProMotion's 120 Hz; 60 halves the redraw work.
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common)
            l.isPaused = !(playing || glideTarget != nil)
            link = l
        } else if window == nil {
            link?.invalidate()
            link = nil
        }
    }

    private var maxOffset: CGFloat { max(0, contentSize.height - bounds.height) }

    fileprivate func step(_ l: CADisplayLink) {
        let dt = lastTick == 0 ? 0 : min(l.timestamp - lastTick, 0.1)
        lastTick = l.timestamp
        if isTracking || isDragging || isDecelerating {
            glideTarget = nil
            if !playing { l.isPaused = true }
            return
        }
        var y = contentOffset.y
        if let g = glideTarget {
            y += (g - y) * min(1, CGFloat(dt) * 5)
            if abs(g - y) < 0.5 { y = g; glideTarget = nil }
        } else if playing {
            y += speed * CGFloat(dt)
        } else {
            l.isPaused = true
            return
        }
        y = min(max(y, 0), maxOffset)
        if playing && y >= maxOffset { setPlaying(false) }
        contentOffset = CGPoint(x: 0, y: y)
    }

    // MARK: geometry

    /// UTF-16 offset of the first character on the reading line.
    func readingOffset() -> Int {
        guard storage.length > 0 else { return 0 }
        let p = CGPoint(x: 1, y: contentOffset.y + 1) // container coords: reading line == contentOffset.y
        let gi = layoutManager.glyphIndex(for: p, in: textContainer)
        return layoutManager.characterIndexForGlyph(at: gi)
    }

    private func lineTop(_ ci: Int) -> CGFloat {
        guard storage.length > 0 else { return 0 }
        let gi = layoutManager.glyphIndexForCharacter(at: min(max(ci, 0), storage.length - 1))
        return layoutManager.lineFragmentRect(forGlyphAt: gi, effectiveRange: nil).minY
    }

    func scroll(toChar ci: Int) {
        glideTarget = nil
        contentOffset = CGPoint(x: 0, y: min(lineTop(ci), maxOffset))
    }

    func glide(toChar ci: Int) {
        glideTarget = min(lineTop(ci), maxOffset)
    }

    func toTop() {
        glideTarget = 0
    }

    // MARK: UIScrollViewDelegate

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { onUserScrolled?() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { onUserScrolled?() }
}

private final class WeakTarget: NSObject {
    weak var view: PrompterTextView?
    init(_ v: PrompterTextView) { view = v }
    @objc func tick(_ l: CADisplayLink) {
        if let view { view.step(l) } else { l.invalidate() }
    }
}

/// Lets SwiftUI drive the UIKit prompter.
final class PrompterController: ObservableObject {
    weak var view: PrompterTextView?
    @Published private(set) var playing = false

    func play() { view?.setPlaying(true) }
    func pause() { view?.setPlaying(false) }
    func toggle() { view?.setPlaying(!(view?.playing ?? false)) }
    func toTop() { view?.setPlaying(false); view?.toTop() }
    func glide(to off: Int) { view?.glide(toChar: off) }
    func readingOffset() -> Int { view?.readingOffset() ?? 0 }

    fileprivate func playingChanged(_ p: Bool) {
        DispatchQueue.main.async { self.playing = p }
    }
}

struct PrompterTextRepresentable: UIViewRepresentable {
    let text: String
    let prefs: Prefs
    let readingY: CGFloat
    let alignment: NSTextAlignment
    let startOffset: Int
    let controller: PrompterController
    let onTap: () -> Void
    let onUserScrolled: () -> Void

    func makeUIView(context: Context) -> PrompterTextView {
        let v = PrompterTextView()
        controller.view = v
        v.onPlayingChanged = { [weak controller] p in controller?.playingChanged(p) }
        v.pendingOffset = startOffset
        update(v)
        return v
    }

    func updateUIView(_ v: PrompterTextView, context: Context) { update(v) }

    private func update(_ v: PrompterTextView) {
        v.onTap = onTap
        v.onUserScrolled = onUserScrolled
        v.speed = CGFloat(prefs.speed)
        v.readingY = readingY
        v.apply(text: text, font: prefs.font.uiFont(CGFloat(prefs.textSize)), color: prefs.color.ui,
                lineSpacing: CGFloat(prefs.lineSpacing), alignment: alignment)
    }
}

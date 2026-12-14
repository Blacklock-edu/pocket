import SwiftUI
import UIKit

struct RecordView: View {
    let script: Script

    @Environment(ScriptStore.self) private var store
    @Environment(PrompterSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var camera = CameraEngine()
    @StateObject private var prompter = PrompterController()

    @State private var text = ""
    @State private var startOffset = 0
    @State private var follower: VoiceFollower?
    @State private var listening = false
    @State private var heardAt = Date.distantPast
    @State private var showSettings = false
    @State private var countdown: Int?
    @State private var islandLeft = true
    @State private var orientation: UIInterfaceOrientation = .portrait
    @State private var dragStart: Double?
    @State private var adjusting = false
    @State private var pinchStart: Double?
    @State private var isLandscape = false

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            layout(geo, frames: Frames(geo: geo, islandLeft: islandLeft, p: settings.p))
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .onChange(of: landscape, initial: true) { _, l in isLandscape = l; refreshOrientation() }
        }
        .ignoresSafeArea()
        .background(Color.black)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .overlay { countdownOverlay }
        .overlay(alignment: .top) { toast }
        .sheet(isPresented: $showSettings) {
            PrompterSettingsView(recording: camera.recording, landscape: isLandscape, onAdjustLayout: {
                prompter.pause()
                adjusting = true
            })
            .environment(settings)
        }
        .onAppear(perform: setUp)
        .onDisappear(perform: tearDown)
        .onChange(of: settings.p.camera) { _, cfg in camera.reconfigure(cfg, orientation: orientation) }
        .onChange(of: settings.p.voiceFollow) { _, on in setVoiceFollow(on) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                if camera.recording { camera.stopRecording() }
                pauseAll()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { refreshOrientation() }
        }
    }

    // MARK: - layouts

    /// Where everything goes. One fixed view tree, repositioned per orientation, so the camera
    /// preview and the prompter keep their identity (and state) when the phone rotates.
    private struct Frames {
        var landscape: Bool
        var meters: CGRect
        var prompter: CGRect
        var preview: CGRect
        /// Black strip beside the preview for the controls, battery and audio format.
        var panel: CGRect
        var readingY: CGFloat
        var bottomInset: CGFloat
        /// Grab area for resizing the prompter.
        var divider: CGRect
        /// Where the text actually sits inside the prompter (absolute coordinates).
        var text: CGRect = .zero
        var topHandle: CGRect = .zero
        var bottomHandle: CGRect = .zero
        /// Preview height at full size (scale 1), for turning drags into a scale.
        var previewFullH: CGFloat = 1
        var previewHandle: CGRect = .zero
        var panelScale: CGFloat = 1
        var panelHandle: CGRect = .zero

        init(geo: GeometryProxy, islandLeft: Bool, p: Prefs) {
            let widthFrac = p.promptWidthLandscape, heightFrac = p.promptHeightPortrait
            let W = geo.size.width, H = geo.size.height
            let ins = geo.safeAreaInsets
            landscape = W > H
            bottomInset = ins.bottom
            panelScale = CGFloat(Self.clampPanel(landscape ? p.panelScaleLandscape : p.panelScalePortrait))
            // Room kept for the panel next to a full-size preview; shrinks with the panel.
            let reserve = (124 * panelScale).rounded()
            if landscape {
                // The safe-area inset is wider than the island itself: hug the island so text sits right by the lens.
                let edge = max(max(ins.leading, ins.trailing) - 10, 44)
                let pw = (W * CGFloat(widthFrac)).rounded()
                // Island side: meters, prompter, then the preview (16:9) at the top with the control panel
                // in the black space below it (at least 124 pt tall, shrinking the preview if needed).
                let rw = W - edge - pw
                let rx = islandLeft ? edge + pw : 0
                let fullH = min((rw * 9 / 16).rounded(), H - reserve)
                previewFullH = fullH
                let pvh = (fullH * CGFloat(Self.clampScale(p.previewScaleLandscape))).rounded()
                let pvw = (pvh * 16 / 9).rounded()
                if islandLeft {
                    meters = CGRect(x: 0, y: H / 2 + 70, width: edge, height: H / 2 - 70 - max(ins.bottom, 16))
                    prompter = CGRect(x: edge, y: 0, width: pw, height: H)
                    preview = CGRect(x: rx, y: 0, width: pvw, height: pvh)
                } else {
                    preview = CGRect(x: rw - pvw, y: 0, width: pvw, height: pvh)
                    prompter = CGRect(x: rw, y: 0, width: pw, height: H)
                    meters = CGRect(x: prompter.maxX, y: H / 2 + 70, width: edge, height: H / 2 - 70 - max(ins.bottom, 16))
                }
                panel = CGRect(x: rx, y: pvh, width: rw, height: H - pvh)
                let bx = islandLeft ? prompter.maxX : prompter.minX
                divider = CGRect(x: bx - 14, y: H / 2 - 45, width: 28, height: 90)
                text = Self.textRect(prompter, p.textTopLandscape, p.textBottomLandscape)
                // Lens is halfway up the side: read at that height when the text area allows it.
                // Lens is halfway up the side: centre the reading line on it (a touch above, where the eyes sit
                // when looking at the lens), when the text area allows it.
                let lineH = CGFloat(p.textSizeLandscape * p.lineSpacingLandscape * 1.2)
                readingY = min(max((H / 2 - lineH * 0.65).rounded() - text.minY, 8), max(text.height - 40, 8))
            } else {
                // Start just under the island (its bottom is ~10 pt above the safe-area line), close to the lens.
                let top = max(ins.top - 10, 20)
                let ph = (H * CGFloat(heightFrac)).rounded()
                meters = CGRect(x: 0, y: top + 6, width: 34, height: ph - 12)
                prompter = CGRect(x: 34, y: top, width: W - 34, height: ph)
                // Below the prompter: the preview (9:16) on the left, the panel in the black space on the right.
                let areaY = top + ph
                let areaH = H - areaY - max(ins.bottom, 8)
                let fullW = min((areaH * 9 / 16).rounded(), W - reserve)
                previewFullH = min(areaH, (fullW * 16 / 9).rounded())
                let pvw = (fullW * CGFloat(Self.clampScale(p.previewScalePortrait))).rounded()
                let pvh = min(areaH, (pvw * 16 / 9).rounded())
                preview = CGRect(x: 0, y: areaY, width: pvw, height: pvh)
                panel = CGRect(x: pvw, y: areaY, width: W - pvw, height: H - areaY)
                divider = CGRect(x: W / 2 - 45, y: prompter.maxY - 14, width: 90, height: 28)
                text = Self.textRect(prompter, p.textTopPortrait, p.textBottomPortrait)
                readingY = 4
            }
            topHandle = CGRect(x: text.midX - 45, y: text.minY - 4, width: 90, height: 28)
            bottomHandle = CGRect(x: text.midX - 45, y: text.maxY - 24, width: 90, height: 28)
            // Bottom corner of the preview that faces the panel.
            let cx = landscape && !islandLeft ? preview.minX : preview.maxX
            previewHandle = CGRect(x: cx - 22, y: preview.maxY - 22, width: 44, height: 44)
            // Top middle of the panel: away from the screen's bottom edge (where the home gesture takes the drag)
            // and just below the preview's and prompter's handles, so it never sits under them.
            panelHandle = CGRect(x: panel.midX - 22, y: panel.minY + 26, width: 44, height: 44)
        }

        static func clampScale(_ s: Double) -> Double { min(max(s, 0.35), 1) }
        static func clampPanel(_ s: Double) -> Double { min(max(s, 0.55), 1.3) }

        private static func textRect(_ r: CGRect, _ top: Double, _ bottom: Double) -> CGRect {
            let t = min(max(top, 0), 0.85), b = min(max(bottom, t + 0.15), 1)
            return CGRect(x: r.minX, y: r.minY + r.height * CGFloat(t),
                          width: r.width, height: r.height * CGFloat(b - t))
        }
    }

    private func layout(_ geo: GeometryProxy, frames f: Frames) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            MeterView(levels: camera.levels)
                .frame(width: f.meters.width, height: f.meters.height)
                .offset(x: f.meters.minX, y: f.meters.minY)
            prompterColumn(f)
                .frame(width: f.prompter.width, height: f.prompter.height)
                .offset(x: f.prompter.minX, y: f.prompter.minY)
            previewPanel(f)
                .frame(width: f.preview.width, height: f.preview.height)
                .offset(x: f.preview.minX, y: f.preview.minY)
            // The panel is laid out at 1/scale of its space and scaled to fit, so everything in it shrinks or grows together.
            sidePanel(f)
                .frame(width: f.panel.width / f.panelScale, height: f.panel.height / f.panelScale)
                .scaleEffect(f.panelScale, anchor: .topLeading)
                .frame(width: f.panel.width, height: f.panel.height, alignment: .topLeading)
                .offset(x: f.panel.minX, y: f.panel.minY)
            if adjusting { adjustOverlay(f, size: geo.size) }
        }
    }

    private enum Handle { case size, top, bottom, preview, panel }

    /// Shown only in "Adjust prompter area" mode.
    @ViewBuilder
    private func adjustOverlay(_ f: Frames, size: CGSize) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .stroke(Color.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .frame(width: f.text.width - 8, height: f.text.height - 8)
            .offset(x: f.text.minX + 4, y: f.text.minY + 4)
            .allowsHitTesting(false)
        handle(.size, rect: f.divider, vertical: f.landscape, f: f, size: size)
        handle(.top, rect: f.topHandle, vertical: false, f: f, size: size)
        handle(.bottom, rect: f.bottomHandle, vertical: false, f: f, size: size)
        RoundedRectangle(cornerRadius: 4)
            .stroke(Color.yellow, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .frame(width: f.preview.width, height: f.preview.height)
            .offset(x: f.preview.minX, y: f.preview.minY)
            .allowsHitTesting(false)
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 26, height: 26)
            .background(Circle().fill(Color.yellow))
            .shadow(color: .black.opacity(0.6), radius: 2)
            .frame(width: f.previewHandle.width, height: f.previewHandle.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in drag(.preview, translation: g.translation, f: f, size: size) }
                    .onEnded { _ in dragStart = nil }
            )
            .offset(x: f.previewHandle.minX, y: f.previewHandle.minY)
        RoundedRectangle(cornerRadius: 6)
            .stroke(Color.yellow.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
            .frame(width: f.panel.width - 6, height: f.panel.height - 6)
            .offset(x: f.panel.minX + 3, y: f.panel.minY + 3)
            .allowsHitTesting(false)
        Image(systemName: "plus.forwardslash.minus")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 30, height: 30)
            .background(Circle().fill(Color.yellow))
            .shadow(color: .black.opacity(0.6), radius: 2)
            .frame(width: f.panelHandle.width, height: f.panelHandle.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in drag(.panel, translation: g.translation, f: f, size: size) }
                    .onEnded { _ in dragStart = nil }
            )
            .offset(x: f.panelHandle.minX, y: f.panelHandle.minY)
            .accessibilityLabel("Button size")
        HStack(spacing: 12) {
            Button("Reset") { settings.p.resetLayout(landscape: f.landscape) }
                .buttonStyle(.bordered)
            Button("Done") { adjusting = false }
                .buttonStyle(.borderedProminent)
        }
        .tint(.yellow)
        .foregroundStyle(.black)
        .fixedSize()
        .position(x: f.preview.midX, y: f.preview.midY)
    }

    private func handle(_ kind: Handle, rect: CGRect, vertical: Bool, f: Frames, size: CGSize) -> some View {
        Capsule()
            .fill(Color.yellow)
            .frame(width: vertical ? 6 : 48, height: vertical ? 48 : 6)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in drag(kind, translation: g.translation, f: f, size: size) }
                    .onEnded { _ in dragStart = nil }
            )
            .offset(x: rect.minX, y: rect.minY)
    }

    private func drag(_ kind: Handle, translation t: CGSize, f: Frames, size: CGSize) {
        let L = f.landscape
        switch kind {
        case .size:
            if dragStart == nil { dragStart = L ? settings.p.promptWidthLandscape : settings.p.promptHeightPortrait }
            guard let s0 = dragStart else { return }
            if L {
                let d = Double(t.width / max(size.width, 1))
                settings.p.promptWidthLandscape = min(max(islandLeft ? s0 + d : s0 - d, 0.18), 0.55)
            } else {
                settings.p.promptHeightPortrait = min(max(s0 + Double(t.height / max(size.height, 1)), 0.18), 0.7)
            }
        case .top:
            if dragStart == nil { dragStart = L ? settings.p.textTopLandscape : settings.p.textTopPortrait }
            guard let s0 = dragStart else { return }
            let bottom = L ? settings.p.textBottomLandscape : settings.p.textBottomPortrait
            let v = min(max(s0 + Double(t.height / max(f.prompter.height, 1)), 0), bottom - 0.15)
            if L { settings.p.textTopLandscape = v } else { settings.p.textTopPortrait = v }
        case .bottom:
            if dragStart == nil { dragStart = L ? settings.p.textBottomLandscape : settings.p.textBottomPortrait }
            guard let s0 = dragStart else { return }
            let top = L ? settings.p.textTopLandscape : settings.p.textTopPortrait
            let v = min(max(s0 + Double(t.height / max(f.prompter.height, 1)), top + 0.15), 1)
            if L { settings.p.textBottomLandscape = v } else { settings.p.textBottomPortrait = v }
        case .preview:
            // Drag the corner down/out to grow, up/in to shrink.
            if dragStart == nil { dragStart = L ? settings.p.previewScaleLandscape : settings.p.previewScalePortrait }
            guard let s0 = dragStart else { return }
            let v = Frames.clampScale(s0 + Double(t.height / max(f.previewFullH, 1)))
            if L { settings.p.previewScaleLandscape = v } else { settings.p.previewScalePortrait = v }
        case .panel:
            // Drag down to make the buttons bigger, up to make them smaller (about 270 pt from smallest to biggest).
            if dragStart == nil { dragStart = L ? settings.p.panelScaleLandscape : settings.p.panelScalePortrait }
            guard let s0 = dragStart else { return }
            let v = Frames.clampPanel(s0 + Double(t.height / 270))
            if L { settings.p.panelScaleLandscape = v } else { settings.p.panelScalePortrait = v }
        }
    }

    // MARK: - prompter

    private func prompterColumn(_ f: Frames) -> some View {
        let p = settings.p.oriented(f.landscape)
        return PrompterTextRepresentable(
            text: text, prefs: p, readingY: f.readingY,
            alignment: (f.landscape ? p.alignLandscape : p.alignPortrait).ns,
            startOffset: startOffset,
            controller: prompter,
            onTap: { togglePrompting() },
            onUserScrolled: { follower?.sync(toOffset: prompter.readingOffset()) }
        )
        .padding(.leading, f.landscape && islandLeft ? 6 : f.landscape ? 12 : 16)
        .padding(.trailing, f.landscape && !islandLeft ? 6 : 10)
        .frame(height: f.text.height)
        .offset(y: f.text.minY - f.prompter.minY)
        .frame(width: f.prompter.width, height: f.prompter.height, alignment: .topLeading)
        .background(Color.black)
        .clipped()
    }

    private var voiceIcon: some View {
        let on = settings.p.voiceFollow
        let hearing = on && listening && Date().timeIntervalSince(heardAt) < 1.5
        return Button { settings.p.voiceFollow.toggle() } label: {
            Image(systemName: "waveform")
                .symbolEffect(.variableColor.iterative, isActive: hearing)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(on ? Color.green : Color.gray)
                .frame(width: 38, height: 34)
        }
        .accessibilityLabel(on ? "Voice follow on" : "Voice follow off")
    }

    private var controlBar: some View {
        @Bindable var s = settings
        let active = settings.p.voiceFollow ? listening : prompter.playing
        return HStack(spacing: 0) {
            Button { dismiss() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                    Text("Scripts").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(Color.accentColor)
                .padding(.leading, 8)
                .padding(.trailing, 4)
                .frame(height: 34)
            }
            .fixedSize()
            if !settings.p.voiceFollow {
                stepper(icon: Image(systemName: "bolt.fill"), minus: { s.p.speed = max(5, s.p.speed - 5) },
                        plus: { s.p.speed = min(300, s.p.speed + 5) })
                    .accessibilityLabel("Scroll speed")
            }
            stepper(icon: Text("Tt"), minus: { s.p.textSizeLandscape = max(12, s.p.textSizeLandscape - 2) },
                    plus: { s.p.textSizeLandscape = min(96, s.p.textSizeLandscape + 2) })
                .accessibilityLabel("Text size")
            voiceIcon
            Button { togglePrompting() } label: {
                Image(systemName: active ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 36)
        .background(Capsule().fill(Color(white: 0.11)))
    }

    /// Everything that isn't the prompter or the picture, in the black space by the preview:
    /// below it in landscape, beside it in portrait.
    @ViewBuilder private func sidePanel(_ f: Frames) -> some View {
        if f.landscape { bottomPanel(f) } else { rightPanel(f) }
    }

    private func bottomPanel(_ f: Frames) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                BatteryView()
                audioFormatLabel()
                Spacer()
                if !camera.badge.isEmpty { formatMenu }
            }
            HStack(spacing: 12) {
                controlBar.frame(width: settings.p.voiceFollow ? 230 : 310)
                Spacer(minLength: 4)
                RoundIcon(systemName: "arrow.triangle.2.circlepath.camera") { settings.p.front.toggle() }
                    .disabled(camera.recording).opacity(camera.recording ? 0.4 : 1)
                RecordButton(recording: camera.recording, armed: countdown != nil, action: recordTapped)
                RoundIcon(systemName: "gearshape.fill") { showSettings = true }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .padding(.bottom, max(f.bottomInset / f.panelScale, 8))
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private func rightPanel(_ f: Frames) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                BatteryView()
                audioFormatLabel()
            }
            .fixedSize()
            if !camera.badge.isEmpty { formatMenu.minimumScaleFactor(0.7) }
            HStack(alignment: .top, spacing: 6) {
                controlColumn
                VStack(spacing: 0) {
                    RoundIcon(systemName: "arrow.triangle.2.circlepath.camera") { settings.p.front.toggle() }
                        .disabled(camera.recording).opacity(camera.recording ? 0.4 : 1)
                    Spacer(minLength: 10)
                    RecordButton(recording: camera.recording, armed: countdown != nil, action: recordTapped)
                    Spacer(minLength: 10)
                    RoundIcon(systemName: "gearshape.fill") { showSettings = true }
                }
                .frame(width: 66)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.top, 12)
        .padding(.bottom, max(f.bottomInset / f.panelScale, 12))
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    /// The prompter controls as a vertical strip.
    private var controlColumn: some View {
        @Bindable var s = settings
        let on = settings.p.voiceFollow
        let active = on ? listening : prompter.playing
        let hearing = on && listening && Date().timeIntervalSince(heardAt) < 1.5
        return VStack(spacing: 2) {
            Button { dismiss() } label: {
                VStack(spacing: 1) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                    Text("Scripts").font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(Color.accentColor)
                .frame(width: 46, height: 40)
            }
            if !on {
                vStepper(icon: Image(systemName: "bolt.fill"), minus: { s.p.speed = max(5, s.p.speed - 5) },
                         plus: { s.p.speed = min(300, s.p.speed + 5) })
                    .accessibilityLabel("Scroll speed")
            }
            vStepper(icon: Text("Tt"), minus: { s.p.textSize = max(12, s.p.textSize - 2) },
                     plus: { s.p.textSize = min(96, s.p.textSize + 2) })
                .accessibilityLabel("Text size")
            Button { togglePrompting() } label: {
                Image(systemName: active ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 40)
            }
            Button { settings.p.voiceFollow.toggle() } label: {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, isActive: hearing)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(on ? Color.green : Color.gray)
                    .frame(width: 46, height: 40)
            }
            .accessibilityLabel(on ? "Voice follow on" : "Voice follow off")
        }
        .padding(.vertical, 4)
        .background(Capsule().fill(Color(white: 0.1)))
    }

    private func vStepper(icon: some View, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Button(action: plus) { Image(systemName: "plus").frame(width: 46, height: 30) }
            icon
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(white: 0.85))
                .frame(height: 18)
            Button(action: minus) { Image(systemName: "minus").frame(width: 46, height: 30) }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Color(white: 0.6))
    }

    private func stepper(icon: some View, minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: minus) { Image(systemName: "minus").frame(width: 26, height: 34) }
            icon
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(white: 0.85))
                .frame(maxWidth: .infinity)
            Button(action: plus) { Image(systemName: "plus").frame(width: 26, height: 34) }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(Color(white: 0.6))
        .frame(maxWidth: .infinity)
    }

    // MARK: - preview

    private func previewPanel(_ f: Frames) -> some View {
        let landscape = f.landscape
        return CameraPreview(camera: camera, showGrid: settings.p.grid, running: camera.running)
            .overlay(alignment: landscape && !islandLeft ? .topTrailing : .topLeading) {
                if let start = camera.recordStart {
                    RecPill(start: start).padding(14)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            // Pinch the picture to resize it (any time, even while recording: it only changes the on-screen view).
            .gesture(
                MagnifyGesture()
                    .onChanged { g in
                        if pinchStart == nil { pinchStart = landscape ? settings.p.previewScaleLandscape : settings.p.previewScalePortrait }
                        guard let s0 = pinchStart else { return }
                        let v = Frames.clampScale(s0 * Double(g.magnification))
                        if landscape { settings.p.previewScaleLandscape = v } else { settings.p.previewScalePortrait = v }
                    }
                    .onEnded { _ in pinchStart = nil }
            )
    }

    /// The format badge doubles as a quick menu for resolution, frame rate and codec.
    private var formatMenu: some View {
        @Bindable var s = settings
        return Menu {
            Picker("Resolution", selection: $s.p.resolution) {
                ForEach(Resolution.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Frame rate", selection: $s.p.fps) {
                ForEach([24, 25, 30, 60], id: \.self) { Text("\($0) fps").tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Codec", selection: $s.p.codec) {
                ForEach(Codec.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Audio", selection: $s.p.audioCodec) {
                ForEach(AudioCodec.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            Pill {
                HStack(spacing: 4) {
                    Text(camera.badge)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }
            }
        }
        .disabled(camera.recording)
        .opacity(camera.recording ? 0.6 : 1)
    }

    /// Audio format (tap to switch AAC / PCM). Sits above the island in landscape,
    /// left of it in portrait.
    private func audioFormatLabel() -> some View {
        Button {
            settings.p.audioCodec = settings.p.audioCodec == .aac ? .pcm : .aac
        } label: {
            let lines = VStack(spacing: 1) {
                Text(settings.p.audioCodec.short)
                    .font(.system(size: 11, weight: .bold))
                Text(camera.stereoActive ? "Stereo" : "Mono")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(Color(white: 0.6))
            }
            HStack(spacing: 5) {
                Image(systemName: "mic.fill").font(.system(size: 12))
                lines
            }
        }
        .foregroundStyle(.white)
        .disabled(camera.recording)
        .opacity(camera.recording ? 0.6 : 1)
        .accessibilityLabel("Audio format \(settings.p.audioCodec.short)")
    }

    // MARK: - overlays

    @ViewBuilder
    private var countdownOverlay: some View {
        if let c = countdown {
            Text("\(c)")
                .font(.system(size: 120, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(radius: 12)
                .transition(.scale.combined(with: .opacity))
                .id(c)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let m = camera.message {
            Text(m)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(.black.opacity(0.75)))
                .padding(.top, 50)
                .task(id: m) {
                    try? await Task.sleep(for: .seconds(3))
                    if camera.message == m { camera.message = nil }
                }
        }
    }

    // MARK: - actions

    private func setUp() {
        text = store.text(script.id)
        startOffset = settings.position(script.id)
        UIApplication.shared.isIdleTimerDisabled = true
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        refreshOrientation()
        camera.start(settings.p.camera, orientation: orientation)
        if settings.p.voiceFollow { setVoiceFollow(true) }
    }

    private func tearDown() {
        settings.setPosition(script.id, prompter.readingOffset())
        if camera.recording { camera.stopRecording() }
        stopListening()
        follower = nil
        camera.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func refreshOrientation() {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let o = scene?.effectiveGeometry.interfaceOrientation ?? .portrait
        orientation = o
        // Interface "landscape right" means the top of the phone (camera) is on the left.
        islandLeft = o != .landscapeLeft
        camera.updateOrientation(o)
        camera.applyPreviewRotation()
    }

    private func recordTapped() {
        if camera.recording {
            camera.stopRecording()
            pauseAll()
            return
        }
        if countdown != nil { countdown = nil; camera.setStandby(true); return } // cancel the countdown
        let n = settings.p.countdown
        // Wake the camera to full frame rate during the countdown so exposure and stabilisation settle.
        if n <= 0 { beginTake() } else { camera.setStandby(false); withAnimation { countdown = n }; tick() }
    }

    private func tick() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let c = countdown else { return }
            if c <= 1 {
                countdown = nil
                beginTake()
            } else {
                withAnimation { countdown = c - 1 }
                tick()
            }
        }
    }

    private func beginTake() {
        camera.startRecording()
        if settings.p.voiceFollow {
            if !listening { startListening() }
        } else if settings.p.scrollOnRecord {
            prompter.play()
        }
    }

    private func pauseAll() {
        prompter.pause()
        if listening { stopListening() }
    }

    private func togglePrompting() {
        if settings.p.voiceFollow {
            if listening { stopListening() } else { startListening() }
        } else {
            prompter.toggle()
        }
    }

    // MARK: - voice follow

    private func setVoiceFollow(_ on: Bool) {
        if on {
            prompter.pause()
            VoiceFollower.authorize { ok in
                guard ok else {
                    settings.p.voiceFollow = false
                    camera.message = "Speech recognition is off. Turn it on in Settings › Prompter Cam."
                    return
                }
                startListening()
            }
        } else {
            stopListening()
            follower = nil
        }
    }

    private func startListening() {
        if follower == nil {
            let f = VoiceFollower(script: text)
            f.onPosition = { prompter.glide(to: $0) }
            f.onHeard = { heardAt = Date() }
            f.onError = { camera.message = $0 }
            follower = f
        }
        guard let f = follower else { return }
        f.sync(toOffset: prompter.readingOffset())
        camera.audioTap = { [weak f] sb in f?.append(sb) }
        f.start()
        listening = true
    }

    private func stopListening() {
        camera.audioTap = nil
        follower?.stop()
        listening = false
    }
}

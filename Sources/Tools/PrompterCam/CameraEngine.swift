import AVFoundation
import Combine
import Photos
import UIKit

/// Peak levels per channel, 0...1 (mapped from -60...0 dBFS).
struct AudioLevels: Equatable {
    var left: Float = 0
    var right: Float = 0
}

/// Capture session + AVAssetWriter recorder. Audio buffers also feed the meters and voice follow.
final class CameraEngine: NSObject, ObservableObject, @unchecked Sendable,
    AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {

    let session = AVCaptureSession()

    @Published private(set) var running = false
    @Published private(set) var recording = false
    @Published private(set) var recordStart: Date?
    @Published private(set) var levels = AudioLevels()
    @Published private(set) var badge = ""
    @Published private(set) var stereoActive = false
    @Published var message: String?

    private let sessionQueue = DispatchQueue(label: "cam.session")
    private let dataQueue = DispatchQueue(label: "cam.data", qos: .userInteractive)
    private let videoOut = AVCaptureVideoDataOutput()
    private let audioOut = AVCaptureAudioDataOutput()
    private var videoDevice: AVCaptureDevice?
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var config: CameraConfig?
    private var hdrActive = false
    private var audioAllowed = false

    // rotation (main thread)
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObs: NSKeyValueObservation?
    private weak var previewLayer: AVCaptureVideoPreviewLayer?

    // voice-follow tap (set on main, read on data queue)
    private let tapLock = NSLock()
    private var _audioTap: ((CMSampleBuffer) -> Void)?
    var audioTap: ((CMSampleBuffer) -> Void)? {
        get { tapLock.withLock { _audioTap } }
        set { tapLock.withLock { _audioTap = newValue } }
    }

    // writer (data queue only)
    private enum WriterState { case idle, waiting, writing, finishing }
    private var wstate = WriterState.idle
    private var writer: AVAssetWriter?
    private var vIn: AVAssetWriterInput?
    private var aIn: AVAssetWriterInput?
    private var fileURL: URL?

    // standby (session queue only): while not recording, preview at ≤30 fps and the recorder output gets no frames
    private var fullFPS = 30
    private var standby = true

    /// Standby saves a lot of power (sensor, image pipeline and frame delivery) between takes.
    func setStandby(_ on: Bool) { sessionQueue.async { self.applyStandby(on) } }

    private func applyStandby(_ on: Bool) {
        standby = on
        guard let dev = videoDevice else { return }
        let fps = on ? min(fullFPS, 30) : fullFPS
        do {
            try dev.lockForConfiguration()
            let d = CMTime(value: 1, timescale: CMTimeScale(fps))
            dev.activeVideoMinFrameDuration = d
            dev.activeVideoMaxFrameDuration = d
            dev.unlockForConfiguration()
        } catch {}
        videoOut.connection(with: .video)?.isEnabled = !on
    }

    // meters (data queue only)
    private var meter = AudioLevels()
    private var lastMeterPush: CFAbsoluteTime = 0

    // MARK: - lifecycle

    func start(_ cfg: CameraConfig, orientation: UIInterfaceOrientation) {
        Task {
            let video = await AVCaptureDevice.requestAccess(for: .video)
            let audio = await AVCaptureDevice.requestAccess(for: .audio)
            guard video else {
                await MainActor.run { self.message = "Camera access is off. Turn it on in Settings › Prompter Cam." }
                return
            }
            if !audio {
                await MainActor.run { self.message = "Microphone access is off, so recordings will be silent." }
            }
            sessionQueue.async {
                self.audioAllowed = audio
                if audio { self.configureAudioSession(cfg, orientation: orientation) }
                self.session.beginConfiguration()
                self.session.automaticallyConfiguresApplicationAudioSession = false
                self.session.automaticallyConfiguresCaptureDeviceForWideColor = false
                if !self.session.outputs.contains(self.videoOut) {
                    self.videoOut.alwaysDiscardsLateVideoFrames = false
                    self.videoOut.setSampleBufferDelegate(self, queue: self.dataQueue)
                    if self.session.canAddOutput(self.videoOut) { self.session.addOutput(self.videoOut) }
                }
                if audio, self.audioInput == nil,
                   let mic = AVCaptureDevice.default(for: .audio),
                   let input = try? AVCaptureDeviceInput(device: mic),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                    self.audioInput = input
                }
                if audio, !self.session.outputs.contains(self.audioOut) {
                    self.audioOut.setSampleBufferDelegate(self, queue: self.dataQueue)
                    if self.session.canAddOutput(self.audioOut) { self.session.addOutput(self.audioOut) }
                }
                self.applyLocked(cfg)
                self.session.commitConfiguration()
                self.session.startRunning()
                DispatchQueue.main.async { self.running = self.session.isRunning }
            }
        }
    }

    func stop() {
        audioTap = nil
        sessionQueue.async {
            self.session.stopRunning()
            DispatchQueue.main.async { self.running = false }
        }
    }

    func reconfigure(_ cfg: CameraConfig, orientation: UIInterfaceOrientation) {
        guard !recording else { return }
        sessionQueue.async {
            let old = self.config
            if self.audioAllowed, old?.stereo != cfg.stereo || old?.front != cfg.front {
                self.configureAudioSession(cfg, orientation: orientation)
            }
            self.session.beginConfiguration()
            self.applyLocked(cfg)
            self.session.commitConfiguration()
        }
    }

    // MARK: - video configuration (session queue, inside begin/commit)

    private func applyLocked(_ cfg: CameraConfig) {
        let position: AVCaptureDevice.Position = cfg.front ? .front : .back
        if videoInput == nil || videoDevice?.position != position {
            if let old = videoInput { session.removeInput(old); videoInput = nil }
            guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
                  let input = try? AVCaptureDeviceInput(device: dev),
                  session.canAddInput(input) else {
                post("Couldn't open the \(cfg.front ? "front" : "back") camera.")
                return
            }
            session.addInput(input)
            videoInput = input
            videoDevice = dev
            DispatchQueue.main.async { self.makeRotationCoordinator() }
        }
        guard let dev = videoDevice else { return }

        let choice = chooseFormat(dev, cfg)
        hdrActive = choice.hdr
        do {
            try dev.lockForConfiguration()
            if let f = choice.format {
                dev.activeFormat = f
                let d = CMTime(value: 1, timescale: CMTimeScale(choice.fps))
                dev.activeVideoMinFrameDuration = d
                dev.activeVideoMaxFrameDuration = d
                if choice.hdr, f.supportedColorSpaces.contains(.HLG_BT2020) {
                    dev.activeColorSpace = .HLG_BT2020
                } else if f.supportedColorSpaces.contains(.P3_D65) {
                    dev.activeColorSpace = .P3_D65
                } else {
                    dev.activeColorSpace = .sRGB
                }
            }
            if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
            if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
            dev.unlockForConfiguration()
        } catch {
            post("Couldn't configure the camera.")
        }

        let pixel = choice.format.map { CMFormatDescriptionGetMediaSubType($0.formatDescription) }
            ?? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        videoOut.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: pixel]
        if let c = videoOut.connection(with: .video) {
            if c.isVideoMirroringSupported {
                c.automaticallyAdjustsVideoMirroring = false
                c.isVideoMirrored = false // record true-reading (text behind you reads correctly)
            }
            if c.isVideoStabilizationSupported {
                c.preferredVideoStabilizationMode = cfg.stabilization ? .standard : .off
            }
        }
        config = cfg
        fullFPS = choice.fps
        applyStandby(standby)

        let label: String
        switch choice.height {
        case 2160: label = "4K"
        case 1080: label = "1080p"
        default: label = "\(choice.height)p"
        }
        let codec = (cfg.hevc || choice.hdr) ? "HEVC" : "H.264"
        let text = "\(label) · \(choice.fps) · \(codec)" + (choice.hdr ? " · HDR" : "")
        DispatchQueue.main.async { self.badge = text }
    }

    private struct FormatChoice {
        var format: AVCaptureDevice.Format?
        var fps: Int
        var height: Int32
        var hdr: Bool
    }

    /// Exact match if possible, otherwise step down frame rate, then HDR, then resolution.
    private func chooseFormat(_ dev: AVCaptureDevice, _ cfg: CameraConfig) -> FormatChoice {
        let ladder: [(Int32, Int32)] = [(3840, 2160), (1920, 1080), (1280, 720)]
        let start = ladder.firstIndex { $0.0 == cfg.width } ?? 1
        let rates = [cfg.fps] + [60, 30, 25, 24].filter { $0 < cfg.fps }
        for (w, h) in ladder[start...] {
            for hdr in cfg.hdr ? [true, false] : [false] {
                for fps in rates {
                    if let f = pick(dev, w, h, fps, hdr) { return FormatChoice(format: f, fps: fps, height: h, hdr: hdr) }
                }
            }
        }
        return FormatChoice(format: nil, fps: 30, height: 1080, hdr: false)
    }

    private func pick(_ dev: AVCaptureDevice, _ w: Int32, _ h: Int32, _ fps: Int, _ hdr: Bool) -> AVCaptureDevice.Format? {
        let v8 = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let f8 = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let v10 = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        let ok = dev.formats.filter { f in
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            guard d.width == w, d.height == h else { return false }
            guard f.videoSupportedFrameRateRanges.contains(where: {
                $0.minFrameRate <= Double(fps) + 0.01 && $0.maxFrameRate >= Double(fps) - 0.01
            }) else { return false }
            let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            if hdr { return sub == v10 && f.supportedColorSpaces.contains(.HLG_BT2020) }
            return sub == v8 || sub == f8
        }
        return ok.first { CMFormatDescriptionGetMediaSubType($0.formatDescription) == v8 } ?? ok.first
    }

    // MARK: - audio session (stereo / external mic)

    private func configureAudioSession(_ cfg: CameraConfig, orientation: UIInterfaceOrientation) {
        let s = AVAudioSession.sharedInstance()
        var stereo = false
        do {
            try s.setCategory(.playAndRecord, mode: .videoRecording, options: [.defaultToSpeaker])
            try s.setActive(true)
            let inputs = s.availableInputs ?? []
            if let external = inputs.first(where: { $0.portType != .builtInMic }) {
                try s.setPreferredInput(external)
            } else if let mic = inputs.first(where: { $0.portType == .builtInMic }) {
                try s.setPreferredInput(mic)
                let want: AVAudioSession.Orientation = cfg.front ? .front : .back
                if cfg.stereo,
                   let ds = mic.dataSources?.first(where: { $0.orientation == want }),
                   ds.supportedPolarPatterns?.contains(.stereo) == true {
                    try ds.setPreferredPolarPattern(.stereo)
                    try mic.setPreferredDataSource(ds)
                    try s.setPreferredInputOrientation(Self.stereoOrientation(orientation))
                    stereo = true
                } else if let ds = mic.dataSources?.first(where: { $0.orientation == want }) {
                    try mic.setPreferredDataSource(ds)
                    if ds.supportedPolarPatterns?.contains(.cardioid) == true { try ds.setPreferredPolarPattern(.cardioid) }
                }
            }
        } catch {
            post("Audio setup: \(error.localizedDescription)")
        }
        DispatchQueue.main.async { self.stereoActive = stereo }
    }

    func updateOrientation(_ o: UIInterfaceOrientation) {
        guard stereoActive else { return }
        sessionQueue.async { try? AVAudioSession.sharedInstance().setPreferredInputOrientation(Self.stereoOrientation(o)) }
    }

    private static func stereoOrientation(_ o: UIInterfaceOrientation) -> AVAudioSession.StereoOrientation {
        switch o {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return .portrait
        }
    }

    // MARK: - preview & rotation (main thread)

    func attach(_ layer: AVCaptureVideoPreviewLayer) {
        previewLayer = layer
        layer.session = session
        makeRotationCoordinator()
    }

    private func makeRotationCoordinator() {
        guard let dev = videoDevice, let layer = previewLayer else { return }
        rotationObs = nil
        let rc = AVCaptureDevice.RotationCoordinator(device: dev, previewLayer: layer)
        rotation = rc
        rotationObs = rc.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] rc, _ in
            DispatchQueue.main.async { self?.applyPreviewRotation(rc.videoRotationAngleForHorizonLevelPreview) }
        }
    }

    func applyPreviewRotation(_ angle: CGFloat? = nil) {
        guard let layer = previewLayer, let c = layer.connection else { return }
        let a = angle ?? rotation?.videoRotationAngleForHorizonLevelPreview ?? 90
        if c.isVideoRotationAngleSupported(a) { c.videoRotationAngle = a }
        (layer.delegate as? UIView)?.setNeedsLayout()
    }

    func focus(at devicePoint: CGPoint) {
        sessionQueue.async {
            guard let d = self.videoDevice, (try? d.lockForConfiguration()) != nil else { return }
            if d.isFocusPointOfInterestSupported, d.isFocusModeSupported(.autoFocus) {
                d.focusPointOfInterest = devicePoint
                d.focusMode = .autoFocus
            }
            if d.isExposurePointOfInterestSupported, d.isExposureModeSupported(.continuousAutoExposure) {
                d.exposurePointOfInterest = devicePoint
                d.exposureMode = .continuousAutoExposure
            }
            d.isSubjectAreaChangeMonitoringEnabled = true
            d.unlockForConfiguration()
        }
    }

    // MARK: - recording

    func startRecording() {
        guard !recording, running else { return }
        let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
        recording = true
        recordStart = Date()
        sessionQueue.async { self.applyStandby(false) }
        let hevc = (config?.hevc ?? true) || hdrActive
        let pcm = config?.pcmAudio ?? false
        dataQueue.async {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("take-\(Int(Date().timeIntervalSince1970)).mov")
            do {
                let w = try AVAssetWriter(outputURL: url, fileType: .mov)
                guard let vs = self.videoOut.recommendedVideoSettings(forVideoCodecType: hevc ? .hevc : .h264,
                                                                      assetWriterOutputFileType: .mov) else {
                    throw NSError(domain: "PrompterCam", code: 1, userInfo: [NSLocalizedDescriptionKey: "No video settings"])
                }
                let vi = AVAssetWriterInput(mediaType: .video, outputSettings: vs)
                vi.expectsMediaDataInRealTime = true
                vi.transform = CGAffineTransform(rotationAngle: angle * .pi / 180)
                guard w.canAdd(vi) else {
                    throw NSError(domain: "PrompterCam", code: 2, userInfo: [NSLocalizedDescriptionKey: "Can't add video track"])
                }
                w.add(vi)
                var ai: AVAssetWriterInput?
                if self.audioAllowed,
                   let rec = self.audioOut.recommendedAudioSettingsForAssetWriter(writingTo: .mov) {
                    var a = rec
                    if pcm {
                        // Uncompressed 24-bit little-endian integer PCM, same rate/channels as the mic.
                        a = [
                            AVFormatIDKey: kAudioFormatLinearPCM,
                            AVSampleRateKey: rec[AVSampleRateKey] ?? 48_000,
                            AVNumberOfChannelsKey: rec[AVNumberOfChannelsKey] ?? 1,
                            AVLinearPCMBitDepthKey: 24,
                            AVLinearPCMIsFloatKey: false,
                            AVLinearPCMIsBigEndianKey: false,
                            AVLinearPCMIsNonInterleaved: false,
                        ]
                        if let layout = rec[AVChannelLayoutKey] { a[AVChannelLayoutKey] = layout }
                    }
                    let input = AVAssetWriterInput(mediaType: .audio, outputSettings: a)
                    input.expectsMediaDataInRealTime = true
                    if w.canAdd(input) { w.add(input); ai = input }
                }
                self.writer = w
                self.vIn = vi
                self.aIn = ai
                self.fileURL = url
                self.wstate = .waiting
            } catch {
                DispatchQueue.main.async {
                    self.recording = false
                    self.recordStart = nil
                    self.message = "Couldn't start recording: \(error.localizedDescription)"
                }
            }
        }
    }

    func stopRecording() {
        guard recording else { return }
        dataQueue.async {
            guard let w = self.writer else { self.finishOnMain(); return }
            if self.wstate == .waiting {
                w.cancelWriting()
                self.resetWriter()
                self.finishOnMain()
                return
            }
            guard self.wstate == .writing else { return }
            self.wstate = .finishing
            self.vIn?.markAsFinished()
            self.aIn?.markAsFinished()
            let url = self.fileURL
            w.finishWriting {
                let err = w.status == .completed ? nil : w.error
                self.dataQueue.async { self.resetWriter() }
                self.finishOnMain()
                if let url, err == nil {
                    self.save(url)
                } else {
                    self.post("Recording failed: \(err?.localizedDescription ?? "unknown error")")
                }
            }
        }
    }

    private func resetWriter() {
        writer = nil; vIn = nil; aIn = nil; fileURL = nil; wstate = .idle
    }

    private func finishOnMain() {
        DispatchQueue.main.async { self.recording = false; self.recordStart = nil }
        setStandby(true)
    }

    private func save(_ url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                self.keepInDocuments(url, note: "Photos access is off, so the take was saved in the app's Files folder.")
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                let opts = PHAssetResourceCreationOptions()
                opts.shouldMoveFile = true
                req.addResource(with: .video, fileURL: url, options: opts)
            }) { ok, error in
                if ok {
                    self.post("Saved to Photos")
                } else {
                    self.keepInDocuments(url, note: "Couldn't save to Photos (\(error?.localizedDescription ?? "?")). Kept in the app's Files folder.")
                }
            }
        }
    }

    private func keepInDocuments(_ url: URL, note: String) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Takes", isDirectory: true)
        try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: url, to: docs.appendingPathComponent(url.lastPathComponent))
        post(note)
    }

    private func post(_ text: String) {
        DispatchQueue.main.async { self.message = text }
    }

    // MARK: - sample buffers (data queue)

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOut {
            updateMeter(sb)
            audioTap?(sb)
            if wstate == .writing, let aIn, aIn.isReadyForMoreMediaData { aIn.append(sb) }
            return
        }
        switch wstate {
        case .waiting:
            guard let w = writer else { return }
            guard w.startWriting() else {
                let e = w.error
                resetWriter()
                finishOnMain()
                post("Recording failed: \(e?.localizedDescription ?? "couldn't start writer")")
                return
            }
            w.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sb))
            wstate = .writing
            if let vIn, vIn.isReadyForMoreMediaData { vIn.append(sb) }
        case .writing:
            if let vIn, vIn.isReadyForMoreMediaData { vIn.append(sb) }
        default:
            break
        }
    }

    private func updateMeter(_ sb: CMSampleBuffer) {
        guard let fd = CMSampleBufferGetFormatDescription(sb),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return }
        let asbd = asbdPtr.pointee
        let channels = max(Int(asbd.mChannelsPerFrame), 1)
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let nonInterleaved = asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
        let bits = asbd.mBitsPerChannel

        let abl = AudioBufferList.allocate(maximumBuffers: channels)
        defer { free(abl.unsafeMutablePointer) }
        var block: CMBlockBuffer?
        let st = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sb, bufferListSizeNeededOut: nil, bufferListOut: abl.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: channels),
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block)
        guard st == noErr else { return }

        var peaks = [Float](repeating: 0, count: channels)
        for (bi, buf) in abl.enumerated() {
            guard let data = buf.mData else { continue }
            let inBuf = max(Int(buf.mNumberChannels), 1)
            if isFloat && bits == 32 {
                let p = data.assumingMemoryBound(to: Float.self)
                let n = Int(buf.mDataByteSize) / 4
                for i in 0..<n {
                    let ch = min(nonInterleaved ? bi : i % inBuf, channels - 1)
                    let v = abs(p[i]); if v > peaks[ch] { peaks[ch] = v }
                }
            } else if bits == 16 {
                let p = data.assumingMemoryBound(to: Int16.self)
                let n = Int(buf.mDataByteSize) / 2
                for i in 0..<n {
                    let ch = min(nonInterleaved ? bi : i % inBuf, channels - 1)
                    let v = Float(abs(Int32(p[i]))) / 32768; if v > peaks[ch] { peaks[ch] = v }
                }
            } else if bits == 32 {
                let p = data.assumingMemoryBound(to: Int32.self)
                let n = Int(buf.mDataByteSize) / 4
                for i in 0..<n {
                    let ch = min(nonInterleaved ? bi : i % inBuf, channels - 1)
                    let v = Float(abs(Int64(p[i]))) / 2147483648; if v > peaks[ch] { peaks[ch] = v }
                }
            }
        }

        func norm(_ x: Float) -> Float {
            let db = 20 * log10(max(x, 0.000_001))
            return min(max((db + 60) / 60, 0), 1)
        }
        let frames = Float(CMSampleBufferGetNumSamples(sb))
        let rate = Float(asbd.mSampleRate > 0 ? asbd.mSampleRate : 48000)
        let decay = frames / rate * 1.2 // full scale falls in under a second
        let l = norm(peaks[0])
        let r = norm(peaks[min(1, channels - 1)])
        meter.left = max(l, meter.left - decay)
        meter.right = max(r, meter.right - decay)

        let now = CFAbsoluteTimeGetCurrent()
        if now - lastMeterPush > 1.0 / 15 {
            lastMeterPush = now
            let m = meter
            DispatchQueue.main.async { self.levels = m }
        }
    }
}

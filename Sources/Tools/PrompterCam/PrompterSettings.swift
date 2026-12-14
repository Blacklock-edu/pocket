import Foundation
import Observation
import UIKit
import CoreText

enum Resolution: String, Codable, CaseIterable, Identifiable {
    case uhd = "4K", fhd = "1080p", hd = "720p"
    var id: String { rawValue }
    var size: (Int32, Int32) {
        switch self {
        case .uhd: return (3840, 2160)
        case .fhd: return (1920, 1080)
        case .hd: return (1280, 720)
        }
    }
}

enum Codec: String, Codable, CaseIterable, Identifiable {
    case hevc = "HEVC", h264 = "H.264"
    var id: String { rawValue }
}

enum PrompterFont: String, Codable, CaseIterable, Identifiable {
    // Readability fonts bundled from black-prompter (SIL OFL, licences in Fonts/).
    case atkinsonBold = "Atkinson Hyperlegible Bold", atkinson = "Atkinson Hyperlegible",
         lexend = "Lexend", lexendBold = "Lexend Bold",
         b612 = "B612", b612Bold = "B612 Bold",
         dyslexic = "OpenDyslexic", dyslexicBold = "OpenDyslexic Bold"
    // System fonts
    case system = "System", rounded = "Rounded", serif = "Serif", georgia = "Georgia",
         avenir = "Avenir", helvetica = "Helvetica", mono = "Mono"
    var id: String { rawValue }

    func uiFont(_ size: CGFloat) -> UIFont {
        _ = Self.registered
        let base = UIFont.systemFont(ofSize: size, weight: .medium)
        switch self {
        case .atkinsonBold: return UIFont(name: "AtkinsonHyperlegible-Bold", size: size) ?? base
        case .atkinson: return UIFont(name: "AtkinsonHyperlegible-Regular", size: size) ?? base
        case .lexend: return Self.lexend(weight: 400, size: size) ?? base
        case .lexendBold: return Self.lexend(weight: 700, size: size) ?? base
        case .b612: return UIFont(name: "B612-Regular", size: size) ?? base
        case .b612Bold: return UIFont(name: "B612-Bold", size: size) ?? base
        case .dyslexic: return UIFont(name: "OpenDyslexic-Regular", size: size) ?? base
        case .dyslexicBold: return UIFont(name: "OpenDyslexic-Bold", size: size) ?? base
        case .system: return base
        case .rounded: return UIFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size)
        case .serif: return UIFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: size)
        case .mono: return UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        case .georgia: return UIFont(name: "Georgia", size: size) ?? base
        case .avenir: return UIFont(name: "AvenirNext-Medium", size: size) ?? base
        case .helvetica: return UIFont(name: "HelveticaNeue-Medium", size: size) ?? base
        }
    }

    private static let fontFiles = ["AtkinsonHyperlegible-Bold.ttf", "AtkinsonHyperlegible-Regular.ttf",
                                    "B612-Bold.ttf", "B612-Regular.ttf", "Lexend-VF.ttf",
                                    "OpenDyslexic-Bold.otf", "OpenDyslexic-Regular.otf"]

    private static func url(_ file: String) -> URL? {
        let name = (file as NSString).deletingPathExtension, ext = (file as NSString).pathExtension
        return Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Fonts")
    }

    /// Registers the bundled fonts with the process once.
    private static let registered: Void = {
        for f in fontFiles {
            if let u = url(f) { CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil) }
        }
    }()

    /// Lexend is a variable font: pick the weight on its 'wght' axis.
    private static func lexend(weight: Int, size: CGFloat) -> UIFont? {
        guard let u = url("Lexend-VF.ttf"),
              let descs = CTFontManagerCreateFontDescriptorsFromURL(u as CFURL) as? [CTFontDescriptor],
              let d = descs.first else { return nil }
        let wght = 0x77676874 // 'wght'
        let varied = CTFontDescriptorCreateCopyWithAttributes(
            d, [kCTFontVariationAttribute: [wght: weight]] as CFDictionary)
        return CTFontCreateWithFontDescriptor(varied, size, nil) as UIFont
    }
}

enum AudioCodec: String, Codable, CaseIterable, Identifiable {
    case aac = "AAC", pcm = "PCM 24-bit (uncompressed)"
    var id: String { rawValue }
    var short: String { self == .aac ? "AAC" : "PCM" }
}

enum TextAlign: String, Codable, CaseIterable, Identifiable {
    case left = "Left", center = "Centre", right = "Right"
    var id: String { rawValue }
    var ns: NSTextAlignment {
        switch self {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }
}

enum TextColor: String, Codable, CaseIterable, Identifiable {
    case white = "White", grey = "Soft grey", cream = "Cream", yellow = "Yellow", green = "Green", cyan = "Cyan"
    var id: String { rawValue }
    var ui: UIColor {
        switch self {
        case .white: return .white
        case .grey: return UIColor(white: 0.88, alpha: 1)
        case .cream: return UIColor(red: 1, green: 0.96, blue: 0.86, alpha: 1)
        case .yellow: return UIColor(red: 1, green: 0.87, blue: 0.2, alpha: 1)
        case .green: return UIColor(red: 0.45, green: 0.95, blue: 0.55, alpha: 1)
        case .cyan: return UIColor(red: 0.45, green: 0.9, blue: 1, alpha: 1)
        }
    }
}

struct CameraConfig: Equatable {
    var front: Bool
    var width: Int32
    var height: Int32
    var fps: Int
    var hevc: Bool
    var stabilization: Bool
    var hdr: Bool
    var stereo: Bool
    var pcmAudio: Bool
}

struct Prefs: Codable, Equatable {
    // camera
    var front = true
    var resolution = Resolution.uhd
    var fps = 30
    var codec = Codec.hevc
    var stabilization = true
    var hdr = false
    var grid = true
    var stereo = true
    var audioCodec = AudioCodec.aac
    // prompter
    var font = PrompterFont.atkinsonBold
    var textSize: Double = 26
    var lineSpacing: Double = 1.2
    var color = TextColor.white
    var alignPortrait = TextAlign.left
    var alignLandscape = TextAlign.left
    var speed: Double = 40
    var countdown = 3
    var scrollOnRecord = true
    var voiceFollow = false
    // layout: prompter share of the screen
    var promptWidthLandscape: Double = 0.30
    var promptHeightPortrait: Double = 0.36
    // text area inside the prompter, as fractions of its height
    var textTopLandscape: Double = 0
    var textBottomLandscape: Double = 1
    var textTopPortrait: Double = 0
    var textBottomPortrait: Double = 1
    // camera preview size, as a fraction of the largest that fits
    var previewScalePortrait: Double = 1
    var previewScaleLandscape: Double = 1
    // size of the buttons, battery and format panel
    var panelScalePortrait: Double = 1
    var panelScaleLandscape: Double = 1
    // text in landscape (textSize / lineSpacing above are portrait)
    var textSizeLandscape: Double = 26
    var lineSpacingLandscape: Double = 1.2

    static func sizeKey(_ landscape: Bool) -> WritableKeyPath<Prefs, Double> { landscape ? \.textSizeLandscape : \.textSize }
    static func spacingKey(_ landscape: Bool) -> WritableKeyPath<Prefs, Double> { landscape ? \.lineSpacingLandscape : \.lineSpacing }

    /// These prefs as seen in one orientation (text size and spacing swapped in for landscape).
    func oriented(_ landscape: Bool) -> Prefs {
        var c = self
        if landscape { c.textSize = textSizeLandscape; c.lineSpacing = lineSpacingLandscape }
        return c
    }

    /// Reset the layout of one orientation only.
    mutating func resetLayout(landscape: Bool) {
        let d = Prefs()
        if landscape {
            promptWidthLandscape = d.promptWidthLandscape
            textTopLandscape = d.textTopLandscape
            textBottomLandscape = d.textBottomLandscape
            previewScaleLandscape = d.previewScaleLandscape
            panelScaleLandscape = d.panelScaleLandscape
        } else {
            promptHeightPortrait = d.promptHeightPortrait
            textTopPortrait = d.textTopPortrait
            textBottomPortrait = d.textBottomPortrait
            previewScalePortrait = d.previewScalePortrait
            panelScalePortrait = d.panelScalePortrait
        }
    }

    var camera: CameraConfig {
        CameraConfig(front: front, width: resolution.size.0, height: resolution.size.1, fps: fps,
                     hevc: codec == .hevc, stabilization: stabilization, hdr: hdr, stereo: stereo,
                     pcmAudio: audioCodec == .pcm)
    }
}

@Observable
final class PrompterSettings {
    var p: Prefs {
        didSet { if let d = try? JSONEncoder().encode(p) { UserDefaults.standard.set(d, forKey: "prefs") } }
    }

    init() {
        p = Self.load()
    }

    /// Stored prefs merged over defaults, so adding a new setting never resets the old ones.
    private static func load() -> Prefs {
        guard let data = UserDefaults.standard.data(forKey: "prefs"),
              let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defData = try? JSONEncoder().encode(Prefs()),
              var merged = try? JSONSerialization.jsonObject(with: defData) as? [String: Any] else { return Prefs() }
        merged.merge(stored) { _, new in new }
        // Landscape text settings were shared with portrait before: start them from the old values.
        if stored["textSizeLandscape"] == nil, let v = stored["textSize"] { merged["textSizeLandscape"] = v }
        if stored["lineSpacingLandscape"] == nil, let v = stored["lineSpacing"] { merged["lineSpacingLandscape"] = v }
        guard let mergedData = try? JSONSerialization.data(withJSONObject: merged),
              let p = try? JSONDecoder().decode(Prefs.self, from: mergedData) else { return Prefs() }
        return p
    }

    func position(_ id: UUID) -> Int { UserDefaults.standard.integer(forKey: "pos_\(id.uuidString)") }
    func setPosition(_ id: UUID, _ off: Int) { UserDefaults.standard.set(off, forKey: "pos_\(id.uuidString)") }
}

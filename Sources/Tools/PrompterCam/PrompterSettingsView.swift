import SwiftUI

struct PrompterSettingsView: View {
    let recording: Bool
    var onAdjustLayout: () -> Void = {}
    @Environment(PrompterSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var s = settings
        NavigationStack {
            Form {
                Section {
                    Picker("Camera", selection: $s.p.front) {
                        Text("Front").tag(true)
                        Text("Back").tag(false)
                    }
                    Picker("Resolution", selection: $s.p.resolution) {
                        ForEach(Resolution.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Frame rate", selection: $s.p.fps) {
                        ForEach([24, 25, 30, 60], id: \.self) { Text("\($0) fps").tag($0) }
                    }
                    Picker("Codec", selection: $s.p.codec) {
                        ForEach(Codec.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("HDR (HLG, uses HEVC)", isOn: $s.p.hdr)
                    Toggle("Stabilization", isOn: $s.p.stabilization)
                    Toggle("Grid (rule of thirds)", isOn: $s.p.grid)
                    Picker("Audio", selection: $s.p.audioCodec) {
                        ForEach(AudioCodec.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Stereo microphone", isOn: $s.p.stereo)
                } header: {
                    Text("Camera")
                } footer: {
                    Text(recording
                         ? "Camera settings are locked while recording."
                         : "If the camera can't do a combination it steps down to the nearest one. The badge on the preview shows what's in use. An external mic is used automatically when plugged in.")
                }
                .disabled(recording)

                Section("Prompter") {
                    Picker("Font", selection: $s.p.font) {
                        ForEach(PrompterFont.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Stepper("Text size \(Int(s.p.textSize))", value: $s.p.textSize, in: 12...96, step: 2)
                    VStack(alignment: .leading) {
                        Text("Line spacing \(s.p.lineSpacing, specifier: "%.2f")")
                        Slider(value: $s.p.lineSpacing, in: 0.9...2.0, step: 0.05)
                    }
                    Picker("Text colour", selection: $s.p.color) {
                        ForEach(TextColor.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Align (portrait)", selection: $s.p.alignPortrait) {
                        ForEach(TextAlign.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Align (landscape)", selection: $s.p.alignLandscape) {
                        ForEach(TextAlign.allCases) { Text($0.rawValue).tag($0) }
                    }
                    VStack(alignment: .leading) {
                        Text("Scroll speed \(Int(s.p.speed))")
                        Slider(value: $s.p.speed, in: 5...300, step: 5)
                    }
                    Picker("Countdown", selection: $s.p.countdown) {
                        Text("Off").tag(0)
                        ForEach([3, 5, 10], id: \.self) { Text("\($0) s").tag($0) }
                    }
                    Toggle("Start scrolling when recording", isOn: $s.p.scrollOnRecord)
                }

                Section {
                    Button {
                        dismiss()
                        onAdjustLayout()
                    } label: {
                        Label("Adjust layout (prompter and camera size)", systemImage: "rectangle.dashed")
                    }
                } footer: {
                    Text("Drag the handles to set the prompter's size and the top and bottom of the text.")
                }

                Section {
                    Toggle("Voice follow", isOn: $s.p.voiceFollow)
                } header: {
                    Text("Voice follow")
                } footer: {
                    Text("Listens as you read (on-device) and moves the script to match you, instead of scrolling at a fixed speed.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

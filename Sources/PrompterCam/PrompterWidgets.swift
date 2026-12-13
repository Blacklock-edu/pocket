import SwiftUI
import UIKit

/// Segmented L/R peak meter, bars side by side, filling bottom-up.
struct MeterView: View {
    var levels: AudioLevels
    var segments = 24

    var body: some View {
        Canvas { ctx, size in
            let barW: CGFloat = min(7, (size.width - 6) / 2)
            let gap: CGFloat = 4
            let labelH: CGFloat = 14
            let x0 = (size.width - barW * 2 - gap) / 2
            let h = size.height - labelH
            let segGap: CGFloat = 2
            let segH = (h - segGap * CGFloat(segments - 1)) / CGFloat(segments)
            for (bar, level) in [levels.left, levels.right].enumerated() {
                let x = x0 + CGFloat(bar) * (barW + gap)
                for i in 0..<segments {
                    let f = Float(i) / Float(segments - 1)
                    let color: Color = f < 0.7 ? .green : (f < 0.88 ? .yellow : .red)
                    let lit = Float(i + 1) / Float(segments) <= level + 0.001
                    let y = h - CGFloat(i + 1) * segH - CGFloat(i) * segGap
                    let r = CGRect(x: x, y: y, width: barW, height: segH)
                    ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(color.opacity(lit ? 1 : 0.16)))
                }
                ctx.draw(Text(bar == 0 ? "L" : "R").font(.system(size: 9)).foregroundStyle(.gray),
                         at: CGPoint(x: x + barW / 2, y: size.height - 5))
            }
        }
        .accessibilityLabel("Audio level")
    }
}

struct BatteryView: View {
    @State private var level: Float = -1
    @State private var charging = false

    var body: some View {
        HStack(spacing: 4) {
            Text(level < 0 ? "–" : "\(Int((level * 100).rounded()))%")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
            Image(systemName: symbol)
                .font(.system(size: 15))
        }
        .foregroundStyle(level >= 0 && level < 0.2 && !charging ? Color.red : Color.white)
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in refresh() }
    }

    private var symbol: String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case ..<0: return "battery.100percent"
        case ..<0.13: return "battery.0percent"
        case ..<0.38: return "battery.25percent"
        case ..<0.63: return "battery.50percent"
        case ..<0.88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private func refresh() {
        level = UIDevice.current.batteryLevel
        charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
    }
}

struct Pill<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule().fill(.black.opacity(0.55)))
    }
}

struct RecPill: View {
    let start: Date
    var body: some View {
        Pill {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                TimelineView(.periodic(from: start, by: 1)) { ctx in
                    let s = max(0, Int(ctx.date.timeIntervalSince(start)))
                    Text(String(format: "REC %02d:%02d", s / 60, s % 60)).monospacedDigit()
                }
            }
        }
    }
}

struct RecordButton: View {
    let recording: Bool
    let armed: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().stroke(.white, lineWidth: 3).frame(width: 64, height: 64)
                RoundedRectangle(cornerRadius: recording ? 6 : 26)
                    .fill(.red)
                    .frame(width: recording ? 26 : 52, height: recording ? 26 : 52)
                    .opacity(armed ? 0.5 : 1)
            }
            .animation(.easeInOut(duration: 0.2), value: recording)
        }
        .accessibilityLabel(recording ? "Stop recording" : "Record")
    }
}

struct RoundIcon: View {
    let systemName: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(.black.opacity(0.55)))
        }
    }
}

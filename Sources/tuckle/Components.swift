import AppKit
import TuckleCore
import SwiftUI

extension ActivityState {
    /// Work in progress is plain white. Colour is kept for things worth noticing.
    var color: Color {
        switch self {
        case .running: .white
        case .waiting: Color(red: 1, green: 0.76, blue: 0.28)
        case .success: Color(red: 0.35, green: 0.85, blue: 0.51)
        case .error: Color(red: 1, green: 0.42, blue: 0.41)
        }
    }
}

/// Black shape that flares into the top edge of the screen, like the notch itself.
struct NotchShape: Shape {
    var ear: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, radius) }
        set { (ear, radius) = (newValue.first, newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let left = rect.minX + ear, right = rect.maxX - ear
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: left, y: rect.minY + ear), control: CGPoint(x: left, y: rect.minY))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: left + radius, y: rect.maxY), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: right - radius, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - radius), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: right, y: rect.minY + ear))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: right, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

/// The icon of the app an activity belongs to, with a dot when it needs attention or is done.
struct SourceIcon: View {
    let activity: Activity
    let size: CGFloat

    var body: some View {
        Group {
            if let icon = AppIcons.icon(for: activity) {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: activity.symbol).font(.system(size: size * 0.7)).foregroundStyle(.white.opacity(0.8))
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if activity.state != .running {
                Circle().fill(activity.state.color).frame(width: size * 0.38, height: size * 0.38)
                    .padding(1.5).background(.black, in: Circle())
                    .offset(x: 2.5, y: 2.5)
            }
        }
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    /// An agent's session shows its own icon even when it runs inside a terminal.
    static func icon(for activity: Activity) -> NSImage? {
        if let id = activity.agent?.bundleID, let own = icon(id) { return own }
        return activity.app.flatMap(icon)
    }

    private static func icon(_ bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = image
        return image
    }
}

extension Agent {
    var bundleID: String { self == .claude ? "com.anthropic.claudefordesktop" : "com.openai.codex" }
}

extension Activity {
    var agent: Agent? { Agent.allCases.first { id.hasPrefix($0.rawValue + "-") } }

    /// What you see first: the project if there is one.
    var name: String { project ?? title }

    /// For what doesn't belong to an app
    var symbol: String {
        if isCI { return "checklist" }
        if isDownload { return "arrow.down.circle.fill" }
        if isTimer { return "timer" }
        return id == Message.focusID ? "target" : id == Message.turtleID ? "sparkles" : "terminal.fill"
    }

    /// What is going on in that project: your request to an agent, or the command.
    var subject: String? { agent != nil ? topic : project == nil ? nil : title }
}

struct Bar: View {
    let value: Double

    var body: some View {
        GeometryReader { area in
            Capsule().fill(.white.opacity(0.18))
            Capsule().fill(.white.opacity(0.85)).frame(width: max(2, area.size.width * value))
        }
        .frame(height: 2)
    }
}

struct Artwork: View {
    let data: Data?
    let size: CGFloat

    var body: some View {
        Group {
            if let image = data.flatMap(NSImage.init(data:)) {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: size * 0.45)).foregroundStyle(.white.opacity(0.7))
                    .frame(width: size, height: size)
                    .background(.white.opacity(0.14))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
    }
}

/// Uses Core Animation, which runs outside the app and costs it no CPU.
struct Equalizer: NSViewRepresentable {
    func makeNSView(context: Context) -> EqualizerView { EqualizerView() }
    func updateNSView(_ view: EqualizerView, context: Context) {}
}

final class EqualizerView: NSView {
    private let bars = (0..<4).map { _ in CALayer() }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for (bar, tint) in zip(bars, [0.45, 0.35, 0.5, 0.4]) {
            bar.backgroundColor = NSColor(hue: tint, saturation: 0.45, brightness: 0.95, alpha: 1).cgColor
            bar.cornerRadius = 1
            layer?.addSublayer(bar)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let step = (bounds.width - 2) / CGFloat(bars.count - 1)
        for (index, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: 2, height: bounds.height * [0.6, 1, 0.75, 0.9][index])
            bar.position = CGPoint(x: 1 + CGFloat(index) * step, y: bounds.midY)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for (bar, duration) in zip(bars, [0.42, 0.55, 0.36, 0.48]) {
            let bounce = CABasicAnimation(keyPath: "transform.scale.y")
            (bounce.fromValue, bounce.toValue, bounce.duration) = (0.3, 1, duration)
            (bounce.autoreverses, bounce.repeatCount) = (true, .infinity)
            bounce.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bar.add(bounce, forKey: "bounce")
        }
    }
}

import SwiftUI
import TuckleCore

/// A rounded panel with a soft light from below in the colour of what is going on.
struct Glow: ViewModifier {
    let color: Color?

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                Color.white.opacity(0.07)
                if let color {
                    EllipticalGradient(colors: [color.opacity(0.26), .clear], center: .bottom, endRadiusFraction: 0.75)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

extension ActivityState {
    /// Ordinary work has no glow, so a glow always means something.
    var glow: Color? { self == .running ? nil : color }
}

/// The activity that matters most right now, with what it is doing.
struct HeroCard: View {
    let activity: Activity
    let hovering: Bool
    let open: () -> Void
    let dismiss: () -> Void

    private static let stepHeight: CGFloat = 18
    private var canOpen: Bool { activity.url != nil || activity.app != nil }
    /// The latest edit stays while other steps come and go. Otherwise the card would keep changing its size.
    private var edit: Step? { activity.state == .running ? activity.lastEdit : nil }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    Turtle(mood: activity.state.mood)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            SourceIcon(activity: activity, size: 15)
                            Text(activity.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).layoutPriority(1)
                            if let subject = activity.subject {
                                Text(subject).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                            }
                        }
                        .padding(.trailing, 48) // the time sits there
                        details
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let edit, let change = edit.change { ChangeView(file: edit.text, change: change) }
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(canOpen)
        .accessibilityHint(canOpen ? "Goes to where this is running" : "")
        .modifier(Glow(color: activity.state.glow))
        .overlay(alignment: .topTrailing) {
            TimeOrDismiss(activity: activity, hovering: hovering, dismiss: dismiss).padding(.top, 8).padding(.trailing, 12)
        }
    }

    @ViewBuilder private var details: some View {
        if let progress = activity.progress {
            Bar(value: progress).padding(.vertical, 6)
        } else if activity.state == .running, activity.expected != nil {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: 7) {
                    Text([activity.estimatedTimeLeft(at: context.date).map { "About \(roughly($0)) left" } ?? "Taking longer than usual",
                          activity.detail].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    Bar(value: activity.estimatedProgress(at: context.date) ?? 0)
                }
            }
        } else if activity.state == .running, let steps = activity.steps, !steps.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    let latest = index == steps.count - 1
                    HStack(spacing: 7) {
                        Image(systemName: step.kind.symbol).font(.system(size: 10)).frame(width: 13)
                        Text(step.label)
                    }
                    .frame(height: Self.stepHeight)
                    .font(.system(size: 12, weight: latest ? .medium : .regular))
                    .foregroundStyle(.white.opacity(latest ? 0.95 : 0.35))
                }
            }
            .frame(height: 3 * Self.stepHeight, alignment: .top)
        } else {
            Text(activity.detail ?? (activity.state == .success ? "Finished" : "Running")).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                // Room for the steps that will follow
                .frame(minHeight: activity.agent != nil && activity.state == .running ? 3 * Self.stepHeight : nil, alignment: .top)
        }
    }
}

struct ChangeView: View {
    let file: String
    let change: Change

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Text(file).foregroundStyle(.white.opacity(0.6))
                Spacer(minLength: 0)
                Text("+\(change.added)").foregroundStyle(ActivityState.success.color)
                Text("−\(change.removed)").foregroundStyle(ActivityState.error.color)
            }
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(.white.opacity(0.06))
            ForEach(Array(change.lines.enumerated()), id: \.offset) { _, line in
                let color = line.added ? ActivityState.success.color : ActivityState.error.color
                HStack(spacing: 8) {
                    Text(line.added ? "+" : "−").foregroundStyle(color)
                    Text(verbatim: line.text).foregroundStyle(.white.opacity(line.added ? 0.9 : 0.55))
                    Spacer(minLength: 0)
                }
                .font(.system(size: 10.5, design: .monospaced))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 17)
                .background(color.opacity(0.13))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// The time gives way to a dismiss button under the pointer.
struct TimeOrDismiss: View {
    let activity: Activity
    let hovering: Bool
    let dismiss: () -> Void

    var body: some View {
        ZStack(alignment: .trailing) {
            time.font(.system(size: 11).monospacedDigit()).foregroundStyle(.white.opacity(0.45)).opacity(hovering ? 0 : 1)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.7))
            .opacity(hovering ? 1 : 0)
            .accessibilityLabel("Dismiss \(activity.title)")
        }
        .frame(minWidth: 40, minHeight: 24, alignment: .trailing)
    }

    private var time: Text {
        if let progress = activity.progress { return Text(progress, format: .percent.precision(.fractionLength(0))) }
        if let finished = activity.finishedAt { return Text(clock(finished.timeIntervalSince(activity.startedAt))) }
        return Text(activity.startedAt, style: .timer)
    }
}

extension Step {
    var label: String {
        switch kind {
        case .read: "Read \(text)"
        case .edit: "Edit \(text)"
        case .search: "Search \(text)"
        case .run, .web, .agent, .other: text
        }
    }
}

extension Step.Kind {
    var symbol: String {
        switch self {
        case .read: "doc.text"
        case .edit: "pencil"
        case .run: "terminal"
        case .search: "magnifyingglass"
        case .web: "globe"
        case .agent: "person.2"
        case .other: "puzzlepiece.extension"
        }
    }
}

/// An estimate shouldn't look exact: 8s, 40s, 3 min.
func roughly(_ seconds: Double) -> String {
    if seconds < 10 { return "\(max(1, Int(seconds.rounded())))s" }
    if seconds < 60 { return "\(Int((seconds / 5).rounded()) * 5)s" }
    return "\(Int((seconds / 60).rounded(.up))) min"
}

/// 75 becomes 1:15, and 3675 becomes 1:01:15.
func clock(_ seconds: Double) -> String {
    let total = Int(max(0, seconds).rounded())
    let tail = String(format: "%02d", total % 60)
    return total < 3600 ? "\(total / 60):\(tail)" : String(format: "%d:%02d:", total / 3600, total / 60 % 60) + tail
}

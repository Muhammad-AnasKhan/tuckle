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

    var body: some View {
        Button(action: open) {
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
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(canOpen)
        .accessibilityHint(canOpen ? "Goes to where this is running" : "")
        .overlay(alignment: .topTrailing) {
            TimeOrDismiss(activity: activity, hovering: hovering, dismiss: dismiss).padding(.top, 8).padding(.trailing, 12)
        }
    }

    @ViewBuilder private var details: some View {
        if let progress = activity.progress {
            VStack(alignment: .leading, spacing: 7) {
                if let detail = activity.detail { Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)) }
                Bar(value: progress)
            }
            .padding(.vertical, activity.detail == nil ? 6 : 0)
        } else if activity.state == .running, activity.isTimer {
            // The exact time is in the corner already.
            TimelineView(.periodic(from: .now, by: 1)) { Bar(value: activity.estimatedProgress(at: $0.date) ?? 0) }.padding(.vertical, 6)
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

/// Something else that is going on in the same project.
struct NestedRow: View {
    let activity: Activity
    let hovering: Bool
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) {
                HStack(spacing: 8) {
                    SourceIcon(activity: activity, size: 14)
                    Text(activity.subject ?? activity.title).foregroundStyle(.white.opacity(0.85)).layoutPriority(1)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(activity.doing(at: context.date) ?? "").foregroundStyle(.white.opacity(0.4))
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11.5))
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(activity.url != nil || activity.app != nil)
            TimeOrDismiss(activity: activity, hovering: hovering, dismiss: dismiss)
        }
        .frame(height: 28)
    }
}

extension Activity {
    /// A few words on where it stands.
    func doing(at now: Date) -> String? {
        if state == .running, expected != nil { return estimatedTimeLeft(at: now).map { "about \(roughly($0)) left" } ?? "taking longer than usual" }
        if agent != nil, state == .running { return steps?.last?.label }
        return detail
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
        if activity.isTimer, let expected = activity.expected {
            guard activity.state == .running else { return Text("") } // over, and not counting any more
            return Text(timerInterval: activity.startedAt...activity.startedAt.addingTimeInterval(expected), countsDown: true)
        }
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

/// A small button inside a row.
struct Pill: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.black)
                .padding(.horizontal, 9).frame(height: 20).background(.white, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

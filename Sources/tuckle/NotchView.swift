import TuckleCore
import SwiftUI

struct NotchView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let open = model.presentation != .closed
        let visible = model.showsWings || open
        // No flare when hidden, so the shape sits exactly behind the real notch.
        let ear: CGFloat = open ? 8 : visible ? 5 : 0
        let radius: CGFloat = open ? 24 : 10
        VStack(spacing: 0) {
            status
                .frame(width: open ? NotchModel.openWidth : model.width, height: model.notch.height)
                .opacity(visible && !open ? 1 : 0) // the open notch says the same, only better
            content
        }
        // Laid out at its final size and revealed by the shape, so nothing moves while it opens.
        .fixedSize()
        .coordinateSpace(name: "notch")
        .frame(width: model.size.width, height: model.size.height, alignment: .top)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius))
        .background {
            NotchShape(ear: ear, radius: radius)
                .fill(.black)
                .padding(.horizontal, -ear)
                .shadow(color: .black.opacity(open ? 0.3 : 0), radius: 8, y: 3)
        }
        // Without a physical notch there is nothing to blend into, so hide completely.
        .opacity(model.hasNotch || visible ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(open ? .spring(duration: 0.32, bounce: 0.12) : .smooth(duration: 0.24), value: model.size)
        .animation(.easeOut(duration: 0.16), value: model.presentation)
        .environment(\.colorScheme, .dark)
        .environment(\.turtleLook, model.life.look)
    }

    /// Either side of the notch, while something is going on: what is working on the left, how many on the right.
    private var status: some View {
        HStack(spacing: 0) {
            Group {
                if let activity = model.current {
                    HStack(spacing: 5) {
                        SourceIcon(activity: activity, size: 16)
                        GlidingText(text: activity.name, width: model.wing - 32).foregroundStyle(.white.opacity(0.9))
                    }
                    .id(activity.id)
                    .transition(.opacity)
                } else if let track = model.nowPlaying, model.isPlaying {
                    Artwork(data: track.artwork, size: 18)
                }
            }
            .frame(width: model.wing - 11, alignment: .leading)
            .padding(.leading, 11)
            Spacer(minLength: 0)
            Group {
                HStack(spacing: 8) {
                    if model.isPlaying { Equalizer().frame(width: 12, height: 11) }
                    if let urgent = model.activities.first {
                        Text("\(model.projects.count)").foregroundStyle(urgent.state.color).contentTransition(.numericText())
                    }
                }
            }
            .frame(width: model.wing - 12, alignment: .trailing)
            .padding(.trailing, 12)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .animation(.easeOut(duration: 0.2), value: model.current?.id)
    }

    @ViewBuilder private var content: some View {
        if model.presentation != .closed {
            Group {
                switch model.presentation {
                case .closed: EmptyView()
                case let .alert(activity): AlertCard(activity: activity)
                case let .approval(approval): request(approval).id(approval.id)
                case .home: home
                }
            }
            .padding(.horizontal, NotchModel.margin)
            .padding(.bottom, NotchModel.margin)
            .frame(width: NotchModel.openWidth)
            .background(GeometryReader { area in
                Color.clear.preference(key: ContentHeight.self, value: area.size.height)
            })
            .onPreferenceChange(ContentHeight.self) { height in
                if height > 0, height != model.contentHeight { model.contentHeight = height }
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder private func request(_ approval: Approval) -> some View {
        if approval.questions.isEmpty {
            ApprovalCard(approval: approval, width: NotchModel.openWidth - 2 * NotchModel.margin - 24,
                         othersWaiting: model.approvals.count - 1,
                         decide: { model.decide(approval, .allow($0)) }, open: { model.openSession(of: approval) })
        } else {
            QuestionCard(approval: approval, answer: { model.decide(approval, .answers($0)) },
                         open: { model.openSession(of: approval) })
        }
    }

    private var home: some View {
        VStack(spacing: 0) {
            if let group = model.projects.first {
                VStack(spacing: 0) {
                    HeroCard(activity: group.lead, hovering: model.pointedID == group.lead.id, open: { model.open(group.lead) },
                             dismiss: { model.dismiss(group.lead.id) })
                        .overlay(alignment: .bottomTrailing) { action(for: group.lead).padding(12) }
                        .modifier(ReportsFrame(id: group.lead.id))
                    if !group.rest.isEmpty {
                        Rectangle().fill(.white.opacity(0.1)).frame(height: 1).padding(.horizontal, 12)
                        nested(group.rest).padding(.horizontal, 12).padding(.vertical, 4)
                    }
                }
                .modifier(Glow(color: group.lead.state.glow))
            } else {
                HStack(spacing: 14) {
                    Turtle(mood: model.isPlaying ? .dancing : .asleep)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.isPlaying ? "Enjoying this one" : "All quiet").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                        Text(model.life.summary).font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                        if let today = model.todaySummary {
                            Text(today).font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .modifier(Glow(color: nil))
            }
            if !model.others.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.others) { group in
                        row(group.lead)
                        // Under the project's name
                        nested(group.rest).padding(.leading, 37).padding(.trailing, 10)
                    }
                }
                .padding(.top, 4)
            }
            if model.hiddenCount > 0 {
                Text("\(model.hiddenCount) more").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)).frame(height: 20)
            }
            if let track = model.nowPlaying {
                MediaRow(track: track, send: model.media.send).frame(height: 54)
                    .modifier(Glow(color: nil))
                    .padding(.top, 6)
            }
            if !model.recent.isEmpty {
                if !model.others.isEmpty { divider } else { Color.clear.frame(height: 6) }
                ForEach(model.recent) { group in
                    ForEach([group.lead] + group.rest) { activity in
                        HStack(spacing: 0) {
                        Button { model.open(activity) } label: {
                            QuietRow(title: activity.id == group.lead.id ? activity.name : nil,
                                     detail: activity.agent == nil ? activity.subject ?? activity.detail : activity.detail,
                                     time: { ago($0.timeIntervalSince(activity.finishedAt ?? $0)) }) {
                                SourceIcon(activity: activity, size: 15).opacity(0.8)
                            }
                        }
                        .buttonStyle(.plain)
                        action(for: activity).padding(.trailing, 10)
                        }
                    }
                }
            }
            if model.charging != nil || model.nextEvent != nil { divider }
            if let charging = model.charging {
                QuietRow(title: "Charging", detail: "\(charging.percent)%", time: { _ in charging.timeLeft }) {
                    Image(systemName: "bolt.fill").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                }
            }
            if let event = model.nextEvent {
                QuietRow(title: event.title, detail: nil, time: { "in " + span(event.start.timeIntervalSince($0)) }) {
                    Image(systemName: "calendar").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                }
            }
        }
        .onPreferenceChange(RowFrames.self) { model.rowFrames = $0 }
    }

    /// What you can do about a result, if anything.
    @ViewBuilder private func action(for activity: Activity) -> some View {
        if model.canFix(activity) {
            Pill(title: "Fix it") { model.fix(activity) }
        }
    }

    private func nested(_ activities: [Activity]) -> some View {
        ForEach(activities) { activity in
            NestedRow(activity: activity, hovering: model.pointedID == activity.id, open: { model.open(activity) },
                      dismiss: { model.dismiss(activity.id) })
                .overlay(alignment: .trailing) { action(for: activity).padding(.trailing, 44) }
                .modifier(ReportsFrame(id: activity.id))
        }
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
            .padding(.horizontal, 10)
            .frame(height: 13)
    }

    private func row(_ activity: Activity) -> some View {
        ActivityRow(activity: activity, hovering: model.pointedID == activity.id, open: { model.open(activity) },
                    dismiss: { model.dismiss(activity.id) })
            .frame(height: 34)
            .overlay(alignment: .trailing) { action(for: activity).padding(.trailing, 54) }
            .modifier(ReportsFrame(id: activity.id))
    }
}

/// A smaller, dimmer line for things that are over or still to come.
private struct QuietRow<Icon: View>: View {
    /// Left out when the line above belongs to the same project.
    let title: String?
    let detail: String?
    let time: (Date) -> String
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 9) {
            icon.frame(width: 18)
            if let title { Text(title).foregroundStyle(.white.opacity(0.75)).layoutPriority(1) }
            if let detail { Text(detail).foregroundStyle(.white.opacity(0.4)) }
            Spacer(minLength: 0)
            TimelineView(.everyMinute) { Text(time($0.date)).foregroundStyle(.white.opacity(0.4)).monospacedDigit() }
                .fixedSize()
        }
        .font(.system(size: 11))
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .contentShape(Rectangle())
    }
}

private struct ActivityRow: View {
    let activity: Activity
    let hovering: Bool
    let open: () -> Void
    let dismiss: () -> Void

    private var canOpen: Bool { activity.url != nil || activity.app != nil }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: open) { summary.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .allowsHitTesting(canOpen) // not .disabled, which would dim the row
                .accessibilityHint(canOpen ? "Goes to where this is running" : "")
            TimeOrDismiss(activity: activity, hovering: hovering, dismiss: dismiss)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(.white.opacity(hovering ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var summary: some View {
        HStack(spacing: 9) {
            SourceIcon(activity: activity, size: 18)
            Text(activity.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                .layoutPriority(1)
            if let doing = activity.state == .running ? activity.subject ?? activity.steps?.last?.label
                : [activity.subject, activity.detail].compactMap({ $0 }).first {
                Text(doing).font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }
}

private struct MediaRow: View {
    let track: NowPlaying
    let send: (MediaCommand) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Artwork(data: track.artwork, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(track.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                if let artist = track.artist, !artist.isEmpty {
                    Text(artist).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                }
                if track.progress() != nil {
                    TimelineView(.periodic(from: .now, by: 1)) { Bar(value: track.progress(at: $0.date) ?? 0) }
                        .padding(.top, 4)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                button(.previous, "backward.fill", "Previous track", size: 11)
                button(.toggle, track.playing ? "pause.fill" : "play.fill", track.playing ? "Pause" : "Play", size: 16)
                button(.next, "forward.fill", "Next track", size: 11)
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
    }

    private func button(_ command: MediaCommand, _ symbol: String, _ label: String, size: CGFloat) -> some View {
        Button { send(command) } label: {
            Image(systemName: symbol).font(.system(size: size)).frame(width: 28, height: 32)
                .contentTransition(.symbolEffect(.replace))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityLabel(label)
    }
}

private func ago(_ seconds: Double) -> String {
    seconds < 60 ? "just now" : span(seconds - 59) + " ago" // whole minutes that have passed
}

/// Rounded to one unit: 1 min, 45 min, 3 h, 2 d.
private func span(_ seconds: Double) -> String {
    let minutes = max(1, Int((seconds / 60).rounded(.up)))
    if minutes < 60 { return "\(minutes) min" }
    return minutes < 1440 ? "\(minutes / 60) h" : "\(minutes / 1440) d"
}

private struct AlertCard: View {
    let activity: Activity

    var body: some View {
        HStack(spacing: 12) {
            Turtle(mood: activity.state.mood, width: 52)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    SourceIcon(activity: activity, size: 14)
                    Text(activity.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
                if let detail = activity.agent != nil ? activity.detail
                    : [activity.subject, activity.detail].compactMap({ $0 }).joined(separator: " · ") {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .modifier(Glow(color: activity.state.glow))
    }
}

private struct ContentHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Where each row is, so the model can tell which one the pointer is on.
private struct RowFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

private struct ReportsFrame: ViewModifier {
    let id: String

    func body(content: Content) -> some View {
        content.background(GeometryReader { area in
            Color.clear.preference(key: RowFrames.self, value: [id: area.frame(in: .named("notch"))])
        })
    }
}

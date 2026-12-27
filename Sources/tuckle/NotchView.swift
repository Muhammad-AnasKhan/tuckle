import TuckleCore
import SwiftUI

struct NotchView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let open = model.presentation != .closed
        let visible = model.showsWings || open
        // No flare when hidden, so the shape sits exactly behind the real notch.
        let ear: CGFloat = open ? 8 : visible ? 5 : 0
        let radius: CGFloat = open ? 18 : 10
        VStack(spacing: 0) {
            status
                .frame(width: model.width, height: model.notch.height)
                .opacity(visible ? 1 : 0)
            content
        }
        // Laid out at its final size and revealed by the shape, so nothing moves while it opens.
        .fixedSize()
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
    }

    /// Either side of the notch, while something is going on: what is working on the left, how many on the right.
    private var status: some View {
        HStack(spacing: 0) {
            Group {
                if let activity = model.current {
                    HStack(spacing: 6) {
                        SourceIcon(activity: activity, size: 16)
                        Text(activity.name).foregroundStyle(.white.opacity(0.9)).truncationMode(.tail)
                    }
                    .id(activity.id)
                    .transition(.opacity)
                }
            }
            .frame(width: NotchModel.wing - 14, alignment: .leading)
            .padding(.leading, 12)
            .padding(.trailing, 2)
            Spacer(minLength: 0)
            Group {
                if let urgent = model.activities.first {
                    Text("\(model.activities.count)").foregroundStyle(urgent.state.color).contentTransition(.numericText())
                }
            }
            .frame(width: NotchModel.wing - 14, alignment: .trailing)
            .padding(.trailing, 14)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .animation(.easeOut(duration: 0.2), value: model.current?.id)
    }

    @ViewBuilder private var content: some View {
        switch model.presentation {
        case .closed:
            EmptyView()
        case let .alert(activity):
            row(activity)
                .padding(.horizontal, 5)
                .frame(width: model.width)
                .transition(.opacity)
        case let .approval(approval):
            ApprovalCard(approval: approval, width: model.width, othersWaiting: model.approvals.count - 1,
                         decide: { model.decide(approval, allow: $0) },
                         open: { model.openSession(of: approval) })
                .frame(width: model.width)
                .id(approval.id)
                .transition(.opacity)
        case .home:
            home.padding(.horizontal, 5).frame(width: model.width).transition(.opacity)
        }
    }

    private var home: some View {
        VStack(spacing: 0) {
            if let track = model.nowPlaying {
                MediaRow(track: track, send: model.media.send).frame(height: NotchModel.mediaHeight)
            }
            if model.activities.isEmpty {
                Text("Nothing running").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .frame(height: NotchModel.rowHeight)
            }
            ForEach(model.visibleRows, content: row)
            if model.activities.count > NotchModel.maxRows {
                Text("\(model.activities.count - NotchModel.maxRows) more")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(height: NotchModel.overflowHeight)
            }
            if !model.recent.isEmpty {
                divider
                ForEach(model.recent) { activity in
                    Button { model.open(activity) } label: {
                        QuietRow(title: activity.name, detail: activity.note,
                                 time: { ago($0.timeIntervalSince(activity.finishedAt ?? $0)) }) {
                            SourceIcon(activity: activity, size: 15).opacity(0.8)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if let event = model.nextEvent {
                divider
                QuietRow(title: event.title, detail: nil, time: { "in " + span(event.start.timeIntervalSince($0)) }) {
                    Image(systemName: "calendar").font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                }
            }
        }
    }

    private var divider: some View {
        Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
            .padding(.horizontal, 10)
            .frame(height: NotchModel.dividerHeight)
    }

    private func row(_ activity: Activity) -> some View {
        ActivityRow(activity: activity, hovering: model.pointedID == activity.id, open: { model.open(activity) },
                    dismiss: { model.dismiss(activity.id) })
            .frame(height: NotchModel.rowHeight)
    }
}

/// A smaller, dimmer line for things that are over or still to come.
private struct QuietRow<Icon: View>: View {
    let title: String
    let detail: String?
    let time: (Date) -> String
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: 9) {
            icon.frame(width: 18)
            Text(title).foregroundStyle(.white.opacity(0.75)).layoutPriority(1)
            if let detail { Text(detail).foregroundStyle(.white.opacity(0.4)) }
            Spacer(minLength: 0)
            TimelineView(.everyMinute) { Text(time($0.date)).foregroundStyle(.white.opacity(0.4)).monospacedDigit() }
                .fixedSize()
        }
        .font(.system(size: 11))
        .lineLimit(1)
        .truncationMode(.middle)
        .padding(.horizontal, 10)
        .frame(height: NotchModel.quietRowHeight)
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
            // The time gives way to a dismiss button under the pointer.
            ZStack(alignment: .trailing) {
                elapsed
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
                    .opacity(hovering ? 0 : 1)
                Button(action: dismiss) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.7))
                .opacity(hovering ? 1 : 0)
                .accessibilityLabel("Dismiss \(activity.title)")
            }
            .frame(minWidth: 40, alignment: .trailing)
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
            if let note = activity.note {
                Text(note).font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private var elapsed: Text {
        if let progress = activity.progress {
            return Text(progress, format: .percent.precision(.fractionLength(0)))
        }
        if let finished = activity.finishedAt {
            return Text(clock(finished.timeIntervalSince(activity.startedAt)))
        }
        return Text(activity.startedAt, style: .timer)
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

/// 75 becomes 1:15, and 3675 becomes 1:01:15.
private func clock(_ seconds: Double) -> String {
    let total = Int(max(0, seconds).rounded())
    let tail = String(format: "%02d", total % 60)
    return total < 3600 ? "\(total / 60):\(tail)" : String(format: "%d:%02d:", total / 3600, total / 60 % 60) + tail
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

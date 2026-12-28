import SwiftUI
import TuckleCore

/// Tells a finished session what to do next, without going back to it.
struct ReplyCard: View {
    let activity: Activity
    @Binding var draft: String
    let send: () -> Void
    let cancel: () -> Void
    @FocusState private var isFocused: Bool

    private var isEmpty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                Turtle(mood: .asking, width: 58)
                VStack(alignment: .leading, spacing: 2) {
                    Text(activity.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(ActivityState.success.color)
                    Text(activity.detail ?? "Finished").font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: cancel) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .accessibilityLabel("Close")
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("What’s next?", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .lineLimit(1...5)
                    .focused($isFocused)
                    .onSubmit { if !isEmpty { send() } }
                    .onExitCommand(perform: cancel)
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .background(.white.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                        .frame(width: 32, height: 32).background(.white, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(isEmpty)
                .opacity(isEmpty ? 0.35 : 1)
                .accessibilityLabel("Send")
            }
        }
        .padding(12)
        .modifier(Glow(color: nil))
        .onAppear { isFocused = true }
    }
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

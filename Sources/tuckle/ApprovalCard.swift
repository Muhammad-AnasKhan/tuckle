import AppKit
import TuckleCore
import SwiftUI

struct ApprovalCard: View {
    let approval: Approval
    /// Width available to the command.
    let width: CGFloat
    let othersWaiting: Int
    let decide: (Bool) -> Void
    let open: () -> Void

    /// Ignores clicks at first, in case the card appeared under a click meant for something else.
    @State private var armed = false
    /// How much of the command is still below the edge
    @State private var hidden: CGFloat = .infinity

    private static let inset: CGFloat = 8
    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    /// About seven lines, the last one cut off so that it is clear there is more
    private static let maxHeight: CGFloat = 104

    /// Fits most commands exactly. Longer ones scroll.
    private static func requestHeight(for approval: Approval, width: CGFloat) -> CGFloat {
        let text = (approval.request as NSString).boundingRect(
            with: CGSize(width: width - 2 * inset, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return ceil(text.height) + 2 * inset + 2
    }

    var body: some View {
        let fullHeight = Self.requestHeight(for: approval, width: width)
        VStack(spacing: 10) {
            CardTitle(mood: .calling, name: approval.name, folder: approval.folder, title: "Allow \(approval.tool)?",
                      badge: othersWaiting > 0 ? "+\(othersWaiting)" : nil, open: open)

            ScrollView {
                Text(verbatim: approval.request)
                    .font(Font(Self.font))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Self.inset)
                    .background(GeometryReader { area in
                        Color.clear.preference(key: HiddenBelow.self, value: area.frame(in: .named("command")).maxY - Self.maxHeight)
                    })
            }
            .coordinateSpace(name: "command")
            .onPreferenceChange(HiddenBelow.self) { hidden = $0 }
            .frame(height: min(fullHeight, Self.maxHeight))
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if fullHeight > Self.maxHeight, hidden > 4 {
                    Label(moreLines(fullHeight), systemImage: "arrow.down").font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.black).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(ActivityState.waiting.color, in: Capsule())
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }

            HStack(spacing: 8) {
                button("Deny", prominent: false) { decide(false) }
                button("Allow Once", prominent: true) { decide(true) }
            }
            .frame(height: 30)
        }
        .padding(12)
        .modifier(Glow(color: ActivityState.waiting.color))
        .task {
            try? await Task.sleep(for: .milliseconds(400))
            armed = true
        }
    }

    /// Says how much you haven't seen, because you are about to allow all of it.
    private func moreLines(_ fullHeight: CGFloat) -> String {
        let lines = max(1, Int((min(hidden, fullHeight - Self.maxHeight) / NSLayoutManager().defaultLineHeight(for: Self.font)).rounded(.up)))
        return "\(lines) more line\(lines == 1 ? "" : "s")"
    }

    private func button(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { CardButtonLabel(title: title, prominent: prominent) }
        .buttonStyle(.plain)
        .disabled(!armed)
        .opacity(armed ? 1 : 0.4)
        .animation(.easeOut(duration: 0.15), value: armed)
    }
}

private struct HiddenBelow: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

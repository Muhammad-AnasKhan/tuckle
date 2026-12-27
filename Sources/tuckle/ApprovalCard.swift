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
    @State private var readToEnd = false

    private static let inset: CGFloat = 8
    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    /// Fits short commands exactly. Longer ones scroll.
    private static func requestHeight(for approval: Approval, width: CGFloat) -> CGFloat {
        let text = (approval.request as NSString).boundingRect(
            with: CGSize(width: width - 2 * inset, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return min(ceil(text.height) + 2 * inset + 2, 124)
    }

    var body: some View {
        let requestHeight = Self.requestHeight(for: approval, width: width)
        VStack(spacing: 10) {
            CardTitle(mood: .calling, name: approval.name, folder: approval.folder, title: "Allow \(approval.tool)?",
                      badge: othersWaiting > 0 ? "+\(othersWaiting)" : nil, open: open)

            ScrollView {
                Text(verbatim: approval.request)
                    .font(Font(Self.font))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Self.inset)
                    .background(GeometryReader { content in
                        Color.clear.preference(key: BottomEdge.self, value: content.frame(in: .named("request")).maxY)
                    })
            }
            .coordinateSpace(name: "request")
            .frame(height: requestHeight)
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .onPreferenceChange(BottomEdge.self) { if $0 <= requestHeight + 2 { readToEnd = true } }

            HStack(spacing: 8) {
                button("Deny", prominent: false) { decide(false) }
                if readToEnd {
                    button("Allow Once", prominent: true) { decide(true) }
                } else {
                    Text("Scroll to the end to allow").font(.system(size: 11))
                        .foregroundStyle(ActivityState.waiting.color)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 30)
        }
        .padding(12)
        .modifier(Glow(color: ActivityState.waiting.color))
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            armed = true
        }
    }

    private func button(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { CardButtonLabel(title: title, prominent: prominent) }
        .buttonStyle(.plain)
        .disabled(!armed)
        .opacity(armed ? 1 : 0.4)
        .animation(.easeOut(duration: 0.15), value: armed)
    }
}

private struct BottomEdge: PreferenceKey {
    static let defaultValue = CGFloat.infinity // unknown must never count as read
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

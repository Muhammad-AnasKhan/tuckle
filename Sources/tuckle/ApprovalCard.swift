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

    private static let inset: CGFloat = 8
    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    private static let maxHeight: CGFloat = 240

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
            }
            .frame(height: min(fullHeight, Self.maxHeight))
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if fullHeight > Self.maxHeight {
                    Label("Scroll for more", systemImage: "arrow.down").font(.system(size: 10, weight: .medium))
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

    private func button(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { CardButtonLabel(title: title, prominent: prominent) }
        .buttonStyle(.plain)
        .disabled(!armed)
        .opacity(armed ? 1 : 0.4)
        .animation(.easeOut(duration: 0.15), value: armed)
    }
}

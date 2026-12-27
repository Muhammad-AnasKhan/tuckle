import AppKit
import TuckleCore
import SwiftUI

struct ApprovalCard: View {
    let approval: Approval
    let width: CGFloat
    let othersWaiting: Int
    let decide: (Bool) -> Void
    let open: () -> Void

    /// Ignores clicks at first, in case the card appeared under a click meant for something else.
    @State private var armed = false
    @State private var readToEnd = false

    private static let titleHeight: CGFloat = 24, buttonHeight: CGFloat = 28, gap: CGFloat = 8
    private static let side: CGFloat = 12, inset: CGFloat = 8, bottom: CGFloat = 12
    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    static func height(for approval: Approval, width: CGFloat) -> CGFloat {
        titleHeight + gap + requestHeight(for: approval, width: width) + gap + buttonHeight + bottom
    }

    /// Fits short commands exactly. Longer ones scroll.
    private static func requestHeight(for approval: Approval, width: CGFloat) -> CGFloat {
        let text = (approval.request as NSString).boundingRect(
            with: CGSize(width: width - 2 * (side + inset), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        return min(ceil(text.height) + 2 * inset + 2, 124)
    }

    var body: some View {
        let requestHeight = Self.requestHeight(for: approval, width: width)
        VStack(spacing: Self.gap) {
            HStack(spacing: 7) {
                Image(systemName: "hand.raised.fill").font(.system(size: 11)).foregroundStyle(ActivityState.waiting.color)
                Text("Allow \(approval.tool)?").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .layoutPriority(1)
                Text(approval.folder ?? approval.title).font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                    .truncationMode(.head)
                Spacer(minLength: 0)
                if othersWaiting > 0 {
                    Text("+\(othersWaiting)").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ActivityState.waiting.color)
                        .accessibilityLabel("\(othersWaiting) more waiting")
                }
                Button(action: open) {
                    Image(systemName: "arrow.up.forward").font(.system(size: 10, weight: .semibold))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .accessibilityLabel("Open this session")
            }
            .lineLimit(1)
            .frame(height: Self.titleHeight)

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
                button("Deny", text: .white, fill: .white.opacity(0.16)) { decide(false) }
                if readToEnd {
                    button("Allow Once", text: .black, fill: .white) { decide(true) }
                } else {
                    Text("Scroll to the end to allow").font(.system(size: 11))
                        .foregroundStyle(ActivityState.waiting.color)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: Self.buttonHeight)
        }
        .padding(.horizontal, Self.side)
        .padding(.bottom, Self.bottom)
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            armed = true
        }
    }

    private func button(_ title: String, text: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
        }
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

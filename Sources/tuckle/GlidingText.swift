import AppKit
import SwiftUI

/// One line that always fits: a little smaller if that is enough, and otherwise it glides past once.
struct GlidingText: View {
    let text: String
    let width: CGFloat
    @State private var offset: CGFloat = 0

    private static let font = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let smallest = 0.84

    var body: some View {
        let natural = ceil((text as NSString).size(withAttributes: [.font: Self.font]).width) + 1
        let overflow = natural - width
        Group {
            if natural * Self.smallest <= width {
                Text(text).minimumScaleFactor(Self.smallest).frame(width: min(natural, width), alignment: .leading)
            } else {
                Text(text).fixedSize().offset(x: offset)
                    .frame(width: width, alignment: .leading)
                    // Fades where there is more to see.
                    .mask {
                        HStack(spacing: 0) {
                            LinearGradient(colors: [offset < 0 ? .clear : .black, .black], startPoint: .leading, endPoint: .trailing).frame(width: 9)
                            Color.black
                            LinearGradient(colors: [.black, offset > -overflow + 1 ? .clear : .black], startPoint: .leading, endPoint: .trailing).frame(width: 12)
                        }
                    }
                    .task(id: text) {
                        offset = 0
                        try? await Task.sleep(for: .seconds(0.9))
                        guard !Task.isCancelled else { return }
                        let time = max(0.6, overflow / 28)
                        withAnimation(.easeInOut(duration: time)) { offset = -overflow }
                        try? await Task.sleep(for: .seconds(time + 1.4))
                        withAnimation(.easeInOut(duration: 0.5)) { offset = 0 }
                    }
            }
        }
        .lineLimit(1)
        .accessibilityLabel(text)
    }
}

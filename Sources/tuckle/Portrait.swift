import AppKit
import SwiftUI
import TuckleCore

/// A picture of your turtle to share. It holds numbers only, and nothing about your projects.
struct Portrait: View {
    let life: TurtleLife

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.25, blue: 0.29), Color(red: 0.11, green: 0.16, blue: 0.33), Color(red: 0.24, green: 0.17, blue: 0.36)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(spacing: 34) {
                Turtle(mood: .happy, width: 270, frozenAt: 0.1)
                VStack(alignment: .leading, spacing: 7) {
                    Text(life.name).font(.system(size: 40, weight: .bold))
                    Text(life.stage.name).font(.system(size: 19, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                    HStack(spacing: 22) {
                        number(life.finished, "jobs done")
                        number(life.passedCI, "CI passes")
                        number(life.bestStreak, "best streak")
                    }
                    .padding(.top, 14)
                    Text("Grown with Tuckle").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45)).padding(.top, 14)
                }
            }
            .foregroundStyle(.white)
        }
        .frame(width: 640, height: 336)
        .environment(\.turtleLook, life.look)
    }

    private func number(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(value)").font(.system(size: 25, weight: .bold, design: .rounded))
            Text(label).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55))
        }
    }

    @MainActor static func copy(_ life: TurtleLife) {
        let renderer = ImageRenderer(content: Portrait(life: life))
        renderer.scale = 2
        guard let image = renderer.nsImage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}

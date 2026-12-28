import SwiftUI
import TuckleCore

/// Tuckle himself. Walks while there is work, looks up when he needs you, and tucks in when it's quiet.
struct Turtle: View {
    enum Mood { case asleep, walking, calling, asking, happy, dizzy, dancing }

    let mood: Mood
    var width: CGFloat = 84
    /// Draws a single moment instead of moving.
    var frozenAt: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let canvas = CGSize(width: 112, height: 78)

    var body: some View {
        // Only drawn while the notch is open, so the animation costs nothing the rest of the time.
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion || frozenAt != nil)) { context in
            Canvas { canvas, size in
                canvas.scaleBy(x: size.width / Self.canvas.width, y: size.height / Self.canvas.height)
                draw(in: &canvas, at: frozenAt ?? (reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate))
            }
        }
        .frame(width: width, height: width * Self.canvas.height / Self.canvas.width)
        .accessibilityHidden(true)
    }

    private static let skin = Color(red: 0.70, green: 0.90, blue: 0.58)
    private static let skinShade = Color(red: 0.55, green: 0.78, blue: 0.46)
    private static let ink = Color(red: 0.10, green: 0.17, blue: 0.15)

    private func draw(in canvas: inout GraphicsContext, at time: Double) {
        let stride = mood == .walking ? sin(time * 7) : mood == .dancing ? sin(time * 4) : 0
        let lift: Double = switch mood {
        case .walking: abs(stride) * -1.5
        case .happy: -abs(sin(time * 5)) * 5
        case .dancing: -abs(sin(time * 4)) * 4
        default: 0
        }
        let breath = mood == .asleep ? sin(time * 1.6) * 0.8 : 0

        // Tail and legs
        var tail = Path()
        tail.move(to: CGPoint(x: 16, y: 54 + lift))
        tail.addLine(to: CGPoint(x: 5, y: 60 + lift + stride))
        tail.addLine(to: CGPoint(x: 18, y: 61 + lift))
        if mood != .asleep { canvas.fill(tail, with: .color(Self.skinShade)) }
        for (x, phase) in [(24.0, 1.0), (58.0, -1.0)] {
            let step = max(0, stride * phase) * 4
            let height: Double = mood == .asleep ? 5 : 13
            canvas.fill(Path(roundedRect: CGRect(x: x + stride * phase * 2, y: 60 + min(lift, 0) - step, width: 13, height: height),
                             cornerRadius: 5), with: .color(Self.skinShade))
        }

        drawHead(in: &canvas, at: time, lift: lift)
        drawShell(in: &canvas, lift: lift + breath)
        drawSign(in: &canvas, at: time)
    }

    private func drawShell(in canvas: inout GraphicsContext, lift: Double) {
        let base = 58 + max(lift, -6), top = 12 + lift
        var dome = Path()
        dome.move(to: CGPoint(x: 11, y: base))
        dome.addCurve(to: CGPoint(x: 46, y: top), control1: CGPoint(x: 11, y: base - 28), control2: CGPoint(x: 25, y: top))
        dome.addCurve(to: CGPoint(x: 81, y: base), control1: CGPoint(x: 67, y: top), control2: CGPoint(x: 81, y: base - 28))
        dome.closeSubpath()
        canvas.fill(dome, with: .linearGradient(
            Gradient(colors: [Color(red: 0.36, green: 0.80, blue: 0.66), Color(red: 0.09, green: 0.47, blue: 0.43)]),
            startPoint: CGPoint(x: 36, y: top), endPoint: CGPoint(x: 52, y: base)))

        // Plates, clipped to the shell
        var plates = canvas
        plates.clip(to: dome)
        for (x, y, radius) in [(46.0, 32.0, 11.0), (24.0, 44.0, 8.0), (68.0, 44.0, 8.0)] {
            var hexagon = Path()
            for corner in 0..<6 {
                let angle = Double(corner) * .pi / 3
                let point = CGPoint(x: x + cos(angle) * radius, y: y + lift + sin(angle) * radius * 0.9)
                if corner == 0 { hexagon.move(to: point) } else { hexagon.addLine(to: point) }
            }
            hexagon.closeSubpath()
            plates.fill(hexagon, with: .color(.white.opacity(0.16)))
        }
        canvas.fill(Path(roundedRect: CGRect(x: 8, y: base - 4, width: 76, height: 9), cornerRadius: 4.5),
                    with: .color(Color(red: 0.96, green: 0.87, blue: 0.62)))
    }

    private func drawHead(in canvas: inout GraphicsContext, at time: Double, lift: Double) {
        var head: CGPoint = switch mood {
        case .asleep: CGPoint(x: 80, y: 57)
        case .walking: CGPoint(x: 91 + sin(time * 7) * 1.2, y: 42)
        case .calling, .asking: CGPoint(x: 90, y: 32 + sin(time * 4) * 1.5)
        case .happy: CGPoint(x: 91, y: 38)
        case .dancing: CGPoint(x: 90 + sin(time * 4) * 3, y: 37)
        case .dizzy: CGPoint(x: 91 + sin(time * 3) * 2, y: 50)
        }
        head.y += lift
        let radius: Double = mood == .asleep ? 12 : 15

        var neck = Path()
        neck.move(to: CGPoint(x: 70, y: 54 + lift))
        neck.addLine(to: CGPoint(x: head.x - 1, y: head.y + 4))
        canvas.stroke(neck, with: .color(Self.skinShade), style: StrokeStyle(lineWidth: 13, lineCap: .round))
        canvas.fill(circle(head, radius), with: .color(Self.skin))

        let blinks = time.truncatingRemainder(dividingBy: 3.4) < 0.13
        for side in [-1.0, 1.0] {
            let eye = CGPoint(x: head.x + 1.5 + side * 5.5, y: head.y - 1.5)
            switch mood {
            case .asleep: line(in: &canvas, from: CGPoint(x: eye.x - 2.5, y: eye.y), to: CGPoint(x: eye.x + 2.5, y: eye.y))
            case .happy, .dancing:
                var arc = Path()
                arc.addArc(center: CGPoint(x: eye.x, y: eye.y + 1.5), radius: 3, startAngle: .degrees(200), endAngle: .degrees(340), clockwise: false)
                canvas.stroke(arc, with: .color(Self.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            case .dizzy:
                line(in: &canvas, from: CGPoint(x: eye.x - 2.2, y: eye.y - 2.2), to: CGPoint(x: eye.x + 2.2, y: eye.y + 2.2))
                line(in: &canvas, from: CGPoint(x: eye.x + 2.2, y: eye.y - 2.2), to: CGPoint(x: eye.x - 2.2, y: eye.y + 2.2))
            case .walking, .calling, .asking:
                if blinks {
                    line(in: &canvas, from: CGPoint(x: eye.x - 2.5, y: eye.y), to: CGPoint(x: eye.x + 2.5, y: eye.y))
                } else {
                    let size = mood == .walking ? 2.8 : 3.4
                    canvas.fill(circle(eye, size), with: .color(Self.ink))
                    canvas.fill(circle(CGPoint(x: eye.x + 0.9, y: eye.y - 1), size * 0.35), with: .color(.white))
                }
            }
            canvas.fill(circle(CGPoint(x: head.x + 1.5 + side * 9, y: head.y + 4), 2.3),
                        with: .color(Color(red: 1, green: 0.56, blue: 0.52).opacity(0.65)))
        }
        if mood == .dancing {
            // Headphones
            var band = Path()
            band.addArc(center: CGPoint(x: head.x, y: head.y - 1), radius: 16.5, startAngle: .degrees(190), endAngle: .degrees(350), clockwise: false)
            canvas.stroke(band, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            for side in [-1.0, 1.0] {
                canvas.fill(Path(roundedRect: CGRect(x: head.x + side * 16 - 3.5, y: head.y - 6, width: 7, height: 13), cornerRadius: 3.5),
                            with: .color(Color(red: 1, green: 0.5, blue: 0.45)))
            }
        }
        if mood != .asleep, mood != .dizzy {
            var smile = Path()
            smile.addArc(center: CGPoint(x: head.x + 1.5, y: head.y + 3), radius: 2.6, startAngle: .degrees(25), endAngle: .degrees(155), clockwise: false)
            canvas.stroke(smile, with: .color(Self.ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
    }

    private func drawSign(in canvas: inout GraphicsContext, at time: Double) {
        switch mood {
        case .calling, .asking:
            let center = CGPoint(x: 101, y: 11)
            canvas.fill(circle(center, 9), with: .color(ActivityState.waiting.color))
            canvas.draw(Text(mood == .asking ? "?" : "!").font(.system(size: 13, weight: .black, design: .rounded)).foregroundStyle(.black), at: center)
        case .asleep:
            let rise = time.truncatingRemainder(dividingBy: 2.5) / 2.5
            canvas.draw(Text("z").font(.system(size: 13, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.7 * (1 - rise))),
                        at: CGPoint(x: 94 + rise * 6, y: 38 - rise * 16))
        case .dancing:
            for (offset, note) in [(0.0, "♪"), (0.5, "♫")] {
                let rise = (time / 2 + offset).truncatingRemainder(dividingBy: 1)
                canvas.draw(Text(note).font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.85 * (1 - rise))),
                            at: CGPoint(x: 62 + offset * 14 + sin(rise * 6) * 3, y: 14 - rise * 10))
            }
        case .walking, .happy, .dizzy:
            break
        }
    }

    private func circle(_ center: CGPoint, _ radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private func line(in canvas: inout GraphicsContext, from start: CGPoint, to end: CGPoint) {
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        canvas.stroke(path, with: .color(Self.ink), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }
}

extension ActivityState {
    var mood: Turtle.Mood {
        switch self {
        case .running: .walking
        case .waiting: .calling
        case .success: .happy
        case .error: .dizzy
        }
    }
}

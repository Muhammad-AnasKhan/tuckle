import SwiftUI
import TuckleCore

/// Tuckle himself. Walks while there is work, looks up when he needs you, and tucks in when it's quiet.
struct Turtle: View {
    enum Mood { case asleep, walking, calling, asking, happy, dizzy, dancing }

    let mood: Mood
    var width: CGFloat = 84
    /// Draws a single moment instead of moving.
    var frozenAt: Double?
    /// For an egg in a hurry
    var rolls = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.turtleLook) private var look

    private static let canvas = CGSize(width: 112, height: 78)
    /// How far an egg gets in one turn, for each point of `width`
    static let roll: CGFloat = 165 / 112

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
        if look.stage == .egg {
            drawEgg(in: &canvas, at: time)
            return drawSign(in: &canvas, at: time)
        }
        // The young are smaller, with their feet on the same ground.
        let size: Double = switch look.stage {
        case .egg, .hatchling: 0.74
        case .young: 0.87
        // Room for what he wears, or what grows on him
        case .grown: look.hat == .party || look.hat == .crown ? 0.87 : 1
        case .elder: 0.87
        }
        var body = canvas
        body.translateBy(x: 54 * (1 - size), y: 73 * (1 - size))
        body.scaleBy(x: size, y: size)
        drawBody(in: &body, at: time)
        drawSign(in: &canvas, at: time)
    }

    private func drawEgg(in canvas: inout GraphicsContext, at time: Double) {
        // He can't walk yet, so he rocks.
        let angle: Double = switch mood {
        case .walking: sin(time * 7) * 9
        case .calling, .asking, .happy: sin(time * 10) * 6
        case .dancing: sin(time * 4) * 11
        case .asleep, .dizzy: sin(time * 1.6) * 1.5
        }
        var shape = Path()
        shape.move(to: CGPoint(x: 0, y: -58))
        shape.addCurve(to: CGPoint(x: 23, y: -21), control1: CGPoint(x: 13, y: -58), control2: CGPoint(x: 23, y: -38))
        shape.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: 23, y: -8), control2: CGPoint(x: 13, y: 0))
        shape.addCurve(to: CGPoint(x: -23, y: -21), control1: CGPoint(x: -13, y: 0), control2: CGPoint(x: -23, y: -8))
        shape.addCurve(to: CGPoint(x: 0, y: -58), control1: CGPoint(x: -23, y: -38), control2: CGPoint(x: -13, y: -58))
        var egg = canvas
        if rolls {
            // An egg isn't round, so its middle goes up and down while its edge stays on the ground.
            let turn = CGAffineTransform(rotationAngle: time * 7).translatedBy(x: 0, y: 29)
            canvas.fill(Path(ellipseIn: CGRect(x: 38, y: 69.5, width: 32, height: 6)), with: .color(.black.opacity(0.28)))
            egg.translateBy(x: 54, y: 72 - shape.applying(turn).cgPath.boundingBoxOfPath.maxY)
            egg.concatenate(turn)
        } else {
            egg.translateBy(x: 54, y: 72)
            egg.rotate(by: .degrees(angle))
        }
        egg.fill(shape, with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.98, blue: 0.9), Color(red: 0.86, green: 0.82, blue: 0.68)]),
                                              startPoint: CGPoint(x: -10, y: -55), endPoint: CGPoint(x: 14, y: 0)))
        var spots = egg
        spots.clip(to: shape)
        for (x, y, radius) in [(-11.0, -34.0, 5.0), (10.0, -43.0, 3.5), (13.0, -18.0, 6.0), (-13.0, -12.0, 4.0), (1.0, -23.0, 3.0)] {
            spots.fill(circle(CGPoint(x: x, y: y), radius), with: .color(Color(red: 0.42, green: 0.78, blue: 0.66).opacity(0.75)))
        }
        if look.cracks > 0 {
            var crack = Path()
            let points = [(-21.0, -29.0), (-13.0, -25.0), (-7.0, -32.0), (0.0, -26.0), (7.0, -33.0), (14.0, -27.0), (21.0, -31.0)]
            crack.move(to: CGPoint(x: points[0].0, y: points[0].1))
            for point in points.dropFirst().prefix(Int((look.cracks * 6).rounded())) { crack.addLine(to: CGPoint(x: point.0, y: point.1)) }
            egg.stroke(crack, with: .color(Self.ink.opacity(0.8)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
    }

    private func drawBody(in canvas: inout GraphicsContext, at time: Double) {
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
    }

    private func drawShell(in canvas: inout GraphicsContext, lift: Double) {
        let base = 58 + max(lift, -6), top = 12 + lift
        var dome = Path()
        dome.move(to: CGPoint(x: 11, y: base))
        dome.addCurve(to: CGPoint(x: 46, y: top), control1: CGPoint(x: 11, y: base - 28), control2: CGPoint(x: 25, y: top))
        dome.addCurve(to: CGPoint(x: 81, y: base), control1: CGPoint(x: 67, y: top), control2: CGPoint(x: 81, y: base - 28))
        dome.closeSubpath()
        canvas.fill(dome, with: .linearGradient(
            Gradient(colors: look.shell.colors),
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
        if look.shell == .night {
            for (x, y, radius) in [(34.0, 27.0, 1.2), (58.0, 24.0, 1.5), (27.0, 35.0, 0.9), (70.0, 34.0, 1.1), (47.0, 46.0, 1.2)] {
                canvas.fill(circle(CGPoint(x: x, y: y + lift), radius), with: .color(.white.opacity(0.9)))
            }
        }
        if look.stage == .hatchling {
            // A piece of his egg is still on his back.
            var piece = Path()
            piece.move(to: CGPoint(x: 30, y: top + 7))
            piece.addQuadCurve(to: CGPoint(x: 62, y: top + 7), control: CGPoint(x: 46, y: top - 13))
            for (x, y) in [(56.0, 12.0), (51.0, 6.0), (46.0, 13.0), (40.0, 6.0), (35.0, 12.0)] { piece.addLine(to: CGPoint(x: x, y: top + y)) }
            piece.closeSubpath()
            canvas.fill(piece, with: .color(Color(red: 1, green: 0.97, blue: 0.88)))
        }
        if look.stage == .elder {
            // Moss, and what grows on it
            for (x, y, radius) in [(30.0, 21.0, 6.0), (37.0, 16.0, 6.5), (45.0, 13.0, 6.0)] {
                canvas.fill(circle(CGPoint(x: x, y: y + lift), radius), with: .color(Color(red: 0.55, green: 0.76, blue: 0.36)))
            }
            line(in: &canvas, from: CGPoint(x: 37, y: 11 + lift), to: CGPoint(x: 36, y: 4 + lift))
            for angle in 0..<5 {
                let turn = Double(angle) * 2 * .pi / 5
                canvas.fill(circle(CGPoint(x: 36 + cos(turn) * 2.6, y: 3 + lift + sin(turn) * 2.6), 1.9), with: .color(Color(red: 1, green: 0.72, blue: 0.8)))
            }
        }
    }

    private func drawHat(in canvas: inout GraphicsContext, on head: CGPoint) {
        guard let hat = look.hat else { return }
        let coral = Color(red: 0.98, green: 0.42, blue: 0.4), sun = Color(red: 1, green: 0.8, blue: 0.3)
        let top = head.y - 13
        func shape(_ points: [(Double, Double)]) -> Path {
            var path = Path()
            path.addLines(points.map { CGPoint(x: head.x + $0.0, y: top + $0.1) })
            path.closeSubpath()
            return path
        }
        switch hat {
        case .party:
            canvas.fill(shape([(-9, 2), (0, -19), (9, 2)]), with: .color(coral))
            line(in: &canvas, from: CGPoint(x: head.x - 5, y: top - 7), to: CGPoint(x: head.x + 7, y: top - 3), color: sun)
            canvas.fill(circle(CGPoint(x: head.x, y: top - 19), 3), with: .color(sun))
        case .crown:
            canvas.fill(shape([(-11, 3), (-12, -9), (-5.5, -3), (0, -12), (5.5, -3), (12, -9), (11, 3)]), with: .color(sun))
            canvas.fill(circle(CGPoint(x: head.x, y: top - 1), 2), with: .color(coral))
        case .cap:
            var dome = Path()
            dome.addArc(center: CGPoint(x: head.x - 1, y: top + 3), radius: 11.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            dome.closeSubpath()
            canvas.fill(dome, with: .color(Color(red: 0.32, green: 0.5, blue: 0.95)))
            canvas.fill(Path(roundedRect: CGRect(x: head.x + 2, y: top + 1, width: 18, height: 4), cornerRadius: 2), with: .color(Color(red: 0.24, green: 0.38, blue: 0.8)))
        case .headband:
            canvas.fill(Path(roundedRect: CGRect(x: head.x - 14.5, y: top + 1.5, width: 29, height: 5), cornerRadius: 2), with: .color(coral))
            line(in: &canvas, from: CGPoint(x: head.x - 14, y: top + 5), to: CGPoint(x: head.x - 21, y: top + 9), color: coral, width: 3)
        case .shades:
            for side in [-1.0, 1.0] {
                canvas.fill(Path(roundedRect: CGRect(x: head.x + 1.5 + side * 6 - 5, y: head.y - 5.5, width: 10, height: 8), cornerRadius: 3), with: .color(Self.ink))
            }
            line(in: &canvas, from: CGPoint(x: head.x - 13, y: head.y - 4), to: CGPoint(x: head.x + 13, y: head.y - 4))
        case .flower:
            for petal in 0..<5 {
                let turn = Double(petal) * 2 * .pi / 5
                canvas.fill(circle(CGPoint(x: head.x - 7 + cos(turn) * 4, y: top + 1 + sin(turn) * 4), 3), with: .color(Color(red: 1, green: 0.68, blue: 0.8)))
            }
            canvas.fill(circle(CGPoint(x: head.x - 7, y: top + 1), 2.4), with: .color(sun))
        }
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
        // Headphones leave no room for a hat, and nobody sleeps in one.
        if mood != .asleep, mood != .dancing || look.hat == .shades { drawHat(in: &canvas, on: head) }
        if mood != .asleep, mood != .dizzy {
            var smile = Path()
            smile.addArc(center: CGPoint(x: head.x + 1.5, y: head.y + 3), radius: 2.6, startAngle: .degrees(25), endAngle: .degrees(155), clockwise: false)
            canvas.stroke(smile, with: .color(Self.ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
    }

    private func drawSign(in canvas: inout GraphicsContext, at time: Double) {
        switch mood {
        case .calling, .asking:
            // Beside a tall hat, not behind it
            let center = CGPoint(x: look.stage != .egg && (look.hat == .party || look.hat == .crown) ? 64 : 101, y: 11)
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

    private func line(in canvas: inout GraphicsContext, from start: CGPoint, to end: CGPoint, color: Color = Self.ink, width: CGFloat = 2) {
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        canvas.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }
}

private extension TurtleLook.Shell {
    var colors: [Color] {
        switch self {
        case .ocean: [Color(red: 0.36, green: 0.80, blue: 0.66), Color(red: 0.09, green: 0.47, blue: 0.43)]
        case .sunset: [Color(red: 1, green: 0.68, blue: 0.42), Color(red: 0.85, green: 0.3, blue: 0.42)]
        case .night: [Color(red: 0.36, green: 0.36, blue: 0.75), Color(red: 0.12, green: 0.12, blue: 0.36)]
        case .gold: [Color(red: 1, green: 0.88, blue: 0.5), Color(red: 0.8, green: 0.56, blue: 0.14)]
        }
    }
}

private struct TurtleLookKey: EnvironmentKey {
    static let defaultValue = TurtleLook()
}

extension EnvironmentValues {
    /// How he looks at the moment, wherever he is drawn
    var turtleLook: TurtleLook {
        get { self[TurtleLookKey.self] }
        set { self[TurtleLookKey.self] = newValue }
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

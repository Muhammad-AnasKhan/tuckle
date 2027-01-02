import AppKit
import SwiftUI
import TuckleCore

/// Turtles on their way home to the notch. How far each has come is how far its work is.
///
/// Work can take an hour, so his steps are drawn once and Core Animation plays them, which costs the app nothing.
final class WalkView: NSView {
    static let turtleWidth: CGFloat = 30
    static let turtleHeight: CGFloat = (turtleWidth * 78 / 112).rounded(.up)
    private static let margin: CGFloat = 8

    private var turtles: [String: (layer: CALayer, seen: Activity)] = [:]
    private var look = TurtleLook()
    private var drawings: [Step: [CGImage]] = [:]

    private struct Step: Hashable {
        var mood: Turtle.Mood
        var rolls: Bool
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func show(_ walkers: [Activity], look: TurtleLook) {
        if look != self.look {
            self.look = look
            drawings = [:]
            for turtle in turtles.values { step(turtle.layer, turtle.seen) }
        }
        for (id, turtle) in turtles where !walkers.contains(where: { $0.id == id }) {
            turtles[id] = nil
            turtle.layer.removeFromSuperlayer()
        }
        for activity in walkers {
            if let seen = turtles[activity.id]?.seen, seen.state == activity.state, seen.progress == activity.progress,
               seen.expected == activity.expected, seen.startedAt == activity.startedAt { continue }
            let layer = turtles[activity.id]?.layer ?? addTurtle()
            let isNew = turtles[activity.id] == nil
            turtles[activity.id] = (layer, activity)
            step(layer, activity)
            move(layer, activity, isNew: isNew)
        }
    }

    private func addTurtle() -> CALayer {
        let new = CALayer()
        new.anchorPoint = .zero
        new.bounds = CGRect(x: 0, y: 0, width: Self.turtleWidth, height: Self.turtleHeight)
        new.contentsGravity = .resizeAspect
        layer?.addSublayer(new)
        return new
    }

    private func step(_ layer: CALayer, _ activity: Activity) {
        let mood = activity.walkingMood
        // He only has a way to go himself when he arrives for the first time.
        let rolls = activity.id == Message.turtleID && mood == .walking
        let images = images(of: Step(mood: mood, rolls: rolls))
        layer.contents = images.first
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let steps = CAKeyframeAnimation(keyPath: "contents")
        steps.values = images
        steps.calculationMode = .discrete
        steps.duration = mood.cycle
        if rolls, let time = activity.expected {
            // One turn for as far as its edge is long, or it would slide.
            steps.duration = time * Turtle.roll * Self.turtleWidth / ((bounds.width - Self.turtleWidth - Self.margin) * 0.97)
        }
        steps.repeatCount = .infinity
        if !rolls { steps.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12) }
        layer.add(steps, forKey: "steps")
    }

    private func move(_ layer: CALayer, _ activity: Activity, isNew: Bool) {
        func x(_ part: Double) -> CGFloat { Self.margin + (bounds.width - Self.turtleWidth - Self.margin) * part }
        let here = layer.presentation()?.position.x ?? layer.position.x
        let now = x(activity.walked(at: Date()))
        var target = now, time = 0.6
        if activity.state == .running, activity.progress == nil, let left = activity.estimatedTimeLeft() {
            (target, time) = (x(0.97), left)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.position = CGPoint(x: target, y: 0)
        CATransaction.commit()
        let walk = CABasicAnimation(keyPath: "position.x")
        walk.fromValue = isNew || time > 0.6 ? now : here
        walk.toValue = target
        walk.duration = time
        // Usually he covers a point or two per second, so there is no need for the screen's full speed.
        if time > 0.6, abs(target - now) / time < 8 { walk.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 12) }
        layer.add(walk, forKey: "walk")
    }

    private func images(of step: Step) -> [CGImage] {
        if let known = drawings[step] { return known }
        let count = step.rolls ? 24 : 10
        let images = (0..<count).compactMap { index -> CGImage? in
            let renderer = ImageRenderer(content: Turtle(mood: step.mood, width: Self.turtleWidth, frozenAt: step.mood.cycle * Double(index) / Double(count), rolls: step.rolls)
                .environment(\.turtleLook, look))
            renderer.scale = 2
            return renderer.cgImage
        }
        drawings[step] = images
        return images
    }
}

private extension Turtle.Mood {
    /// Seconds until he is back where he started
    var cycle: Double {
        switch self {
        case .walking: 2 * .pi / 7
        case .happy: .pi / 5
        default: 2 * .pi / 3
        }
    }
}

extension Activity {
    fileprivate var walkingMood: Turtle.Mood { state == .error ? .dizzy : state == .success ? .happy : .walking }

    /// 0 when it starts, 1 at the notch.
    func walked(at now: Date) -> Double {
        if state == .success { return 1 }
        if let progress { return progress }
        guard let expected, expected > 0 else { return 0 }
        return min(max((finishedAt ?? now).timeIntervalSince(startedAt) / expected, 0), 0.97)
    }
}

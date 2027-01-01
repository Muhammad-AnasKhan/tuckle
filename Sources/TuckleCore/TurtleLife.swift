import Foundation

/// How the turtle looks.
public struct TurtleLook: Codable, Hashable, Sendable {
    public enum Stage: Int, Codable, CaseIterable, Sendable {
        case egg, hatchling, young, grown, elder

        /// Finished jobs it takes to get here
        public var needs: Int { [0, 3, 40, 200, 1000][rawValue] }
        public var name: String { ["Egg", "Hatchling", "Young turtle", "Grown turtle", "Wise old turtle"][rawValue] }
        public var next: Stage? { Stage(rawValue: rawValue + 1) }
    }

    public enum Hat: String, Codable, CaseIterable, Sendable { case party, headband, shades, flower, cap, crown }
    public enum Shell: String, Codable, CaseIterable, Sendable { case ocean, sunset, night, gold }

    public var stage: Stage
    public var hat: Hat?
    public var shell: Shell
    /// 0...1 on the way out of the egg
    public var cracks: Double

    public init(stage: Stage = .grown, hat: Hat? = nil, shell: Shell = .ocean, cracks: Double = 0) {
        (self.stage, self.hat, self.shell, self.cracks) = (stage, hat, shell, cracks)
    }
}

/// The turtle grows with the work he waits for with you. Only numbers are kept, and only on this Mac.
public struct TurtleLife: Codable, Equatable, Sendable {
    public enum Event: Sendable { case finished, passedCI, focused, answered }

    public private(set) var bornAt: Date
    public var name = "Tuckle"
    public private(set) var finished = 0
    public private(set) var passedCI = 0
    public private(set) var focused = 0
    /// Questions and requests answered in the notch
    public private(set) var answered = 0
    /// Days in a row on which something was finished
    public private(set) var streak = 0
    public private(set) var bestStreak = 0
    private var lastDay: Date?
    public private(set) var hat: TurtleLook.Hat?

    private enum CodingKeys: String, CodingKey {
        case bornAt, name, finished, passedCI, focused, streak, bestStreak, lastDay, hat, shell
        case answered = "replied" // its name in the file since version 0.3.0
    }

    public private(set) var shell = TurtleLook.Shell.ocean

    public init(bornAt: Date = Date()) { self.bornAt = bornAt }

    public var stage: TurtleLook.Stage { TurtleLook.Stage.allCases.last { finished >= $0.needs } ?? .egg }

    public var look: TurtleLook {
        TurtleLook(stage: stage, hat: hat, shell: shell, cracks: min(1, Double(finished) / Double(TurtleLook.Stage.hatchling.needs)))
    }

    /// What it takes, and how far along you are
    public func goal(for hat: TurtleLook.Hat) -> (count: Int, of: Int, text: String) {
        switch hat {
        case .party: (finished, 10, "10 finished jobs")
        case .headband: (focused, 5, "5 focus sessions")
        case .shades: (answered, 10, "10 answers from the notch")
        case .flower: (bestStreak, 7, "7 days in a row")
        case .cap: (passedCI, 10, "10 passing CI runs")
        case .crown: (passedCI, 100, "100 passing CI runs")
        }
    }

    public func goal(for shell: TurtleLook.Shell) -> (count: Int, of: Int, text: String) {
        switch shell {
        case .ocean: (0, 0, "")
        case .sunset: (bestStreak, 3, "3 days in a row")
        case .night: (finished, 100, "100 finished jobs")
        case .gold: (finished, 1000, "1000 finished jobs")
        }
    }

    public func has(_ hat: TurtleLook.Hat) -> Bool { let goal = goal(for: hat); return goal.count >= goal.of }
    public func has(_ shell: TurtleLook.Shell) -> Bool { let goal = goal(for: shell); return goal.count >= goal.of }

    /// Ignores what he hasn't earned yet.
    public mutating func wear(hat: TurtleLook.Hat?) { if hat.map(has) ?? true { self.hat = hat } }
    public mutating func wear(shell: TurtleLook.Shell) { if has(shell) { self.shell = shell } }

    /// Returns what there is to celebrate, the most important first.
    public mutating func record(_ event: Event, now: Date = Date(), calendar: Calendar = .current) -> [String] {
        let before = self
        switch event {
        case .finished: finished += 1
        case .passedCI: (finished, passedCI) = (finished + 1, passedCI + 1)
        case .focused: focused += 1
        case .answered: answered += 1
        }
        if event == .finished || event == .passedCI {
            let today = calendar.startOfDay(for: now)
            if lastDay != today {
                let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
                streak = lastDay != nil && lastDay == yesterday ? streak + 1 : 1
                (lastDay, bestStreak) = (today, max(bestStreak, streak))
            }
        }

        var news: [String] = []
        if stage != before.stage {
            news.append(stage == .hatchling ? "\(name) hatched! Say hello." : "\(name) grew up: \(stage.name.lowercased()).")
        }
        // Someone still in the egg can't wear anything, so it is shown once he can.
        for hat in TurtleLook.Hat.allCases where has(hat) && !before.has(hat) {
            self.hat = hat
            news.append("\(name) earned the \(hat.rawValue)\(hat == .party ? " hat" : "").")
        }
        for shell in TurtleLook.Shell.allCases where has(shell) && !before.has(shell) {
            self.shell = shell
            news.append("\(name) earned the \(shell.rawValue) shell.")
        }
        return news
    }

    /// Such as "Hatchling · 12 of 40 to grow"
    public var summary: String {
        guard let next = stage.next else { return "\(stage.name) · \(finished) jobs" }
        return "\(stage.name) · \(finished) of \(next.needs) to \(stage == .egg ? "hatch" : "grow")"
    }

    // MARK: File

    public static func load(from file: URL) -> TurtleLife {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(TurtleLife.self, from: $0) } ?? TurtleLife()
    }

    public func save(to file: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: file, options: .atomic)
    }
}

import Foundation

public struct UsageError: Error, CustomStringConvertible {
    public let description: String
}

public enum CLICommand: Equatable {
    case app, help, ci, version, reply
    case hook(Agent)
    case setup([Agent], install: Bool)
    case shell
    case login(Bool)
    case send(Message)
    case run(title: String?, command: [String])
    case ask(Question, timeout: Int?)

    public static let usage = """
    tuckle: live activities in your Mac's notch

      tuckle app                         start the notch app
      tuckle run [--title T] <command>   run a command and show its status
      tuckle ask <question> [options]    ask with buttons in the notch, and wait for the answer
          --detail TEXT
          --options A,B,C  print the choice; without this, Yes exits with 0 and No with 1
          --timeout SECONDS
      tuckle focus [MINUTES|stop]        start a focus session, 25 minutes by default
      tuckle timer <TIME> [NAME]         count down 10 (minutes), 90s or 1h; "timer stop" stops them all
      tuckle today                       print how long each project was active today
      tuckle turtle                      print how your turtle is doing
      tuckle setup [claude|codex]        set everything up, or connect just one coding agent
      tuckle remove [claude|codex]       undo that
      tuckle shell                       print zsh code that shows long commands by itself
      tuckle ci                          follow the current commit's GitHub Actions runs
      tuckle push [options]              create or update an activity
          --id ID          defaults to "default"
          --title TEXT
          --project NAME   shown first
          --detail TEXT
          --progress 0..1
          --state running|waiting|success|error
          --ttl SECONDS    defaults to 5 for success and 60 for error
          --url URL        opened on click; defaults to the app you ran this from
      tuckle clear [ID]                  remove one activity, or all
      tuckle list                        print activities as JSON
      tuckle hook                        read a hook event from stdin
      tuckle login on|off                start the notch app now and when you log in
      tuckle quit                        stop the notch app
    """

    public static func parse(_ arguments: [String]) throws -> CLICommand {
        let rest = Array(arguments.dropFirst())
        switch arguments.first {
        case nil, "help", "--help", "-h": return .help
        case "--version": return .version
        case "app": return .app
        case "hook": return .hook(try agent(rest) ?? .claude)
        case "setup", "remove":
            let agent = try agent(rest)
            return .setup(agent.map { [$0] } ?? Agent.allCases, install: arguments.first == "setup")
        case "shell": return .shell
        case "ci": return .ci
        case "reply": return .reply
        case "today": return .send(Message(.today))
        case "turtle": return .send(Message(.turtle))
        case "focus": return .send(try parseFocus(rest))
        case "timer": return .send(try parseTimer(rest))
        case "ask": return try parseAsk(rest)
        case "list": return .send(Message(.list))
        case "quit": return .send(Message(.quit))
        case "clear": return .send(Message(.clear, id: rest.first))
        case "login":
            guard rest == ["on"] || rest == ["off"] else { throw UsageError(description: "login needs on or off") }
            return .login(rest == ["on"])
        case "push": return .send(try parsePush(rest))
        case "run": return try parseRun(rest)
        case let other?: throw UsageError(description: "unknown command: \(other)")
        }
    }

    private static func agent(_ arguments: [String]) throws -> Agent? {
        guard let name = arguments.first else { return nil }
        guard arguments.count == 1, let agent = Agent(rawValue: name) else {
            throw UsageError(description: "unknown agent: \(arguments.joined(separator: " "))")
        }
        return agent
    }

    private static func parsePush(_ arguments: [String]) throws -> Message {
        var message = Message(.push)
        var index = 0
        while index < arguments.count {
            let flag = arguments[index]
            guard index + 1 < arguments.count else { throw UsageError(description: "missing value for \(flag)") }
            let value = arguments[index + 1]
            switch flag {
            case "--id": message.id = value
            case "--title": message.title = value
            case "--detail": message.detail = value
            case "--project": message.project = value
            case "--folder":
                message.project = projectName(for: value)
                message.folder = value
            case "--url":
                guard URL(string: value)?.scheme != nil else { throw UsageError(description: "not a URL: \(value)") }
                message.url = value
            case "--progress": message.progress = try number(value, flag)
            case "--pid": message.pid = Int32(exactly: try number(value, flag).rounded())
            case "--since": message.startedAt = Date(timeIntervalSince1970: try number(value, flag))
            case "--ttl": message.ttl = try number(value, flag)
            case "--state":
                guard let state = ActivityState(rawValue: value) else {
                    throw UsageError(description: "unknown state: \(value)")
                }
                message.state = state
            default: throw UsageError(description: "unknown option: \(flag)")
            }
            index += 2
        }
        return message
    }

    private static func parseFocus(_ arguments: [String]) throws -> Message {
        if arguments == ["stop"] { return Message(.clear, id: Message.focusID) }
        var message = Message(.focus)
        let minutes = try arguments.first.map { try number($0, "focus") } ?? 25
        guard arguments.count <= 1, (1...600).contains(minutes) else { throw UsageError(description: "focus needs 1 to 600 minutes, or stop") }
        message.expected = minutes * 60
        return message
    }

    private static func parseTimer(_ arguments: [String]) throws -> Message {
        var message = Message(.timer)
        if arguments == ["stop"] { return message }
        guard let time = arguments.first.flatMap(seconds(in:)) else {
            throw UsageError(description: "timer needs a time up to a day, such as 10, 90s or 1h, or stop")
        }
        message.expected = time
        message.title = arguments.count > 1 ? arguments.dropFirst().joined(separator: " ") : nil
        return message
    }

    private static func parseAsk(_ arguments: [String]) throws -> CLICommand {
        guard let text = arguments.first, !text.isEmpty, !text.hasPrefix("--") else { throw UsageError(description: "ask needs a question") }
        var question = Question(question: text, options: [.init(label: "Yes"), .init(label: "No")])
        var timeout: Int?
        var index = 1
        while index < arguments.count {
            guard index + 1 < arguments.count else { throw UsageError(description: "missing value for \(arguments[index])") }
            let value = arguments[index + 1]
            switch arguments[index] {
            case "--detail": question.detail = value
            case "--timeout":
                let seconds = try number(value, "--timeout")
                guard (1...86_400).contains(seconds) else { throw UsageError(description: "--timeout needs 1 to 86400 seconds") }
                timeout = Int(seconds)
            case "--options":
                let labels = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard (1...6).contains(labels.count), Set(labels).count == labels.count else {
                    throw UsageError(description: "--options needs 1 to 6 different answers")
                }
                question.options = labels.map { .init(label: $0) }
                question.printsAnswer = true
            case let other: throw UsageError(description: "unknown option: \(other)")
            }
            index += 2
        }
        return .ask(question, timeout: timeout)
    }

    private static func parseRun(_ arguments: [String]) throws -> CLICommand {
        var rest = arguments
        var title: String?
        if rest.first == "--title" {
            guard rest.count > 1 else { throw UsageError(description: "missing value for --title") }
            title = rest[1]
            rest.removeFirst(2)
        }
        if rest.first == "--" { rest.removeFirst() }
        guard !rest.isEmpty else { throw UsageError(description: "run needs a command") }
        return .run(title: title, command: rest)
    }

    private static func number(_ value: String, _ flag: String) throws -> Double {
        guard let number = Double(value), number.isFinite else {
            throw UsageError(description: "\(flag) needs a number, got \(value)")
        }
        return number
    }
}

import Foundation

public struct UsageError: Error, CustomStringConvertible {
    public let description: String
}

public enum CLICommand: Equatable {
    case app, help, ci, version
    case hook(Agent)
    case setup([Agent], install: Bool)
    case shell
    case login(Bool)
    case send(Message)
    case run(title: String?, command: [String])

    public static let usage = """
    tuckle: live activities in your Mac's notch

      tuckle app                         start the notch app
      tuckle run [--title T] <command>   run a command and show its status
      tuckle setup [claude|codex]        connect the coding agents on this Mac, or just one
      tuckle remove [claude|codex]       disconnect them again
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
            case "--folder": message.project = projectName(for: value)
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

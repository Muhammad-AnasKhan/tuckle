import Foundation

public struct UsageError: Error, CustomStringConvertible {
    public let description: String
}

public enum CLICommand: Equatable {
    case app, help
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
      tuckle login on|off                start the notch app when you log in
      tuckle quit                        stop the notch app
    """

    public static func parse(_ arguments: [String]) throws -> CLICommand {
        let rest = Array(arguments.dropFirst())
        switch arguments.first {
        case nil, "help", "--help", "-h": return .help
        case "app": return .app
        case "hook": return .hook(try agent(rest) ?? .claude)
        case "setup", "remove":
            let agent = try agent(rest)
            return .setup(agent.map { [$0] } ?? Agent.allCases, install: arguments.first == "setup")
        case "shell": return .shell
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

/// Maps a hook event to an activity, one per session.
public func messageForHook(_ json: Data, from agent: Agent = .claude, agentPID: Int32? = nil, projectFolder: String? = nil) -> Message? {
    struct Event: Decodable {
        let session_id: String
        let hook_event_name: String
        let cwd: String?
        let message: String?
        let notification_type: String?
        let error: String?
        let tool_name: String?
        let prompt: String?
        /// Set when the event comes from a helper the session started.
        let agent_id: String?
        let last_assistant_message: String?
        let background_tasks: [Ignored]?
        struct Ignored: Decodable {}
    }
    guard let event = try? JSONDecoder().decode(Event.self, from: json) else { return nil }
    let toolInput = ((try? JSONSerialization.jsonObject(with: json)) as? [String: Any])?["tool_input"] as? [String: Any] ?? [:]
    let project = (event.cwd ?? projectFolder).map { projectName(for: $0, startedIn: projectFolder) } ?? "session"
    var message = Message(.push, id: "\(agent.rawValue)-\(event.session_id)", title: "\(agent.name) · \(project)", pid: agentPID)
    message.project = project
    switch event.hook_event_name {
    case "UserPromptSubmit":
        message.state = .running
        message.detail = "Working"
        // Prompts that start with a tag were written by a program, not by you.
        message.topic = event.prompt.flatMap { $0.hasPrefix("<") ? nil : summary(of: $0) }
    case "PostToolUse":
        message.state = .running
        message.detail = "Working"
        message.continues = true
    case "PreToolUse":
        // A question or plan is about to be shown to you, so it isn't work.
        guard let tool = event.tool_name, !["AskUserQuestion", "ExitPlanMode"].contains(tool) else { return nil }
        message.state = .running
        message.detail = "Working"
        message.step = Step(tool: tool, input: toolInput)
        message.continues = event.agent_id == nil ? nil : true // helpers can outlive the session's turn
    case "PermissionRequest":
        message.state = .waiting
        guard let tool = event.tool_name else { return nil }
        message.detail = "Wants to use \(tool)"
        // A plan needs proper reading, so it is only announced.
        if tool == "ExitPlanMode" {
            message.detail = "Plan ready to review"
            break
        }
        if tool == "AskUserQuestion" {
            message.detail = "Has a question"
            guard let data = try? JSONSerialization.data(withJSONObject: toolInput["questions"] ?? []),
                  let questions = try? JSONDecoder().decode([Question].self, from: data),
                  !questions.isEmpty, questions.allSatisfy({ !$0.options.isEmpty }) else { break }
            message.command = .ask
            message.tool = tool
            message.request = ""
            message.questions = questions
            break
        }
        let request = describeToolInput(toolInput)
        // Too long to review in the notch, so only point you back to Claude.
        if request.count > 20_000 { break }
        message.command = .ask
        message.tool = tool
        message.folder = event.cwd
        message.request = request
    case "Notification":
        // Others, such as the reminder that Claude is idle, don't mean anything is going on.
        if let type = event.notification_type, !["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"].contains(type) { return nil }
        message.state = .waiting
        message.detail = event.message ?? "Needs your input"
    case "Stop":
        // With work still going in the background, Claude is only pausing.
        if let tasks = event.background_tasks, !tasks.isEmpty {
            message.state = .running
            message.detail = "Working in the background"
            break
        }
        message.state = .success
        message.detail = event.last_assistant_message.flatMap(summary) ?? "Finished"
    case "StopFailure":
        message.state = .error
        message.detail = (event.error ?? "failed").replacingOccurrences(of: "_", with: " ")
    case "Interrupt", "SessionEnd":
        return Message(.clear, id: message.id)
    default: return nil
    }
    return message
}

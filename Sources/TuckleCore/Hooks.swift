import CryptoKit
import Foundation

/// One use of a tool by an agent, so that later events about it can be recognised.
public struct ToolCall: Codable, Equatable, Sendable {
    /// Missing in a permission request, which is why `key` exists.
    public var id: String?
    /// The same for the announcement of a call and the request for permission that follows it.
    public var key: String
    /// The helper that made the call, or nil for the session itself.
    public var agentID: String?
    /// The agent's log, where the result will appear.
    public var log: String?
    /// The text of a shell command.
    public var command: String?
    public var isOver: Bool

    public init(id: String? = nil, key: String = "", agentID: String? = nil, log: String? = nil,
                command: String? = nil, isOver: Bool = false) {
        self.id = id
        self.key = key
        self.agentID = agentID
        self.log = log
        self.command = command
        self.isOver = isOver
    }
}

/// Maps a hook event to an activity, one per session.
public func messageForHook(_ json: Data, from agent: Agent = .claude, agentPID: Int32? = nil,
                           projectFolder: String? = nil) -> Message? {
    // Parsed once and loosely: tool results can be many megabytes, and agents keep adding fields.
    guard let event = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
          let session = event["session_id"] as? String, let name = event["hook_event_name"] as? String else { return nil }
    func text(_ key: String) -> String? { event[key] as? String }
    let tool = text("tool_name")
    let input = event["tool_input"] as? [String: Any] ?? [:]
    let project = (text("cwd") ?? projectFolder).map { projectName(for: $0, startedIn: projectFolder) } ?? "session"

    var message = Message(.push, id: "\(agent.rawValue)-\(session)", title: "\(agent.name) · \(project)", pid: agentPID)
    message.project = project

    switch name {
    case "UserPromptSubmit":
        message.state = .running
        message.detail = "Working"
        // Prompts that start with a tag were written by a program, not by you.
        message.topic = text("prompt").flatMap { $0.hasPrefix("<") ? nil : summary(of: $0) }
    case "PreToolUse":
        guard let tool else { return nil }
        message.call = ToolCall(id: text("tool_use_id"), key: callKey(tool, input, text("agent_id")), agentID: text("agent_id"))
        // A question or plan is about to be shown to you, so it isn't work.
        if ["AskUserQuestion", "ExitPlanMode"].contains(tool) {
            message.continues = true
            break
        }
        message.state = .running
        message.detail = "Working"
        message.step = Step(tool: tool, input: input)
        message.continues = text("agent_id") == nil ? nil : true // helpers can outlive the session's turn
    case "PostToolUse":
        message.state = .running
        message.detail = "Working"
        message.continues = true
        message.call = ToolCall(id: text("tool_use_id"), agentID: text("agent_id"), isOver: true)
    case "PermissionRequest":
        guard let tool else { return nil }
        message.state = .waiting
        message.detail = "Wants to use \(tool)"
        // A plan needs proper reading, so it is only announced.
        if tool == "ExitPlanMode" {
            message.detail = "Plan ready to review"
            break
        }
        if tool == "AskUserQuestion" {
            message.detail = "Has a question"
            guard let data = try? JSONSerialization.data(withJSONObject: input["questions"] ?? []),
                  let questions = try? JSONDecoder().decode([Question].self, from: data),
                  !questions.isEmpty, questions.allSatisfy({ !$0.options.isEmpty }) else { break }
            message.request = ""
            message.questions = questions
        } else {
            let request = describeToolInput(input)
            // Too long to review in the notch, so only point you back to the agent.
            if request.count > 20_000 { break }
            message.request = request
            message.folder = text("cwd")
        }
        message.command = .ask
        message.tool = tool
        message.call = ToolCall(key: callKey(tool, input, text("agent_id")), agentID: text("agent_id"),
                                log: text("transcript_path").map { log(of: text("agent_id"), session: $0) },
                                command: tool == "Bash" ? input["command"] as? String : nil)
    case "Notification":
        // Others, such as the reminder that Claude is idle, don't mean anything is going on.
        let asking = ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input"]
        if let type = text("notification_type"), !asking.contains(type) { return nil }
        message.state = .waiting
        message.detail = text("message") ?? "Needs your input"
    case "Stop":
        // With helpers still at work, Claude is only pausing. A dev server left running doesn't count.
        let tasks = event["background_tasks"] as? [[String: Any]] ?? []
        if tasks.contains(where: { ["subagent", "workflow"].contains($0["type"] as? String) }) {
            message.state = .running
            message.detail = "Working in the background"
            break
        }
        message.state = .success
        message.detail = text("last_assistant_message").flatMap(summary) ?? "Finished"
    case "StopFailure":
        message.state = .error
        message.detail = (text("error") ?? "failed").replacingOccurrences(of: "_", with: " ")
    case "Interrupt", "SessionEnd":
        return Message(.clear, id: message.id)
    default:
        return nil
    }
    return message
}

private func callKey(_ tool: String, _ input: [String: Any], _ agentID: String?) -> String {
    var hash = SHA256()
    hash.update(data: Data("\(tool)\n\(agentID ?? "")\n".utf8))
    hash.update(data: (try? JSONSerialization.data(withJSONObject: input, options: .sortedKeys)) ?? Data())
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

/// Helpers write to a log of their own, in a folder next to the session's.
private func log(of agentID: String?, session: String) -> String {
    guard let agentID else { return session }
    return (session as NSString).deletingPathExtension + "/subagents/agent-\(agentID).jsonl"
}

/// Lets a session that just finished listen for a reply, or nil for one that nobody is sitting at.
/// A script that runs `claude -p` would wait for this hook, so only sessions known to be interactive count.
public func replyMessage(for json: Data, entrypoint: String?, agentPID: Int32?) -> Message? {
    guard ["cli", "claude-desktop"].contains(entrypoint),
          let event = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
          let session = event["session_id"] as? String, event["hook_event_name"] as? String == "Stop" else { return nil }
    return Message(.reply, id: "claude-\(session)", pid: agentPID)
}

/// What Claude reads when you reply from the notch.
public func replyText(_ reply: String) -> String {
    "The user answered your last message through Tuckle, the notch app they use with you. Their message:\n\n\(reply)\n"
}

extension Activity {
    /// A new Claude session that already knows what went wrong, or nil when there is nothing to fix.
    public var fixLink: URL? {
        guard state == .error, let folder, !Agent.allCases.contains(where: { id.hasPrefix($0.rawValue + "-") }) else { return nil }
        let prompt = isCI ? "The GitHub Actions run for the latest commit failed: \(url ?? "see gh run list"). Find out why and fix it."
            : "This command just failed\(detail.map { " with \($0)" } ?? ""):\n\n\(title)\n\nRun it again, find out why it fails, and fix it."
        var link = URLComponents()
        link.scheme = "claude"
        link.host = "code"
        link.path = "/new"
        link.queryItems = [URLQueryItem(name: "folder", value: folder), URLQueryItem(name: "q", value: prompt)]
        // A plus would be read as a space.
        link.percentEncodedQuery = link.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return link.url
    }
}

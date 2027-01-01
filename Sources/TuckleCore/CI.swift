import Foundation

/// A GitHub Actions run, as listed by `gh run list --json`.
public struct CIRun: Codable, Equatable, Sendable {
    public var status: String
    public var conclusion: String?
    public var url: String
    public var workflowName: String

    public static let fields = "status,conclusion,url,workflowName"

    var isDone: Bool { status == "completed" }
    var failed: Bool { isDone && !["success", "skipped", "neutral", "cancelled"].contains(conclusion ?? "") }
}

extension Activity {
    public var isCI: Bool { id.hasPrefix("ci-") }
    /// Goes on by itself, so it never takes the place of something you started.
    public var isBackground: Bool { isCI || isDownload || isTimer || id == Message.focusID || id == Message.turtleID }
}

/// Where a commit stands across all of its runs, or nil when it has none.
public func ciMessage(for runs: [CIRun], commit: String, project: String) -> Message? {
    guard let first = runs.first else { return nil }
    var message = Message(.push, id: "ci-\(commit.prefix(12))", title: "CI", project: project)
    // With several runs, the commit's own page lists them all.
    message.url = runs.count == 1 ? first.url : first.url.components(separatedBy: "/actions/")[0] + "/commit/\(commit)/checks"
    let failures = runs.filter(\.failed)
    if let failure = failures.first {
        // No need to wait for the others: there is something to fix.
        message.state = .error
        message.detail = failures.count == 1 ? "\(failure.workflowName) failed" : "\(failures.count) workflows failed"
        message.url = failures.count == 1 ? failure.url : message.url
    } else if runs.allSatisfy(\.isDone) {
        guard runs.contains(where: { $0.conclusion != "cancelled" }) else { return Message(.clear, id: message.id) }
        message.state = .success
        message.detail = "Passed"
    } else {
        message.state = .running
        message.detail = runs.count == 1 ? first.workflowName : "\(runs.filter(\.isDone).count) of \(runs.count) done"
    }
    return message
}

/// Whether a shell command pushes to Git, also as part of a longer line.
public func pushesToGit(_ command: String) -> Bool {
    command.range(of: #"(^|[;&|(\n]\s*)git( -[cC] \S+)* push\b(?!.*(--dry-run|--delete| -n\b))"#, options: .regularExpression) != nil
}

/// The folder to follow CI in when a hook event says an agent just pushed.
public func folderPushed(by json: Data) -> String? {
    // Most events are about something else, and parsing a large one takes time.
    guard json.range(of: Data("push".utf8)) != nil,
          let event = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
          event["hook_event_name"] as? String == "PostToolUse", event["tool_name"] as? String == "Bash",
          let command = (event["tool_input"] as? [String: Any])?["command"] as? String, pushesToGit(command) else { return nil }
    return event["cwd"] as? String
}

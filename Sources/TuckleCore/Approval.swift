import Foundation

/// Something Claude Code is waiting on that can be answered from the notch.
public struct Approval: Identifiable, Equatable, Sendable {
    /// How long a request stays in the notch, in seconds. After that it can still be answered in the agent itself.
    public static let timeLimit = 4 * 3600

    public let id = UUID()
    public var activityID: String
    public var title: String
    public var tool: String
    public var project: String?
    public var folder: String?
    public var request: String
    /// Empty for a permission request.
    public var questions: [Question]
    public var call: ToolCall?

    public init?(_ message: Message) {
        guard message.command == .ask, let id = message.id, let tool = message.tool, let request = message.request
        else { return nil }
        activityID = id
        title = message.title ?? id
        self.tool = tool
        folder = message.folder
        project = message.project
        self.request = request
        questions = message.questions ?? []
        call = message.call
    }

    /// The same for questions. Claude Code wants the original input back with the answers added.
    public static func hookOutput(answers: [String: String], to hookInput: Data) -> String? {
        guard let event = try? JSONSerialization.jsonObject(with: hookInput) as? [String: Any],
              var input = event["tool_input"] as? [String: Any] else { return nil }
        input["answers"] = answers
        let output = ["hookSpecificOutput": ["hookEventName": "PermissionRequest",
                                             "decision": ["behavior": "allow", "updatedInput": input]] as [String: Any]]
        return (try? JSONSerialization.data(withJSONObject: output)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// What the hook prints for Claude Code. Never includes a rule that would allow later requests.
    public static func hookOutput(allow: Bool) -> String {
        let decision = allow
            ? #"{"behavior":"allow"}"#
            : #"{"behavior":"deny","message":"The user denied this from Tuckle."}"#
        return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":\#(decision)}}"#
    }
}

/// Every field of a tool call as text, command first. Nothing is left out or shortened.
func describeToolInput(_ input: [String: Any]) -> String {
    func text(_ value: Any) -> String {
        if let string = value as? String { return string }
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .prettyPrinted])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
    }
    var parts: [String] = []
    if let command = input["command"] { parts.append(text(command)) }
    for key in input.keys.sorted() where key != "command" {
        let value = text(input[key]!)
        parts.append(value.contains("\n") ? "\(key):\n\(value)" : "\(key): \(value)")
    }
    return showingHiddenCharacters(parts.joined(separator: "\n"))
}

/// Spells out characters that are invisible or can reorder text, so what you read is what runs.
func showingHiddenCharacters(_ text: String) -> String {
    var result = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
        switch scalar.properties.generalCategory {
        case _ where scalar == "\n" || scalar == " ":
            result.append(scalar)
        case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator, .privateUse, .unassigned:
            result.append(contentsOf: (scalar == "\t" ? "    " : "⟨U+\(String(scalar.value, radix: 16, uppercase: true))⟩").unicodeScalars)
        default:
            result.append(scalar)
        }
    }
    return String(result)
}

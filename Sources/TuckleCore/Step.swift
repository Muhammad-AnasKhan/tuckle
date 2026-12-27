import Foundation

/// One thing Claude is doing, such as reading a file or running a command.
public struct Step: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case read, edit, run, search, web, agent, other }

    public var kind: Kind
    public var text: String
    public var change: Change?

    public init(kind: Kind, text: String, change: Change? = nil) {
        self.kind = kind
        self.text = text
        self.change = change
    }

    init(tool: String, input: [String: Any]) {
        func value(_ key: String) -> String? {
            (input[key] as? String)?.split(whereSeparator: \.isNewline).first.map(String.init)
        }
        func file(_ key: String = "file_path") -> String? { value(key).map { ($0 as NSString).lastPathComponent } }

        switch tool {
        case "Read":
            self.init(kind: .read, text: file() ?? "a file")
        case "Edit":
            self.init(kind: .edit, text: file() ?? "a file", change: Change(
                from: input["old_string"] as? String ?? "", to: input["new_string"] as? String ?? ""))
        case "Write":
            self.init(kind: .edit, text: file() ?? "a file", change: Change(from: "", to: input["content"] as? String ?? ""))
        case "apply_patch":
            self.init(patch: input["command"] as? String ?? "")
        case "NotebookEdit":
            self.init(kind: .edit, text: file("notebook_path") ?? "a notebook")
        case "Bash":
            self.init(kind: .run, text: value("description") ?? value("command") ?? "a command")
        case "Grep", "Glob":
            self.init(kind: .search, text: value("pattern") ?? "files")
        case "WebSearch":
            self.init(kind: .web, text: value("query") ?? "the web")
        case "WebFetch":
            self.init(kind: .web, text: value("url").flatMap { URL(string: $0)?.host() } ?? "a page")
        case "Task", "Agent":
            self.init(kind: .agent, text: value("description") ?? "a helper")
        default:
            // MCP tools are named mcp__server__tool.
            self.init(kind: .other, text: tool.components(separatedBy: "__").last?.replacingOccurrences(of: "_", with: " ") ?? tool)
        }
    }
}

extension Step {
    /// Codex edits files with a patch: "*** Update File: path", then lines that start with + or -.
    init(patch: String) {
        let lines = patch.components(separatedBy: "\n")
        let files = lines.compactMap { line in
            ["*** Update File: ", "*** Add File: ", "*** Delete File: "].first(where: line.hasPrefix).map { line.dropFirst($0.count) }
        }
        let name = files.first.map { ($0 as NSString).lastPathComponent } ?? "files"
        self.init(kind: .edit, text: files.count > 1 ? "\(name) and \(files.count - 1) more" : name, change: Change(
            from: lines.filter { $0.hasPrefix("-") }.map { String($0.dropFirst()) }.joined(separator: "\n"),
            to: lines.filter { $0.hasPrefix("+") }.map { String($0.dropFirst()) }.joined(separator: "\n")))
    }
}

/// The changed part of an edit, for a glance and not a review.
public struct Change: Codable, Equatable, Sendable {
    public struct Line: Codable, Equatable, Sendable {
        public var added: Bool
        public var text: String
    }

    public static let maxLines = 6

    public var added: Int
    public var removed: Int
    public var lines: [Line]

    init(from old: String, to new: String) {
        let before = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let after = new.isEmpty ? [] : new.components(separatedBy: "\n")
        // Comparing huge inputs line by line would hold Claude up, so those only get counted.
        guard before.count + after.count <= 2000 else {
            (added, removed, lines) = (after.count, before.count, [])
            return
        }
        var removals: [Line] = [], insertions: [Line] = []
        for change in after.difference(from: before) {
            switch change {
            case let .remove(_, text, _): removals.append(Line(added: false, text: text))
            case let .insert(_, text, _): insertions.append(Line(added: true, text: text))
            }
        }
        // CollectionDifference lists removals from the end backwards.
        removals.reverse()
        (added, removed) = (insertions.count, removals.count)
        let half = Self.maxLines / 2
        let shownRemovals = removals.prefix(max(half, Self.maxLines - insertions.count))
        lines = (shownRemovals + insertions.prefix(Self.maxLines - shownRemovals.count)).map {
            Line(added: $0.added, text: String(showingHiddenCharacters($0.text).prefix(200)))
        }
    }
}

/// A multiple-choice question from Claude.
public struct Question: Codable, Equatable, Sendable {
    public struct Option: Codable, Equatable, Sendable {
        public var label: String
        public var description: String?
    }

    public var question: String
    public var options: [Option]
    public var multiSelect: Bool?
}

/// The first sentence or so of Claude's reply, without Markdown marks.
func summary(of reply: String) -> String? {
    let line = reply.split(whereSeparator: \.isNewline).map { line in
        line.replacingOccurrences(of: #"[*`]|^\s*(#+|[-•>]|\d+\.)\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }.first { !$0.isEmpty }
    return line.map { String($0.prefix(200)) }
}

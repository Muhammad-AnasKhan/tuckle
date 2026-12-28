import Foundation

/// The coding agents Tuckle can listen to. Codex uses the same hook format as Claude Code.
public enum Agent: String, CaseIterable, Sendable {
    case claude, codex

    public var name: String { self == .claude ? "Claude" : "Codex" }

    /// The file that lists the agent's hooks, relative to the home folder.
    public var hooksFile: String { self == .claude ? ".claude/settings.json" : ".codex/hooks.json" }

    var events: [String] {
        let shared = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest", "Stop", "Interrupt", "SessionEnd"]
        return self == .claude ? shared + ["Notification", "StopFailure"] : shared
    }
}

public enum HookSetup {
    /// Adds Tuckle's hooks to an agent's settings, or takes them out. Everything else is left as it is.
    public static func update(_ settings: [String: Any], for agent: Agent, executable: String, install: Bool) -> [String: Any] {
        var settings = settings
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for (event, value) in hooks {
            guard let groups = value as? [[String: Any]] else { continue }
            let kept = groups.compactMap { group -> [String: Any]? in
                guard let handlers = group["hooks"] as? [[String: Any]] else { return group }
                let others = handlers.filter { !isOurs($0) }
                if others.count == handlers.count { return group }
                return others.isEmpty ? nil : group.merging(["hooks": others]) { $1 }
            }
            hooks[event] = kept.isEmpty ? nil : kept
        }
        if install {
            let program = "'\(executable.replacingOccurrences(of: "'", with: "'\\''"))'"
            let command = program + " hook" + (agent == .claude ? "" : " \(agent.rawValue)")
            for event in agent.events {
                // A request waits for you. Everything else is over in milliseconds.
                let timeout = event == "PermissionRequest" ? Approval.timeLimit + 60 : event == "Interrupt" ? 3 : 5
                let group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": timeout]]]
                hooks[event] = (hooks[event] as? [Any] ?? []) + [group]
            }
        }
        if install, agent == .claude {
            // Runs in the background after a turn, and wakes the session when you reply.
            let handler: [String: Any] = ["type": "command", "command": "'\(executable.replacingOccurrences(of: "'", with: "'\\''"))' reply",
                                          "asyncRewake": true, "timeout": Approval.timeLimit + 60]
            hooks["Stop"] = (hooks["Stop"] as? [Any] ?? []) + [["hooks": [handler]]]
        }
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        return settings
    }

    private static func isOurs(_ handler: [String: Any]) -> Bool {
        (handler["command"] as? String)?.range(of: #"(^|/)tuckle'? (hook( \w+)?|reply)$"#, options: .regularExpression) != nil
    }

    /// Rewrites the agent's file, keeping a copy of the original next to it. Returns false if nothing had to change.
    public static func run(for agent: Agent, executable: String, install: Bool,
                           home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> Bool {
        // The file may be a link into a dotfiles repository, which has to stay a link.
        let file = home.appendingPathComponent(agent.hooksFile).resolvingSymlinksInPath()
        let original = try? Data(contentsOf: file)
        var settings: [String: Any] = [:]
        if let original, !original.isEmpty {
            guard let parsed = try? JSONSerialization.jsonObject(with: original) as? [String: Any] else {
                throw UsageError(description: "\(file.path) isn't valid JSON, so it was left alone")
            }
            settings = parsed
        }
        let updated = update(settings, for: agent, executable: executable, install: install)
        if NSDictionary(dictionary: updated).isEqual(to: settings) { return false }

        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        if let original {
            try original.write(to: file.appendingPathExtension("before-tuckle"), options: .atomic)
        } else {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try JSONSerialization.data(withJSONObject: updated, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: file, options: .atomic)
        let permissions = attributes?[.posixPermissions] ?? 0o600
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path)
        try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path + ".before-tuckle")
        return true
    }
}

/// Shows any zsh command that takes a while, without having to write `tuckle run` in front of it.
public func shellIntegration(executable: String) -> String {
    #"""
    # Tuckle: show commands that take longer than TUCKLE_AFTER seconds.
    # Add to ~/.zshrc:  eval "$(tuckle shell)"
    : ${TUCKLE_AFTER:=10}
    # Programs you sit in, and servers that never finish. Set TUCKLE_IGNORE before this line to use your own.
    : ${TUCKLE_IGNORE:='^(sudo )?(vim?|nvim|nano|emacs|less|more|man|top|htop|btop|ssh|mosh|tmux|screen|fzf|lazygit|k9s|claude|codex|tuckle|python3?|node|irb|psql|mysql|sqlite3|redis-cli|watch|tail)( |$)|(^| )(dev|start|serve|server|watch|preview|logs?)( |$)|--watch'}
    zmodload zsh/datetime zsh/zselect
    autoload -Uz add-zsh-hook

    _tuckle_preexec() {
      unset _tuckle_started
      _tuckle_pushed=0
      [[ $1 =~ '(^|[;&|] *)git push( |$)' && $1 != *--dry-run* ]] && _tuckle_pushed=1
      [[ $1 =~ $TUCKLE_IGNORE ]] && return
      _tuckle_command=${${1%%$'\n'*}[1,120]} _tuckle_started=$EPOCHREALTIME
      # Waits quietly, and is stopped by the next prompt if the command was quick.
      ( zselect -t $(( TUCKLE_AFTER * 100 )); exec TUCKLE_BIN push --id "shell-$$" --title "$_tuckle_command" --folder "$PWD" --state running --pid $$ --since ${_tuckle_started%.*} ) &>/dev/null </dev/null &!
      _tuckle_waiting=$!
    }

    _tuckle_precmd() {
      local code=$?
      [[ -n $_tuckle_started ]] || return
      kill $_tuckle_waiting 2>/dev/null
      if (( EPOCHREALTIME - _tuckle_started >= TUCKLE_AFTER )); then
        # Ctrl-C and Ctrl-Z are your own doing, so there is nothing to tell you.
        if (( code == 130 || code == 146 || code == 148 )); then
          TUCKLE_BIN clear "shell-$$"
        elif (( code == 0 )); then
          TUCKLE_BIN push --id "shell-$$" --title "$_tuckle_command" --folder "$PWD" --state success --since ${_tuckle_started%.*}
        else
          TUCKLE_BIN push --id "shell-$$" --title "$_tuckle_command" --folder "$PWD" --detail "exit $code" --state error --since ${_tuckle_started%.*}
        fi &>/dev/null
      fi
      (( code == 0 && _tuckle_pushed )) && ( TUCKLE_BIN ci &>/dev/null </dev/null &! )
      unset _tuckle_started
    }

    add-zsh-hook preexec _tuckle_preexec
    # First, so that it sees the command's own exit code.
    precmd_functions=(_tuckle_precmd ${precmd_functions:#_tuckle_precmd})
    """#.replacingOccurrences(of: "TUCKLE_BIN", with: "'\(executable)'")
}

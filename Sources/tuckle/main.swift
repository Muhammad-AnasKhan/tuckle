import AppKit
import TuckleCore

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("tuckle: \(message)\n".utf8))
    exit(code)
}

/// The nearest parent process with this name, so a session that dies is noticed.
func ancestor(named name: String) -> Int32? {
    var pid = getppid()
    while pid > 1 {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        proc_pidpath(pid, &path, UInt32(path.count))
        if String(cString: path).split(separator: "/").suffix(1).first?.hasPrefix(name) == true { return pid }
        pid = Int32(info.pbi_ppid)
    }
    return nil
}

/// Asks in the terminal. Return means yes, and without a terminal the answer is no.
func agrees(_ question: String) -> Bool {
    guard isatty(STDIN_FILENO) != 0 else {
        print("\(question) Run `tuckle setup` in a terminal to choose.")
        return false
    }
    print(question, "[Y/n] ", terminator: "")
    guard let answer = readLine()?.lowercased() else { return false }
    return ["", "y", "yes"].contains(answer)
}

/// Asks in the notch. Anything but a clear answer exits with 2, so that `tuckle ask … && deploy` never goes ahead by accident.
func ask(_ question: Question, timeout: Int?) -> Int32 {
    var message = Message(.ask, id: "\(Message.questionPrefix)\(getpid())", title: question.question, detail: question.question, state: .waiting,
                          pid: getpid(), project: projectName(for: FileManager.default.currentDirectoryPath))
    message.setOrigin()
    message.tool = "ask"
    message.request = ""
    message.questions = [question]
    if isatty(STDERR_FILENO) != 0 { FileHandle.standardError.write(Data("Waiting for your answer in the notch…\n".utf8)) }
    let reply: Reply
    do {
        reply = try TuckleSocket.send(message, timeout: timeout ?? Approval.timeLimit + 30)
    } catch {
        fail("no answer (\(error))", code: 2)
    }
    guard let answer = reply.answers?[question.question] else { fail("no answer", code: 2) }
    if question.printsAnswer == true {
        print(answer)
        return 0
    }
    return answer == question.options.first?.label ? 0 : 1
}

do {
    switch try CLICommand.parse(Array(CommandLine.arguments.dropFirst())) {
    case .help:
        print(CLICommand.usage)
    case .version:
        print(version)
    case .app:
        if (try? TuckleSocket.send(Message(.list))) != nil {
            print("Tuckle is already running.") // not an error, or launchd would keep trying
            exit(0)
        }
        try MainActor.assumeIsolated { try NotchApp.start() }
    case let .hook(agent):
        // Hooks must never block or fail a session, so errors are ignored.
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if var message = messageForHook(input, from: agent, agentPID: ProcessInfo.processInfo.environment["CLAUDE_PID"].flatMap(Int32.init) ?? ancestor(named: agent.rawValue),
                                           projectFolder: ProcessInfo.processInfo.environment["CLAUDE_PROJECT_DIR"]) {
            message.setOrigin()
            if let folder = folderPushed(by: input) { followCIInBackground(in: folder) }
            // Only an explicit click produces output. Anything else leaves it to Claude's own prompt,
            // which stays usable the whole time.
            let reply = try? TuckleSocket.send(message, timeout: message.command == .ask ? Approval.timeLimit + 30 : 1)
            if let allow = reply?.allow { print(Approval.hookOutput(allow: allow)) }
            if let answers = reply?.answers, let output = Approval.hookOutput(answers: answers, to: input) { print(output) }
        }
    case let .setup(agents, install):
        guard let executable = Bundle.main.executableURL.map(lastingPath) else { fail("can't find itself") }
        for agent in agents {
            let folder = NSHomeDirectory() + "/" + (agent.hooksFile as NSString).deletingLastPathComponent
            guard FileManager.default.fileExists(atPath: folder) else {
                print("\(agent.name): not on this Mac, skipped")
                continue
            }
            let changed = try HookSetup.run(for: agent, executable: executable, install: install)
            print("\(agent.name): " + (install ? (changed ? "connected" : "already connected") : (changed ? "disconnected" : "wasn't connected")))
            if install, changed, agent == .codex { print("  Codex asks you to trust new hooks: run /hooks in Codex and approve Tuckle's.") }
        }
        // Everything beyond one agent
        guard agents.count > 1 else { break }
        let home = ProcessInfo.processInfo.environment["ZDOTDIR"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
        if !install {
            if try ShellSetup.remove(home: home) { print("Terminal: disconnected") }
        } else {
            if ShellSetup.isOn(home: home) {
                print("Terminal: already connected")
            } else if agrees("Terminal: show commands that take long? This adds a line to ~/.zshrc.") {
                try ShellSetup.add(executable: executable, home: home)
                print("  Connected in every new terminal tab.")
            }
            if !LoginItem.isOn, agrees("Start Tuckle now, and whenever you log in?") {
                try LoginItem.set(true)
                LoginItem.start()
            }
            print("\nDownloads and music show up by themselves. The menu bar icon has the rest, such as your next event.")
        }
    case .ci:
        followCI()
    case .reply:
        break // settings from version 0.3.0 still call this
    case .shell:
        print(shellIntegration(executable: Bundle.main.executableURL.map(lastingPath) ?? "tuckle"))
    case let .run(title, command):
        exit(runCommand(title: title, command: command))
    case let .login(on):
        try LoginItem.set(on)
        if on { LoginItem.start() }
        print(on ? "Tuckle is running, and will start when you log in." : "Tuckle will no longer start when you log in.")
    case let .ask(question, timeout):
        exit(ask(question, timeout: timeout))
    case var .send(message):
        message.setOrigin()
        let reply: Reply
        do {
            reply = try TuckleSocket.send(message)
        } catch {
            fail("can't reach the app (\(error)). Start it with: tuckle app")
        }
        if let error = reply.error { fail(error) }
        if let text = reply.text { print(text) }
        if let activities = reply.activities {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            print(String(decoding: try encoder.encode(activities), as: UTF8.self))
        }
    }
} catch let error as UsageError {
    fail("\(error)\n\n\(CLICommand.usage)", code: 64)
} catch {
    fail("\(error)")
}

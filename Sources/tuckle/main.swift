import AppKit
import TuckleCore

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("tuckle: \(message)\n".utf8))
    exit(code)
}

do {
    switch try CLICommand.parse(Array(CommandLine.arguments.dropFirst())) {
    case .help:
        print(CLICommand.usage)
    case .app:
        try MainActor.assumeIsolated { try NotchApp.start() }
    case .hook:
        // Hooks must never block or fail a Claude session, so errors are ignored.
        let input = FileHandle.standardInput.readDataToEndOfFile()
        if var message = messageForClaudeHook(input,
                                                 claudePID: ProcessInfo.processInfo.environment["CLAUDE_PID"].flatMap(Int32.init)) {
            message.setOrigin()
            // Only an explicit click produces output. Anything else leaves it to Claude's own prompt,
            // which stays usable the whole time.
            let reply = try? TuckleSocket.send(message, timeout: message.command == .ask ? 600 : 1)
            if let allow = reply?.allow { print(Approval.hookOutput(allow: allow)) }
            if let answers = reply?.answers, let output = Approval.hookOutput(answers: answers, to: input) { print(output) }
        }
    case let .run(title, command):
        exit(runCommand(title: title, command: command))
    case let .login(on):
        try LoginItem.set(on)
        print(on ? "Tuckle will start when you log in." : "Tuckle will no longer start when you log in.")
    case var .send(message):
        message.setOrigin()
        let reply: Reply
        do {
            reply = try TuckleSocket.send(message)
        } catch {
            fail("can't reach the app (\(error)). Start it with: tuckle app")
        }
        if let error = reply.error { fail(error) }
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

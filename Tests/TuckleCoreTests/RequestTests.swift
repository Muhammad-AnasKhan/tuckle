import XCTest
@testable import TuckleCore

/// Requests must go away once they are answered anywhere, and never before that.
final class RequestTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1000)

    private func event(_ name: String, session: String = "s", _ rest: String = "") -> Message {
        let json = #"{"session_id":"\#(session)","cwd":"/x/shop","hook_event_name":"\#(name)"\#(rest.isEmpty ? "" : "," + rest)}"#
        return messageForHook(Data(json.utf8))!
    }

    private func bash(_ command: String, id: String? = nil, agent: String? = nil) -> String {
        #""tool_name":"Bash","tool_input":{"command":"\#(command)"}"#
            + (id.map { #","tool_use_id":"\#($0)""# } ?? "") + (agent.map { #","agent_id":"\#($0)""# } ?? "")
    }

    // MARK: Board

    func testOnlyTheSameCallAnswersARequest() throws {
        var board = Board()
        _ = board.push(event("UserPromptSubmit"), now: start)
        _ = board.push(event("PreToolUse", bash("deploy", id: "A")), now: start)
        let request = try XCTUnwrap(board.ask(event("PermissionRequest", bash("deploy")), now: start))
        XCTAssertEqual(request.call?.id, "A")

        // Another tool of the same turn runs, and you send a message meanwhile.
        _ = board.push(event("PreToolUse", #""tool_name":"Glob","tool_input":{},"tool_use_id":"B""#), now: start + 1)
        _ = board.push(event("PostToolUse", #""tool_name":"Glob","tool_use_id":"B""#), now: start + 1)
        _ = board.push(event("UserPromptSubmit", #""prompt":"hello""#), now: start + 1)
        XCTAssertEqual(board.approvals.map(\.id), [request.id])
        XCTAssertEqual(board.activities[0].state, .waiting)
        XCTAssertEqual(board.activities[0].detail, "Wants to use Bash")

        _ = board.push(event("PostToolUse", #""tool_name":"Bash","tool_use_id":"A""#), now: start + 2)
        XCTAssertTrue(board.approvals.isEmpty)
        XCTAssertEqual(board.activities[0].state, .running)
    }

    func testIdenticalCallsAreToldApart() throws {
        var board = Board()
        for id in ["A", "B"] { _ = board.push(event("PreToolUse", bash("deploy", id: id)), now: start) }
        let first = try XCTUnwrap(board.ask(event("PermissionRequest", bash("deploy")), now: start))
        let second = try XCTUnwrap(board.ask(event("PermissionRequest", bash("deploy")), now: start))
        XCTAssertEqual(Set([first.call?.id, second.call?.id]), ["A", "B"])
        _ = board.push(event("PostToolUse", #""tool_use_id":"A","tool_name":"Bash""#), now: start + 1)
        XCTAssertEqual(board.approvals.count, 1)
        XCTAssertEqual(board.activities[0].state, .waiting)
    }

    func testAnswerThatOvertakesItsQuestion() {
        var board = Board()
        _ = board.push(event("PreToolUse", bash("ls", id: "A")), now: start)
        XCTAssertFalse(board.isAnswered(event("PermissionRequest", bash("ls"))))
        _ = board.push(event("PostToolUse", #""tool_use_id":"A","tool_name":"Bash""#), now: start)
        XCTAssertTrue(board.isAnswered(event("PermissionRequest", bash("ls"))))
        XCTAssertFalse(board.isAnswered(event("PermissionRequest", bash("other"))))
    }

    func testEndOfTurnKeepsRequestsOfHelpers() throws {
        var board = Board()
        _ = board.push(event("UserPromptSubmit"), now: start)
        _ = board.ask(event("PermissionRequest", bash("mine")), now: start)
        let helpers = try XCTUnwrap(board.ask(event("PermissionRequest", bash("theirs", agent: "h")), now: start))
        _ = board.push(event("Stop"), now: start + 1)
        XCTAssertEqual(board.approvals.map(\.id), [helpers.id])
        XCTAssertEqual(board.activities[0].state, .waiting)
        board.end(helpers.id, now: start + 2)
        XCTAssertEqual(board.activities[0].state, .running)
        XCTAssertFalse(board.activities.isEmpty)
    }

    func testRequestsLeaveWithTheirSession() {
        for ending in ["interrupt", "death"] {
            var board = Board()
            var request = event("PermissionRequest", bash("deploy"))
            request.pid = 1
            XCTAssertNotNil(board.ask(request, now: start))
            if ending == "death" { board.prune(now: start, isAlive: { _ in false }) } else { board.clear(id: event("Interrupt").id) }
            XCTAssertTrue(board.approvals.isEmpty, ending)
            XCTAssertNil(board.current, ending)
        }
    }

    func testTimeLimitLeavesTheAgentWaiting() throws {
        var board = Board()
        let request = try XCTUnwrap(board.ask(event("PermissionRequest", bash("deploy")), now: start))
        board.end(request.id, stillWaiting: true, now: start + 1)
        XCTAssertTrue(board.approvals.isEmpty)
        XCTAssertEqual(board.activities[0].state, .waiting)
    }

    // MARK: What the closed notch names

    func testBusySessionsDontTakeTurnsConstantly() {
        var board = Board(), names: [String] = []
        for tick in 0..<200 { // 20 seconds of two sessions that both do something every 0.2 seconds
            let session = tick.isMultiple(of: 2) ? "a" : "b"
            _ = board.push(event("PreToolUse", session: session, #""tool_name":"Read","tool_input":{}"#), now: start + Double(tick) / 10)
            if names.last != board.current?.id { names.append(board.current!.id) }
        }
        XCTAssertLessThanOrEqual(names.count, 4)

        board.isHeld = true // you are pointing at it
        let held = board.current?.id
        for tick in 200..<400 {
            _ = board.push(event("PreToolUse", session: tick.isMultiple(of: 2) ? "a" : "b", #""tool_name":"Read","tool_input":{}"#), now: start + Double(tick) / 10)
            XCTAssertEqual(board.current?.id, held)
        }
        // Someone who needs you comes first, even then.
        _ = board.ask(event("PermissionRequest", session: "c", bash("deploy")), now: start + 41)
        XCTAssertEqual(board.current?.id, "claude-c")
    }

    private func activity(_ id: String, _ project: String, _ state: ActivityState = .running) -> Message {
        Message(.push, id: id, title: id, state: state, project: project)
    }

    func testProjectsKeepTheirPlace() {
        var board = Board()
        board.isHeld = true
        for (offset, id) in ["a", "b", "c", "d"].enumerated() { _ = board.push(activity(id, id), now: start + Double(offset)) }
        for (offset, id) in ["d", "b", "c", "b", "d"].enumerated() {
            _ = board.push(activity(id, id), now: start + 10 + Double(offset))
            XCTAssertEqual(board.projects.map(\.id), ["a", "b", "c", "d"])
        }
        _ = board.push(activity("d", "d", .error), now: start + 20)
        XCTAssertEqual(board.projects.map(\.id), ["a", "d", "b", "c"], "but what went wrong comes first")
    }

    func testCIBelongsToItsProject() {
        var board = Board()
        _ = board.push(activity("ci-1", "shop"), now: start)
        XCTAssertEqual(board.current?.id, "ci-1", "alone, it leads")
        _ = board.push(activity("claude-1", "shop"), now: start + 1)
        XCTAssertEqual(board.current?.id, "claude-1", "your own work takes over at once")
        _ = board.push(activity("ci-2", "web"), now: start + 11)
        for second in 12..<40 { _ = board.push(activity("ci-1", "shop"), now: start + Double(second)) }
        XCTAssertEqual(board.current?.id, "claude-1", "it doesn't take the place of your own work")
        XCTAssertEqual(board.projects.map(\.id), ["shop", "web"])
        XCTAssertEqual(board.projects[0].lead.id, "claude-1")
        XCTAssertEqual(board.projects[0].rest.map(\.id), ["ci-1"])
    }

    func testScriptQuestionLeavesNothingBehind() throws {
        var board = Board()
        var message = Message(.ask, id: "ask-1", title: "Deploy?", state: .waiting, project: "shop")
        message.tool = "ask"
        message.request = ""
        message.questions = [Question(question: "Deploy?", options: [.init(label: "Yes")])]
        let request = try XCTUnwrap(board.ask(message, now: start))
        XCTAssertEqual(board.current?.state, .waiting)
        board.end(request.id, now: start + 1)
        XCTAssertTrue(board.activities.isEmpty)
    }

    func testResultIsShownBeforeMovingOn() {
        var board = Board()
        _ = board.push(event("UserPromptSubmit", session: "a"), now: start)
        _ = board.push(event("UserPromptSubmit", session: "b"), now: start + 1)
        XCTAssertEqual(board.current?.id, "claude-a")
        _ = board.push(event("Stop", session: "a"), now: start + 10)
        XCTAssertEqual(board.current?.state, .success)
        board.prune(now: start + 11, isAlive: { _ in true })
        XCTAssertEqual(board.current?.id, "claude-a")
        board.prune(now: start + 13, isAlive: { _ in true })
        XCTAssertEqual(board.current?.id, "claude-b")
    }

    // MARK: Signs that a request was answered elsewhere

    private func approval(_ call: ToolCall) -> Approval {
        var message = Message(.ask, id: "claude-s")
        message.tool = "Bash"
        message.request = "x"
        message.call = call
        return Approval(message)!
    }

    func testResultInTheLog() throws {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("log-\(getpid()).jsonl")
        defer { try? FileManager.default.removeItem(at: log) }
        func write(_ text: String) throws {
            let file = try FileHandle(forWritingTo: log)
            try file.seekToEnd()
            try file.write(contentsOf: Data(text.utf8))
            try file.close()
        }
        // More than what is read back at the start
        try Data((String(repeating: "x", count: 1000) + "\n").utf8 + Data(repeating: 120, count: 400_000) + Data("\n".utf8)).write(to: log)
        var watch = RequestWatch(approval(ToolCall(id: "toolu_A", log: log.path)), agentPID: nil)
        XCTAssertFalse(watch.isAnswered())
        // Real logs mention a call in other lines before it has a result.
        try write(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"toolu_A","name":"Bash"}]}}"# + "\n")
        try write(#"{"type":"data-flow-records","records":[{"tool_use_id":"toolu_A","kind":"tool_result"}]}"# + "\n")
        try write(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"toolu_B","content":"about toolu_A"}]}}"# + "\n")
        try write(#"{"type":"user","message":{"content":"toolu_A and \"tool_result\" in your own words"}}"# + "\n")
        XCTAssertFalse(watch.isAnswered())
        let result = #"{"type":"user","message":{"content":[{"tool_use_id":"toolu_A","type":"tool_result","is_error":true}]}}"#
        try write(String(result.prefix(60)))
        XCTAssertFalse(watch.isAnswered(), "half a line")
        try write(result.dropFirst(60) + "\n")
        XCTAssertTrue(watch.isAnswered())

        var late = RequestWatch(approval(ToolCall(id: "toolu_A", log: log.path)), agentPID: nil)
        XCTAssertTrue(late.isAnswered(), "the result was there first")
        var missing = RequestWatch(approval(ToolCall(id: "toolu_A", log: "/nowhere/x.jsonl")), agentPID: nil)
        XCTAssertFalse(missing.isAnswered())
    }

    func testHelpersHaveTheirOwnLog() {
        let request = #""tool_name":"Bash","tool_input":{},"transcript_path":"/logs/s.jsonl""#
        XCTAssertEqual(event("PermissionRequest", request).call?.log, "/logs/s.jsonl")
        XCTAssertEqual(event("PermissionRequest", request + #","agent_id":"h""#).call?.log, "/logs/s/subagents/agent-h.jsonl")
    }

    func testCommandThatStartsRunning() throws {
        func run(_ shell: String) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-fc", shell]
            process.standardOutput = FileHandle.nullDevice
            process.standardInput = Pipe() // stays open, so that read waits
            try process.run()
            usleep(150_000)
            return process
        }
        let command = "sleep 5; echo \"it's\"\nprintf 'a b'"
        // The way Claude Code wraps it
        let wrapped = "true && eval '" + command.replacingOccurrences(of: "'", with: #"'"'"'"#) + "' < /dev/null && pwd -P"
        func isRunning(_ command: String, under pid: Int32? = getpid(), askedAt: Date = Date()) -> Bool {
            var watch = RequestWatch(approval(ToolCall(command: command)), agentPID: pid, askedAt: askedAt)
            return watch.isAnswered()
        }
        XCTAssertFalse(isRunning(command))
        let process = try run(wrapped)
        defer { process.terminate() }
        XCTAssertTrue(isRunning(command))
        XCTAssertFalse(isRunning("sleep 6; echo other"))
        XCTAssertFalse(isRunning("pwd"), "too short to be sure")
        XCTAssertFalse(isRunning(command, under: 1), "belongs to something else")
        XCTAssertFalse(isRunning(command, askedAt: Date() + 60), "started long before the request")
        XCTAssertFalse(isRunning(command, under: nil))

        let short = try run("eval 'read'; true")
        defer { short.terminate() }
        XCTAssertTrue(isRunning("read"))
    }
}

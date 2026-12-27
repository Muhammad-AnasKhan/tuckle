import XCTest
@testable import TuckleCore

final class TuckleCoreTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1000)

    func testPushMergesAndClampsProgress() {
        var store = ActivityStore()
        XCTAssertFalse(store.push(Message(.push, id: "a", title: "Build", progress: 7), now: start))
        XCTAssertEqual(store.activities[0].progress, 1)
        XCTAssertTrue(store.push(Message(.push, id: "a", state: .error), now: start + 3))
        XCTAssertEqual(store.activities.count, 1)
        XCTAssertEqual(store.activities[0].title, "Build")
        XCTAssertNil(store.activities[0].progress)
        XCTAssertEqual(store.activities[0].finishedAt, start + 3)
        XCTAssertFalse(store.push(Message(.push, id: "a", state: .error), now: start + 4))
    }

    func testFinishedKeepsLatestResults() {
        var store = ActivityStore()
        _ = store.push(Message(.push, id: "a", state: .error), now: start)
        _ = store.push(Message(.push, id: "b", state: .success), now: start + 1)
        _ = store.push(Message(.push, id: "a", state: .running), now: start + 2)
        _ = store.push(Message(.push, id: "a", state: .success), now: start + 3)
        store.prune(now: start + 60)
        XCTAssertTrue(store.activities.isEmpty)
        XCTAssertEqual(store.finished.map(\.id), ["a", "b"])
        XCTAssertEqual(store.finished[0].state, .success)
    }

    func testRestartResetsClock() {
        var store = ActivityStore()
        _ = store.push(Message(.push, state: .success), now: start)
        _ = store.push(Message(.push, state: .running), now: start + 2)
        XCTAssertEqual(store.activities[0].startedAt, start + 2)
        XCTAssertNil(store.activities[0].expiresAt)
    }

    func testOrderPutsWaitingFirstThenNewest() {
        var store = ActivityStore()
        let items: [(String, ActivityState)] = [("old", .running), ("new", .running), ("ask", .waiting), ("bad", .error)]
        for (offset, item) in items.enumerated() {
            _ = store.push(Message(.push, id: item.0, state: item.1), now: start + Double(offset))
        }
        XCTAssertEqual(store.activities.map(\.id), ["ask", "bad", "new", "old"])
    }

    func testPruneDropsExpiredAndOrphaned() {
        var store = ActivityStore()
        _ = store.push(Message(.push, id: "done", state: .success), now: start)
        _ = store.push(Message(.push, id: "orphan", pid: 1), now: start)
        _ = store.push(Message(.push, id: "failed", state: .error, pid: 1), now: start)
        store.prune(now: start + 4, isAlive: { _ in true })
        XCTAssertEqual(store.activities.count, 3)
        store.prune(now: start + 5, isAlive: { _ in false })
        XCTAssertEqual(store.activities.map(\.id), ["failed"])
        store.prune(now: start + 60, isAlive: { _ in true })
        XCTAssertTrue(store.activities.isEmpty)
        XCTAssertEqual(store.finished.map(\.id), ["failed", "done"])
    }

    func testParse() throws {
        XCTAssertEqual(try CLICommand.parse(["login", "off"]), .login(false))
        XCTAssertEqual(try CLICommand.parse(["run", "--title", "T", "--", "npm", "test", "--title"]),
                       .run(title: "T", command: ["npm", "test", "--title"]))
        XCTAssertEqual(try CLICommand.parse(["push", "--id", "x", "--progress", "0.5"]),
                       .send(Message(.push, id: "x", progress: 0.5)))
        for bad in [["push", "--progress", "nan"], ["push", "--title"], ["push", "--state", "x"], ["run"], ["wat"], ["login"], ["push", "--url", "nope"]] {
            XCTAssertThrowsError(try CLICommand.parse(bad), "\(bad)")
        }
    }

    func testClaudeHook() {
        func event(_ name: String) -> Message? {
            let json = #"{"session_id":"s","cwd":"/code/api","hook_event_name":"\#(name)","message":"May I?"}"#
            return messageForClaudeHook(Data(json.utf8))
        }
        XCTAssertEqual(event("Notification")?.state, .waiting)
        XCTAssertEqual(event("Notification")?.detail, "May I?")
        XCTAssertEqual(event("Stop")?.title, "Claude · api")
        XCTAssertEqual(event("SessionEnd"), Message(.clear, id: "claude-s"))
        XCTAssertEqual(event("Interrupt"), Message(.clear, id: "claude-s"))
        XCTAssertEqual(event("StopFailure")?.state, .error)
        let idle = #"{"session_id":"s","hook_event_name":"Notification","notification_type":"idle_prompt"}"#
        XCTAssertNil(messageForClaudeHook(Data(idle.utf8)))
        let asking = #"{"session_id":"s","hook_event_name":"Notification","notification_type":"permission_prompt"}"#
        XCTAssertEqual(messageForClaudeHook(Data(asking.utf8), claudePID: 7)?.pid, 7)
        XCTAssertNil(event("PreCompact"))
        XCTAssertNil(messageForClaudeHook(Data("nope".utf8)))
    }

    func testPermissionRequest() throws {
        func request(_ tool: String, _ input: String) -> Message? {
            messageForClaudeHook(Data(#"{"session_id":"s","cwd":"/code/api","hook_event_name":"PermissionRequest","tool_name":"\#(tool)","tool_input":\#(input)}"#.utf8))
        }
        let bash = try XCTUnwrap(request("Bash", #"{"description":"Clean","command":"rm -rf a\nls","run_in_background":true}"#))
        XCTAssertEqual(bash.command, .ask)
        XCTAssertEqual(bash.request, "rm -rf a\nls\ndescription: Clean\nrun_in_background: true")
        XCTAssertEqual(Approval(bash)?.folder, "/code/api")
        // Right-to-left override and zero-width space must be visible.
        XCTAssertEqual(request("Bash", #"{"command":"a\u202eb\u200bc"}"#)?.request, "a⟨U+202E⟩b⟨U+200B⟩c")
        // Questions, plans and huge requests are only announced.
        XCTAssertEqual(request("AskUserQuestion", "{}")?.command, .push)
        XCTAssertEqual(request("ExitPlanMode", "{}")?.command, .push)
        let long = String(repeating: "x", count: 20_001)
        XCTAssertEqual(request("Bash", #"{"command":"\#(long)"}"#)?.command, .push)

        for allow in [true, false] {
            let output = try JSONSerialization.jsonObject(with: Data(Approval.hookOutput(allow: allow).utf8)) as? [String: Any]
            let specific = try XCTUnwrap(output?["hookSpecificOutput"] as? [String: Any])
            XCTAssertEqual(specific["hookEventName"] as? String, "PermissionRequest")
            let decision = try XCTUnwrap(specific["decision"] as? [String: Any])
            XCTAssertEqual(decision["behavior"] as? String, allow ? "allow" : "deny")
            XCTAssertNil(decision["updatedPermissions"])
        }
    }

    func testOrigin() {
        func origin(_ environment: [String: String], url: String? = nil) -> Message {
            var message = Message(.push, url: url)
            message.setOrigin(from: environment)
            return message
        }
        let claude = ["__CFBundleIdentifier": "com.anthropic.claudefordesktop", "CLAUDE_CODE_HOST_SESSION_ID": "local_1"]
        XCTAssertEqual(origin(claude).url, "claude://code/continue?session=local_1")
        XCTAssertEqual(origin(claude, url: "https://ci").url, "https://ci")
        let warp = ["__CFBundleIdentifier": "dev.warp.Warp-Stable", "WARP_FOCUS_URL": "warp://x"]
        XCTAssertEqual(origin(warp).url, "warp://x")
        // An editor opened from Warp can inherit Warp's variables.
        let editor = origin(["__CFBundleIdentifier": "com.microsoft.VSCode", "WARP_FOCUS_URL": "warp://x"])
        XCTAssertNil(editor.url)
        XCTAssertEqual(editor.app, "com.microsoft.VSCode")

        var store = ActivityStore()
        _ = store.push(origin(claude), now: start)
        _ = store.push(Message(.push, state: .success), now: start)
        XCTAssertEqual(store.activities[0].url, "claude://code/continue?session=local_1")
    }

    func testNowPlaying() throws {
        XCTAssertNil(NowPlaying.parse(Data("{}".utf8)))
        let json = #"{"title":"T","playing":true,"duration":100,"elapsed":10,"elapsedAt":1000,"artwork":"aGk="}"#
        var track = try XCTUnwrap(NowPlaying.parse(Data(json.utf8)))
        XCTAssertEqual(track.artwork, Data("hi".utf8))
        XCTAssertEqual(try XCTUnwrap(track.progress(at: start + 15)), 0.25, accuracy: 0.0001)
        XCTAssertEqual(track.progress(at: start + 500), 1)
        track.playing = false
        XCTAssertEqual(try XCTUnwrap(track.progress(at: start + 15)), 0.1, accuracy: 0.0001)
        track.duration = nil
        XCTAssertNil(track.progress())
    }

    func testSocketRoundTripAndSingleInstance() throws {
        let path = NSTemporaryDirectory() + "tuckle-\(getpid()).sock"
        defer { unlink(path) }
        let disconnected = expectation(description: "disconnected")
        XCTAssertThrowsError(try TuckleSocket.send(Message(.list), path: path))
        try TuckleSocket.serve(path: path) { message, isConnected in
            guard message.command == .ask else { return Reply(error: message.title) }
            while isConnected() { usleep(10_000) }
            disconnected.fulfill()
            return Reply()
        }
        XCTAssertEqual(try TuckleSocket.send(Message(.push, title: "héllo"), path: path).error, "héllo")
        XCTAssertThrowsError(try TuckleSocket.serve(path: path) { _, _ in Reply() })
        // A waiting request must not hold up others, and must notice when its client goes away.
        XCTAssertThrowsError(try TuckleSocket.send(Message(.ask), path: path, timeout: 1))
        XCTAssertEqual(try TuckleSocket.send(Message(.push, title: "b"), path: path).error, "b")
        wait(for: [disconnected], timeout: 2)
    }
}

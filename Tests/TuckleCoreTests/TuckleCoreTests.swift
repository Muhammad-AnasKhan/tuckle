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
            return messageForHook(Data(json.utf8))
        }
        XCTAssertEqual(event("Notification")?.state, .waiting)
        XCTAssertEqual(event("Notification")?.detail, "May I?")
        XCTAssertEqual(event("Stop")?.title, "Claude · api")
        XCTAssertEqual(event("SessionEnd"), Message(.clear, id: "claude-s"))
        XCTAssertEqual(event("Interrupt"), Message(.clear, id: "claude-s"))
        XCTAssertEqual(event("StopFailure")?.state, .error)
        let idle = #"{"session_id":"s","hook_event_name":"Notification","notification_type":"idle_prompt"}"#
        XCTAssertNil(messageForHook(Data(idle.utf8)))
        let asking = #"{"session_id":"s","hook_event_name":"Notification","notification_type":"permission_prompt"}"#
        XCTAssertEqual(messageForHook(Data(asking.utf8), agentPID: 7)?.pid, 7)
        XCTAssertNil(event("PreCompact"))
        XCTAssertNil(messageForHook(Data("nope".utf8)))
    }

    func testPermissionRequest() throws {
        func request(_ tool: String, _ input: String) -> Message? {
            messageForHook(Data(#"{"session_id":"s","cwd":"/code/api","hook_event_name":"PermissionRequest","tool_name":"\#(tool)","tool_input":\#(input)}"#.utf8))
        }
        let bash = try XCTUnwrap(request("Bash", #"{"description":"Clean","command":"rm -rf a\nls","run_in_background":true}"#))
        XCTAssertEqual(bash.command, .ask)
        XCTAssertEqual(bash.request, "rm -rf a\nls\ndescription: Clean\nrun_in_background: true")
        XCTAssertEqual(Approval(bash)?.folder, "/code/api")
        // Right-to-left override and zero-width space must be visible.
        XCTAssertEqual(request("Bash", #"{"command":"a\u202eb\u200bc"}"#)?.request, "a⟨U+202E⟩b⟨U+200B⟩c")
        // Plans, malformed questions and huge requests are only announced.
        XCTAssertEqual(request("AskUserQuestion", "{}")?.command, .push)
        let ask = request("AskUserQuestion", #"{"questions":[{"question":"DB?","header":"DB","options":[{"label":"A","description":"a"},{"label":"B"}],"multiSelect":false}]}"#)
        XCTAssertEqual(ask?.command, .ask)
        XCTAssertEqual(ask?.questions?.first?.options.map(\.label), ["A", "B"])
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

    func testAnswersKeepTheOriginalInput() throws {
        let hook = Data(#"{"tool_input":{"questions":[{"question":"DB?","header":"DB"}]}}"#.utf8)
        let output = try XCTUnwrap(Approval.hookOutput(answers: ["DB?": "A"], to: hook))
        let json = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: [String: Any]]
        let decision = try XCTUnwrap(json?["hookSpecificOutput"]?["decision"] as? [String: Any])
        let input = try XCTUnwrap(decision["updatedInput"] as? [String: Any])
        XCTAssertEqual(decision["behavior"] as? String, "allow")
        XCTAssertEqual(input["answers"] as? [String: String], ["DB?": "A"])
        XCTAssertEqual((input["questions"] as? [[String: String]])?.first?["header"], "DB")
    }

    func testSteps() throws {
        func step(_ tool: String, _ input: String) -> Step? {
            messageForHook(Data(#"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"\#(tool)","tool_input":\#(input)}"#.utf8))?.step
        }
        XCTAssertEqual(step("Read", #"{"file_path":"/a/b.ts"}"#), Step(kind: .read, text: "b.ts"))
        XCTAssertEqual(step("Bash", #"{"command":"npm test\nls"}"#), Step(kind: .run, text: "npm test"))
        XCTAssertEqual(step("mcp__github__list_issues", "{}"), Step(kind: .other, text: "list issues"))
        XCTAssertNil(step("AskUserQuestion", "{}"))
        XCTAssertEqual(step("Edit", #"{"file_path":"/a/b.ts","old_string":"a","new_string":"b"}"#), Step(kind: .edit, text: "b.ts"))

        var store = ActivityStore()
        for name in ["1", "2", "3", "4"] { _ = store.push(Message(.push, step: Step(kind: .read, text: name)), now: start) }
        XCTAssertEqual(store.activities[0].steps?.map(\.text), ["2", "3", "4"])
    }

    func testStopSummaryAndBackgroundWork() {
        func stop(_ extra: String) -> Message? {
            messageForHook(Data(#"{"session_id":"s","hook_event_name":"Stop",\#(extra)}"#.utf8))
        }
        XCTAssertEqual(stop(#""last_assistant_message":"\n## **All** [done](http://x) now\nmore""#)?.detail, "All done now")
        XCTAssertEqual(stop(#""background_tasks":[]"#)?.state, .success)
        XCTAssertEqual(stop(#""background_tasks":[{"id":"1","type":"subagent"}]"#)?.state, .running)
        XCTAssertEqual(stop(#""background_tasks":[{"id":"1","type":"shell"}]"#)?.state, .success)
    }

    func testLateEventsDontReviveASession() {
        func hook(_ rest: String) -> Message { messageForHook(Data(#"{"session_id":"s","cwd":"/x/shop",\#(rest)}"#.utf8))! }
        var store = ActivityStore()
        _ = store.push(hook(#""hook_event_name":"UserPromptSubmit","prompt":"Fix the **bug**\nplease""#), now: start)
        XCTAssertEqual(store.activities[0].topic, "Fix the bug")
        _ = store.push(hook(#""hook_event_name":"UserPromptSubmit","prompt":"<system>hi""#), now: start)
        XCTAssertEqual(store.activities[0].topic, "Fix the bug")
        _ = store.push(hook(#""hook_event_name":"Stop""#), now: start + 1)
        _ = store.push(hook(#""hook_event_name":"PostToolUse","tool_name":"Read""#), now: start + 2)
        _ = store.push(hook(#""hook_event_name":"PreToolUse","tool_name":"Read","agent_id":"a""#), now: start + 2)
        XCTAssertEqual(store.activities[0].state, .success)
        store.clear(id: nil)
        _ = store.push(hook(#""hook_event_name":"PostToolUse","tool_name":"Read""#), now: start + 3)
        XCTAssertTrue(store.activities.isEmpty)
    }

    func testCodex() throws {
        let patch = "*** Begin Patch\\n*** Update File: src/a.ts\\n@@\\n-old\\n+new\\n+more\\n*** Add File: b.ts\\n*** End Patch"
        let json = #"{"session_id":"s","cwd":"/x/shop","hook_event_name":"PreToolUse","tool_name":"apply_patch","tool_input":{"command":"\#(patch)"}}"#
        let message = try XCTUnwrap(messageForHook(Data(json.utf8), from: .codex))
        XCTAssertEqual(message.id, "codex-s")
        XCTAssertEqual(message.title, "Codex · shop")
        XCTAssertEqual(message.step?.text, "a.ts and 1 more")
        XCTAssertEqual(try CLICommand.parse(["hook", "codex"]), .hook(.codex))
    }

    func testSetupKeepsOtherHooksAndCanBeUndone() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("tuckle-\(getpid())")
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".claude/settings.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = #"{"theme":"dark","hooks":{"Stop":[{"hooks":[{"type":"command","command":"mine"},{"type":"command","command":"/old/tuckle hook"},{"type":"command","command":"/old/tuckle reply"}]}]}}"#
        try Data(original.utf8).write(to: file)
        func read() throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]) }
        func commands(_ event: String) throws -> [String] {
            let groups = (try read()["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
            return groups.flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
        }
        XCTAssertTrue(try HookSetup.run(for: .claude, executable: "/a b/tuckle", install: true, home: home))
        XCTAssertEqual(try commands("Stop"), ["mine", "'/a b/tuckle' hook"])
        XCTAssertEqual(try commands("PermissionRequest"), ["'/a b/tuckle' hook"])
        XCTAssertEqual(try read()["theme"] as? String, "dark")
        XCTAssertFalse(try HookSetup.run(for: .claude, executable: "/a b/tuckle", install: true, home: home))
        XCTAssertTrue(try HookSetup.run(for: .claude, executable: "/a b/tuckle", install: false, home: home))
        XCTAssertEqual(try commands("Stop"), ["mine"])
        XCTAssertEqual((try read()["hooks"] as? [String: Any])?.count, 1)

        try Data("{ // comment".utf8).write(to: file)
        XCTAssertThrowsError(try HookSetup.run(for: .claude, executable: "/tuckle", install: true, home: home))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{ // comment")
    }

    func testProjectName() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("projects-\(getpid())")
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in ["shop/.git", "shop/src/cart", "shop-fix/src", "plain/inner"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data("gitdir: \(root.path)/shop/.git/worktrees/shop-fix\n".utf8).write(to: root.appendingPathComponent("shop-fix/.git"))
        func name(_ folder: String) -> String { projectName(for: root.appendingPathComponent(folder).path) }
        XCTAssertEqual(name("shop/src/cart"), "shop")
        XCTAssertEqual(name("shop-fix/src"), "shop")
        XCTAssertEqual(name("plain/inner"), "inner")
        XCTAssertEqual(projectName(for: NSHomeDirectory()), "Home")

        func session(in folder: String, startedIn start: String) -> String? {
            let cwd = root.appendingPathComponent(folder).path
            let event = Data(#"{"session_id":"s","cwd":"\#(cwd)","hook_event_name":"UserPromptSubmit"}"#.utf8)
            return messageForHook(event, projectFolder: root.appendingPathComponent(start).path)?.project
        }
        XCTAssertEqual(session(in: "plain/inner", startedIn: "plain"), "plain")
        XCTAssertEqual(session(in: "shop/src", startedIn: "plain"), "shop") // moved to another project
        XCTAssertEqual(session(in: "plain", startedIn: "shop"), "plain")
    }

    func testDurations() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("durations-\(getpid()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var durations = Durations(file: file)
        XCTAssertNil(durations.estimate("deploy --token hunter2", in: "shop"))
        for seconds in [100.0, 20, 22, 300, 21, 23] { durations.record("deploy --token hunter2", in: "shop", seconds: seconds) }
        durations.record("ls", in: "shop", seconds: 0.1)
        let reloaded = Durations(file: file)
        XCTAssertEqual(reloaded.estimate("deploy --token hunter2", in: "shop"), 22) // median of the last five
        XCTAssertNil(reloaded.estimate("deploy --token hunter2", in: "web"))
        XCTAssertNil(reloaded.estimate("ls", in: "shop"))
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("hunter2"))

        var store = ActivityStore()
        var message = Message(.push, state: .running)
        message.expected = 20
        _ = store.push(message, now: start)
        let activity = store.activities[0]
        XCTAssertEqual(activity.estimatedProgress(at: start + 5), 0.25)
        XCTAssertEqual(activity.estimatedTimeLeft(at: start + 5), 15)
        XCTAssertEqual(activity.estimatedProgress(at: start + 90), 0.97)
        XCTAssertNil(activity.estimatedTimeLeft(at: start + 90))
    }

    func testCI() {
        func run(_ status: String, _ conclusion: String = "", _ name: String = "Tests") -> CIRun {
            CIRun(status: status, conclusion: conclusion, url: "https://github.com/me/shop/actions/runs/1", workflowName: name)
        }
        func message(_ runs: CIRun...) -> Message? { ciMessage(for: runs, commit: "abc", project: "shop") }
        XCTAssertNil(message())
        XCTAssertEqual(message(run("queued"))?.state, .running)
        XCTAssertEqual(message(run("completed", "success"), run("in_progress"))?.detail, "1 of 2 done")
        XCTAssertEqual(message(run("completed", "success"), run("completed", "skipped"))?.state, .success)
        XCTAssertEqual(message(run("completed", "success"), run("in_progress"))?.url, "https://github.com/me/shop/commit/abc/checks")
        XCTAssertEqual(message(run("in_progress"), run("completed", "failure", "Lint"))?.detail, "Lint failed")
        XCTAssertEqual(message(run("completed", "cancelled"))?.command, .clear)

        for command in ["git push", "git push -u origin main", "npm test && git push", "git -C /x push"] { XCTAssertTrue(pushesToGit(command), command) }
        for command in ["git pull", "echo git push", "git push --dry-run", "git push origin --delete x", "git pushd"] { XCTAssertFalse(pushesToGit(command), command) }
    }

    func testPathSurvivesHomebrewUpdates() {
        func path(_ path: String) -> String { lastingPath(for: URL(fileURLWithPath: path)) }
        XCTAssertEqual(path("/opt/homebrew/Cellar/tuckle/0.1.0/bin/tuckle"), "/opt/homebrew/opt/tuckle/bin/tuckle")
        XCTAssertEqual(path("/Users/me/.local/bin/tuckle"), "/Users/me/.local/bin/tuckle")
    }

    func testParseAskAndFocus() throws {
        guard case let .ask(plain, nil) = try CLICommand.parse(["ask", "Deploy?"]) else { return XCTFail() }
        XCTAssertEqual(plain.options.map(\.label), ["Yes", "No"])
        XCTAssertNil(plain.printsAnswer)
        guard case let .ask(choice, 30) = try CLICommand.parse(["ask", "Where?", "--options", "dev, prod", "--timeout", "30"]) else { return XCTFail() }
        XCTAssertEqual(choice.options.map(\.label), ["dev", "prod"])
        XCTAssertEqual(choice.printsAnswer, true)
        XCTAssertEqual(try CLICommand.parse(["focus", "stop"]), .send(Message(.clear, id: "focus")))
        for bad in [["ask"], ["ask", "--options", "a"], ["ask", "q", "--options", "a,a"], ["ask", "q", "--timeout", "0"], ["focus", "0"], ["focus", "x"], ["focus", "5", "6"]] {
            XCTAssertThrowsError(try CLICommand.parse(bad), "\(bad)")
        }
    }

    func testWorklog() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("worklog-\(getpid()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let noon = Calendar.current.startOfDay(for: start) + 12 * 3600
        var store = ActivityStore()
        for (id, project, state) in [("claude-1", "shop", ActivityState.running), ("t", "shop", .running), ("ci-1", "web", .running), ("claude-2", "docs", .waiting)] {
            _ = store.push(Message(.push, id: id, state: state, project: project), now: noon)
        }
        var log = Worklog(file: file)
        for second in 0...120 { log.tick(store.activities, now: noon + Double(second)) }
        log.tick(store.activities, now: noon + 4000) // the Mac slept
        XCTAssertEqual(log.today(now: noon).map(\.project), ["shop"])
        XCTAssertEqual(log.today(now: noon)[0].seconds, 120, accuracy: 0.01)
        log.save(now: noon)
        XCTAssertEqual(Worklog(file: file).today(now: noon).count, 1)
        XCTAssertTrue(Worklog(file: file).today(now: noon + 86_400).isEmpty)
        XCTAssertEqual(hoursAndMinutes(7500), "2h 5m")
    }

    func testFixLink() throws {
        func failed(_ id: String, title: String, folder: String?) throws -> Activity {
            var store = ActivityStore()
            var message = Message(.push, id: id, title: title, detail: "exit 1", state: .error, project: "shop")
            message.folder = folder
            _ = store.push(message, now: start)
            return store.activities[0]
        }
        let link = try XCTUnwrap(failed("run-1", title: "npm test -- --grep 'a+b & c'", folder: "/work/my shop").fixLink)
        let query = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(link.scheme, "claude")
        XCTAssertEqual(query.first { $0.name == "folder" }?.value, "/work/my shop")
        XCTAssertTrue(try XCTUnwrap(query.first { $0.name == "q" }?.value).contains("npm test -- --grep 'a+b & c'"))
        XCTAssertFalse(link.absoluteString.contains("+"))
        XCTAssertNil(try failed("run-1", title: "x", folder: nil).fixLink)
        XCTAssertNil(try failed("claude-1", title: "x", folder: "/work").fixLink)
    }

    func testTimers() throws {
        XCTAssertEqual(["10", "1.5", "90s", "2m", "1h", "0", "25h", "-5", "nan", "x", "", "s"].map(seconds(in:)), [600, 90, 90, 120, 3600, nil, nil, nil, nil, nil, nil, nil])
        guard case let .send(message) = try CLICommand.parse(["timer", "5", "green", "tea"]) else { return XCTFail() }
        XCTAssertEqual([message.title, message.expected.map { "\($0)" }], ["green tea", "300.0"])
        XCTAssertEqual(try CLICommand.parse(["timer", "stop"]), .send(Message(.timer)))
        XCTAssertThrowsError(try CLICommand.parse(["timer"]))

        var store = ActivityStore()
        var push = Message(.push, id: "timer-1", title: "tea", state: .running)
        push.expected = 300
        _ = store.push(push, now: start)
        XCTAssertTrue(store.activities[0].isBackground)
        XCTAssertFalse(store.activities[0].isDue(at: start + 299))
        XCTAssertTrue(store.activities[0].isDue(at: start + 300))
        _ = store.push(Message(.push, id: "timer-1", state: .waiting), now: start + 300)
        XCTAssertFalse(store.activities[0].isDue(at: start + 400), "rings once")
    }

    func testDownloadNames() {
        let names = ["movie.zip", "movie.zip.download", "movie.zip.crdownload", "a.b.part", "Unconfirmed 300098.crdownload"]
        XCTAssertEqual(names.map { downloadName(URL(fileURLWithPath: "/d/\($0)")) }, ["movie.zip", "movie.zip", "movie.zip", "a.b", "Download"])
        XCTAssertEqual(downloadName(nil), "Download")
    }

    func testShellSetupOnlyTouchesItsOwnLine() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("tuckle-zsh-\(getpid())")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent(".zshrc")
        XCTAssertFalse(try ShellSetup.remove(home: home))
        for original in ["export A=1\n\n# tuckle shell\nalias t='tuckle shell'\n", "export A=1"] {
            try original.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            XCTAssertFalse(ShellSetup.isOn(home: home))
            try ShellSetup.add(executable: "/a b/tuckle", home: home)
            XCTAssertTrue(ShellSetup.isOn(home: home))
            XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).hasPrefix(original))
            XCTAssertTrue(try ShellSetup.remove(home: home))
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .newlines), original.trimmingCharacters(in: .newlines))
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        }
        // The line people added by hand
        try "eval \"$(tuckle shell)\"\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(ShellSetup.isOn(home: home))
    }

    func testTurtleGrows() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("turtle-\(getpid()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var life = TurtleLife(bornAt: start), news: [String] = []
        XCTAssertEqual(life.stage, .egg)
        for _ in 0..<3 { news = life.record(.finished, now: start) }
        XCTAssertEqual(news, ["Tuckle hatched! Say hello."])
        XCTAssertEqual(life.record(.finished, now: start), [])
        for _ in 0..<6 { news = life.record(.finished, now: start) }
        XCTAssertEqual(news, ["Tuckle earned the party hat."])
        XCTAssertEqual(life.look.hat, .party)
        life.wear(hat: .crown)
        XCTAssertEqual(life.look.hat, .party, "not earned yet")
        life.wear(hat: nil)
        XCTAssertNil(life.look.hat)

        // Three days in a row, then a day off
        XCTAssertEqual(life.streak, 1)
        for day in 1...2 { news = life.record(.passedCI, now: start + Double(day) * 86_400) }
        XCTAssertEqual(news, ["Tuckle earned the sunset shell."])
        _ = life.record(.finished, now: start + 4 * 86_400)
        XCTAssertEqual([life.streak, life.bestStreak, life.passedCI], [1, 3, 2])
        XCTAssertEqual(life.look.shell, .sunset, "he keeps what he earned")

        life.save(to: file)
        XCTAssertEqual(TurtleLife.load(from: file), life)
        try Data("broken".utf8).write(to: file)
        XCTAssertEqual(TurtleLife.load(from: file).finished, 0)
        for _ in 0..<1000 { _ = life.record(.finished, now: start + 5 * 86_400) }
        XCTAssertEqual(life.stage, .elder)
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
        // Many at once, next to clients that never finish their request
        let stalled = (0..<30).map { _ in socket(AF_UNIX, SOCK_STREAM, 0) }
        defer { stalled.forEach { close($0) } }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        for fd in stalled {
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            XCTAssertEqual(connected, 0)
        }
        let answered = NSLock(), count = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        count.initialize(to: 0)
        defer { count.deallocate() }
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            guard (try? TuckleSocket.send(Message(.push, title: "x"), path: path))?.error == "x" else { return }
            answered.withLock { count.pointee += 1 }
        }
        XCTAssertEqual(count.pointee, 200)
        // A waiting request must not hold up others, and must notice when its client goes away.
        XCTAssertThrowsError(try TuckleSocket.send(Message(.ask), path: path, timeout: 1))
        XCTAssertEqual(try TuckleSocket.send(Message(.push, title: "b"), path: path).error, "b")
        wait(for: [disconnected], timeout: 2)
    }
}

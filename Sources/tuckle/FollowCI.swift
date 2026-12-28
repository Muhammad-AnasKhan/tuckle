import Foundation
import TuckleCore

/// Follows the current commit's GitHub Actions runs until they are done. Quietly does nothing without `gh`,
/// outside GitHub, or for a repository that has no workflows.
func followCI() {
    guard Settings.isOn(Settings.ci), let gh = find("gh"),
          let commit = output("/usr/bin/git", ["rev-parse", "HEAD"])?.trimmingCharacters(in: .whitespacesAndNewlines), !commit.isEmpty
    else { return }
    let project = projectName(for: FileManager.default.currentDirectoryPath)
    let id = "ci-\(commit.prefix(12))"
    // Pushing twice, or from Claude and a terminal, must not start a second watcher.
    if let reply = try? TuckleSocket.send(Message(.list)), reply.activities?.contains(where: { $0.id == id }) == true { return }

    let started = Date()
    var seen = false, sent: Message?
    while Date().timeIntervalSince(started) < 2 * 3600 {
        if let json = output(gh, ["run", "list", "--commit", commit, "--limit", "50", "--json", CIRun.fields]),
           let runs = try? JSONDecoder().decode([CIRun].self, from: Data(json.utf8)),
           var message = ciMessage(for: runs, commit: commit, project: project) {
            seen = true
            message.pid = getpid()
            message.folder = FileManager.default.currentDirectoryPath
            message.startedAt = started
            if message != sent {
                // The app was quit, so nobody is watching.
                guard (try? TuckleSocket.send(message)) != nil else { return }
                sent = message
            }
            if message.state != .running { return }
        }
        // GitHub needs a moment to create the runs. No runs after a minute means there are no workflows.
        if !seen, Date().timeIntervalSince(started) > 60 { return }
        sleep(Date().timeIntervalSince(started) < 120 ? 5 : 15)
    }
}

/// Starts `tuckle ci` on its own, so that the hook or shell that asked for it can carry on.
func followCIInBackground(in folder: String) {
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath().path else { return }
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    for descriptor: Int32 in 0...2 { posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", O_RDWR, 0) }
    posix_spawn_file_actions_addchdir_np(&actions, folder)
    var arguments: [UnsafeMutablePointer<CChar>?] = [strdup(executable), strdup("ci"), nil]
    defer { arguments.forEach { free($0) } }
    var pid: pid_t = 0
    posix_spawn(&pid, executable, &actions, &attributes, &arguments, environ)
}

/// Hooks started by an app don't get your shell's PATH, so Homebrew's folders are checked too.
private func find(_ program: String) -> String? {
    let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":") + ["/opt/homebrew/bin", "/usr/local/bin"]
    return folders.map { $0 + "/" + program }.first(where: FileManager.default.isExecutableFile)
}

private func output(_ program: String, _ arguments: [String]) -> String? {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: program)
    process.arguments = arguments
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    guard (try? process.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}

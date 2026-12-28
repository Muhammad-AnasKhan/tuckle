import Foundation
import TuckleCore

private var childPID: pid_t = 0

/// Runs a command with our own stdio and reports its status. Works the same when the app isn't running.
func runCommand(title: String?, command: [String]) -> Int32 {
    let id = "run-\(getpid())"
    let title = title ?? command.joined(separator: " ")
    let folder = FileManager.default.currentDirectoryPath
    let project = projectName(for: folder)

    // posix_spawn rather than Foundation.Process, so the child stays in the terminal's
    // foreground process group and interactive commands keep working.
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    var defaults = sigset_t()
    sigemptyset(&defaults)
    for number in [SIGINT, SIGQUIT, SIGTERM, SIGHUP] { sigaddset(&defaults, number) }
    posix_spawnattr_setsigdefault(&attributes, &defaults)
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))

    // The terminal sends Ctrl-C to the child too. We stay alive to report the result.
    signal(SIGINT, SIG_IGN)
    signal(SIGQUIT, SIG_IGN)

    var arguments: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
    defer { arguments.forEach { free($0) } }
    let spawnError = posix_spawnp(&childPID, command[0], nil, &attributes, &arguments, environ)
    guard spawnError == 0 else {
        fail("\(command[0]): \(String(cString: strerror(spawnError)))", code: spawnError == ENOENT ? 127 : 126)
    }
    for number in [SIGTERM, SIGHUP] {
        signal(number) { kill(childPID, $0) }
    }

    var started = Message(.push, id: id, title: title, state: .running, pid: getpid(), project: project)
    started.folder = folder
    started.setOrigin()
    _ = try? TuckleSocket.send(started)

    var status: Int32 = 0
    while waitpid(childPID, &status, 0) == -1, errno == EINTR {}
    let signalNumber = status & 0x7f
    let code = signalNumber == 0 ? (status >> 8) & 0xff : 128 + signalNumber

    if signalNumber == SIGINT || code == 130 {
        _ = try? TuckleSocket.send(Message(.clear, id: id)) // you stopped it, so there is nothing to tell you
    } else {
        _ = try? TuckleSocket.send(Message(.push, id: id, title: title,
                                          detail: code == 0 ? nil : "exit \(code)",
                                          state: code == 0 ? .success : .error, project: project))
    }
    return code
}

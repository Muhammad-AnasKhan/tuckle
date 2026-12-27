import Foundation

/// Notices that a request was answered somewhere else.
///
/// Claude Code doesn't tell a waiting hook when you answer in its desktop app, so this looks for what
/// has to follow: the command starts running, or its result appears in the session's log.
///
/// Every sign has to be certain. An old request in the notch is a nuisance, but hiding one that is
/// still open would leave the agent waiting without you knowing.
public struct RequestWatch {
    private let callID: String?
    private let log: URL?
    private var offset: UInt64 = 0
    /// Letters and digits only, because the agent's shell quotes the text in its own way.
    private let command: [UInt8]
    private let agentPID: Int32?
    private let askedAt: Date

    public init(_ approval: Approval, agentPID: Int32?, askedAt: Date = Date()) {
        callID = approval.call?.id
        log = approval.call?.log.map { URL(fileURLWithPath: $0) }
        command = Self.plain((approval.call?.command ?? "").utf8)
        self.agentPID = agentPID
        self.askedAt = askedAt
        // A little of what is there already, in case the answer was faster than this. The rest can't be about this call.
        if let log, let size = try? FileManager.default.attributesOfItem(atPath: log.path)[.size] as? UInt64, size > 262_144 {
            offset = size - 262_144
        }
    }

    public mutating func isAnswered() -> Bool { commandIsRunning() || resultIsLogged() }

    // MARK: Log

    private mutating func resultIsLogged() -> Bool {
        guard let callID, let log, let file = try? FileHandle(forReadingFrom: log) else { return false }
        defer { try? file.close() }
        guard let end = try? file.seekToEnd(), end != offset else { return false }
        if end < offset { offset = 0 } // the log was replaced by a new one
        guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.readToEnd(),
              let lastBreak = data.lastIndex(of: 10) else { return false }
        // The last line may still be being written, so it is read again next time.
        let lines = data[data.startIndex...lastBreak]
        offset += UInt64(lines.count)
        return lines.split(separator: 10).contains { Self.holdsResult($0, of: callID) }
    }

    /// Other lines mention the call before it has a result, so a match in the text is not enough.
    private static func holdsResult(_ line: Data, of callID: String) -> Bool {
        guard line.range(of: Data(callID.utf8)) != nil, line.range(of: Data(#""tool_result""#.utf8)) != nil,
              let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let content = (entry["message"] as? [String: Any])?["content"] as? [[String: Any]] else { return false }
        return content.contains { $0["type"] as? String == "tool_result" && $0["tool_use_id"] as? String == callID }
    }

    // MARK: Running command

    /// A command only starts once it is allowed, and it can run for a long time before there is a result.
    private func commandIsRunning() -> Bool {
        guard let agentPID, !command.isEmpty else { return false }
        return children(of: agentPID).contains { pid in
            guard let startedAt = startTime(of: pid), startedAt > askedAt.addingTimeInterval(-2),
                  let arguments = arguments(of: pid) else { return false }
            let text = Self.plain(arguments)
            // A short command, such as "ls", could be part of any other text.
            return text.contains(subsequence: Array("eval".utf8) + command) || (command.count >= 12 && text.contains(subsequence: command))
        }
    }

    private static func plain<Bytes: Sequence>(_ bytes: Bytes) -> [UInt8] where Bytes.Element == UInt8 {
        bytes.filter { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }
    }
}

private func children(of pid: Int32) -> [Int32] {
    var pids = [Int32](repeating: 0, count: 1024)
    guard proc_listchildpids(pid, &pids, Int32(pids.count * MemoryLayout<Int32>.size)) > 0 else { return [] }
    return pids.filter { $0 > 0 }
}

private func startTime(of pid: Int32) -> Date? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
    return Date(timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
}

/// The arguments a process was started with, without its environment.
private func arguments(of pid: Int32) -> ArraySlice<UInt8>? {
    var limit: Int32 = 0
    var size = MemoryLayout<Int32>.size
    var name = [CTL_KERN, KERN_ARGMAX]
    guard sysctl(&name, 2, &limit, &size, nil, 0) == 0, limit > 0 else { return nil }
    var buffer = [UInt8](repeating: 0, count: Int(limit))
    size = buffer.count
    name = [CTL_KERN, KERN_PROCARGS2, pid]
    guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0, size > 4 else { return nil }

    // The number of arguments, the program's path, padding, and then each argument, all ending in a zero.
    var remaining = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
    var index = 4
    while index < size, buffer[index] != 0 { index += 1 }
    while index < size, buffer[index] == 0 { index += 1 }
    let start = index
    while index < size, remaining > 0 {
        if buffer[index] == 0 { remaining -= 1 }
        index += 1
    }
    return buffer[start..<index]
}

private extension Array where Element == UInt8 {
    func contains(subsequence: [UInt8]) -> Bool { Data(self).range(of: Data(subsequence)) != nil }
}

import Foundation
import TuckleCore

enum MediaCommand: String { case toggle, next, previous }

/// Runs the tuckle-media process that sits next to this executable.
@MainActor
final class MediaHelper {
    private var enabled = false
    private var process: Process?
    private var input: FileHandle?
    private var onChange: (NowPlaying?) -> Void = { _ in }

    func start(onChange: @escaping (NowPlaying?) -> Void) {
        self.onChange = onChange
        enabled = true
        launch()
    }

    /// Closing the helper's stdin makes it exit.
    func stop() {
        enabled = false
        process = nil
        input = nil
        onChange(nil)
    }

    func send(_ command: MediaCommand) {
        try? input?.write(contentsOf: Data("\(command.rawValue)\n".utf8))
    }

    private func launch() {
        guard enabled, process == nil else { return }
        guard let folder = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent() else { return }
        let process = Process()
        let output = Pipe(), stdin = Pipe()
        process.executableURL = folder.appendingPathComponent("tuckle-media")
        process.standardOutput = output
        process.standardInput = stdin
        // Writing to a helper that just died must fail quietly, not kill the app.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try process.run()
        } catch {
            FileHandle.standardError.write(Data("tuckle: music is off, can't start tuckle-media: \(error.localizedDescription)\n".utf8))
            return
        }
        self.process = process
        input = stdin.fileHandleForWriting

        let reader = output.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            var buffer = Data()
            while case let chunk = reader.availableData, !chunk.isEmpty {
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: 10) {
                    let track = NowPlaying.parse(Data(buffer[..<newline]))
                    buffer = Data(buffer[(newline + 1)...])
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.received(track, from: process) } }
                }
            }
            process.waitUntilExit()
            let status = process.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(process, status) } }
        }
    }

    private func received(_ track: NowPlaying?, from source: Process) {
        if source === process { onChange(track) } // ignore a helper that was already stopped
    }

    private func ended(_ ended: Process, _ status: Int32) {
        guard ended === process else { return }
        process = nil
        input = nil
        onChange(nil)
        guard status != 78 else { return } // not supported on this macOS version
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            MainActor.assumeIsolated { self?.launch() }
        }
    }
}

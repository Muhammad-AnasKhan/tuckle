import AppKit
import TuckleCore

/// Follows what browsers download. They publish their progress for Finder, so this needs no access to the files.
@MainActor
final class Downloads {
    private struct Download {
        let id: String
        let progress: Progress
        let since = Date()
        var shown = false
        var file: URL? { progress.userInfo[.fileURLKey] as? URL }
    }

    /// Most are over before you would look.
    private static let showAfter = 3.0
    private var folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")

    private var subscription: Any?
    private var observer: NSObjectProtocol?
    private var downloads: [String: Download] = [:]
    private var arrived: [URL] = []
    private var timer: Timer?
    private var send: (Message) -> Void = { _ in }

    func start(in other: URL? = nil, send: @escaping (Message) -> Void) {
        guard subscription == nil else { return }
        self.send = send
        if let other { folder = other }
        subscription = Progress.addSubscriber(forFileURL: folder) { [weak self] progress in
            let id = Message.downloadPrefix + UUID().uuidString.prefix(8)
            DispatchQueue.main.async { self?.add(progress, id) }
            return { DispatchQueue.main.async { self?.end(id) } }
        }
        // Browsers say this to make the Dock bounce. It has the final name.
        observer = DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.DownloadFileFinished"), object: nil, queue: .main) { [weak self] note in
            guard let path = note.object as? String else { return }
            MainActor.assumeIsolated {
                guard let self, !self.downloads.isEmpty else { return }
                self.arrived = (self.arrived + [URL(fileURLWithPath: path)]).suffix(20)
            }
        }
    }

    func stop() {
        subscription.map(Progress.removeSubscriber)
        observer.map(DistributedNotificationCenter.default().removeObserver)
        for id in downloads.keys { send(Message(.clear, id: id)) }
        (subscription, observer, downloads) = (nil, nil, [:])
        updateTimer()
    }

    private func add(_ progress: Progress, _ id: String) {
        downloads[id] = Download(id: id, progress: progress)
        updateTimer()
    }

    private func end(_ id: String) {
        guard let download = downloads[id] else { return }
        guard download.shown, download.progress.isFinished else {
            // Cancelled, broken off, or too quick to mention
            downloads[id] = nil
            if download.shown { send(Message(.clear, id: id)) }
            return updateTimer()
        }
        Task {
            // The final name follows within a second.
            try? await Task.sleep(for: .seconds(1))
            guard downloads.removeValue(forKey: id) != nil else { return }
            let name = downloadName(download.file)
            let index = arrived.firstIndex { $0.lastPathComponent == name } ?? (name == "Download" ? arrived.indices.last : nil)
            let file = index.map { arrived.remove(at: $0) }
            if downloads.isEmpty { arrived = [] }
            var message = Message(.push, id: id, title: file?.lastPathComponent ?? name, detail: "Downloaded", state: .success,
                                  url: (file ?? folder).absoluteString)
            message.continues = true
            send(message)
            updateTimer()
        }
    }

    private func updateTimer() {
        if downloads.isEmpty {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
        }
    }

    private func update() {
        for download in downloads.values where !download.progress.isFinished && Date().timeIntervalSince(download.since) >= Self.showAfter {
            let progress = download.progress
            var message = Message(.push, id: download.id, title: downloadName(download.file), state: .running, url: folder.absoluteString)
            if !progress.isIndeterminate, progress.fractionCompleted > 0 {
                message.progress = progress.fractionCompleted
                let passed = Date().timeIntervalSince(download.since)
                let left = progress.estimatedTimeRemaining ?? passed * (1 - progress.fractionCompleted) / progress.fractionCompleted
                message.detail = "\(size(progress.completedUnitCount)) of \(size(progress.totalUnitCount)) · about \(roughly(left)) left"
            } else {
                message.detail = "Downloading"
            }
            // Once dismissed, it stays away.
            message.continues = download.shown ? true : nil
            message.startedAt = download.since
            downloads[download.id]?.shown = true
            send(message)
        }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
}

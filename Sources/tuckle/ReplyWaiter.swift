import Foundation

/// A finished session that listens for what you say next. Its hook waits here, asleep almost all the time.
final class ReplyWaiter: @unchecked Sendable {
    private let lock = NSLock(), signal = DispatchSemaphore(value: 0)
    private var text: String?
    private var isOver = false

    /// Ends the wait, with your reply or without one.
    func finish(_ reply: String?) {
        lock.withLock {
            guard !isOver else { return }
            (text, isOver) = (reply, true)
        }
        signal.signal()
    }

    /// Returns your reply, or nil when there won't be one.
    func wait(isConnected: () -> Bool) -> String? {
        while signal.wait(timeout: .now() + 2) == .timedOut {
            guard isConnected() else { return nil }
        }
        return lock.withLock { text }
    }
}

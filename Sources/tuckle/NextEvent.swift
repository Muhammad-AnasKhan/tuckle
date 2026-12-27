import EventKit

/// The next timed event in the coming 24 hours. Off until you turn it on in the menu.
@MainActor
final class NextEventReader {
    struct Event: Equatable {
        var title: String
        var start: Date
    }

    private let store = EKEventStore()
    private var timer: Timer?
    private var onChange: (Event?) -> Void = { _ in }

    /// Asks for access the first time. Calls `onDenied` when macOS or you say no.
    func start(onChange: @escaping (Event?) -> Void, onDenied: @escaping () -> Void) {
        self.onChange = onChange
        Task {
            guard (try? await store.requestFullAccessToEvents()) == true else { return onDenied() }
            refresh()
            timer?.invalidate()
            timer = .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            timer?.tolerance = 10
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        onChange(nil)
    }

    private func refresh() {
        let now = Date()
        let range = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(86_400), calendars: nil)
        let next = store.events(matching: range)
            .filter { !$0.isAllDay && $0.startDate > now && $0.status != .canceled }
            .min { $0.startDate < $1.startDate }
        onChange(next.map { Event(title: $0.title ?? "Event", start: $0.startDate) })
    }
}

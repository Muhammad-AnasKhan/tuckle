import Foundation

/// One line of output from the tuckle-media helper.
public struct NowPlaying: Codable, Equatable, Sendable {
    public var title: String
    public var artist: String?
    public var playing: Bool
    public var duration: Double?
    /// Position in seconds, as measured at `elapsedAt` (Unix time).
    public var elapsed: Double?
    public var elapsedAt: Double?
    public var artwork: Data?

    /// Returns nil when nothing is playing (the helper sends an empty object).
    public static func parse(_ line: Data) -> NowPlaying? {
        try? JSONDecoder().decode(NowPlaying.self, from: line)
    }

    /// Seconds into the track, or nil when the player doesn't report it, such as for a live stream.
    public func position(at now: Date = Date()) -> Double? {
        guard let duration, duration > 0, let elapsed, let elapsedAt else { return nil }
        let position = playing ? elapsed + now.timeIntervalSince1970 - elapsedAt : elapsed
        return min(max(position, 0), duration)
    }

    /// 0...1, or nil when there is no position.
    public func progress(at now: Date = Date()) -> Double? {
        guard let duration, let position = position(at: now) else { return nil }
        return position / duration
    }
}

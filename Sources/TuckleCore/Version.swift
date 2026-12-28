import Foundation

public let version = "0.2.0"

/// A path to this program that keeps working after an update.
/// Homebrew keeps each version in a folder of its own, and links to the current one from `opt`.
public func lastingPath(for executable: URL) -> String {
    let path = executable.resolvingSymlinksInPath().path
    guard let cellar = path.range(of: "/Cellar/") else { return path }
    let parts = path[cellar.upperBound...].split(separator: "/", maxSplits: 2) // name, version, the rest
    return parts.count == 3 ? "\(path[..<cellar.lowerBound])/opt/\(parts[0])/\(parts[2])" : path
}

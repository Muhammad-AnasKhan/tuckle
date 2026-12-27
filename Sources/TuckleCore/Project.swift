import Foundation

/// The name of the project a folder belongs to: its Git repository if it has one, otherwise the folder itself.
/// A session can move after it starts, so the folder it started in only counts while it is still inside it.
public func projectName(for path: String, startedIn root: String? = nil) -> String {
    if let repository = repositoryName(for: path) { return repository }
    let folder = URL(fileURLWithPath: path).standardizedFileURL
    if let root = root.map({ URL(fileURLWithPath: $0).standardizedFileURL }), folder.path.hasPrefix(root.path + "/") {
        return root.lastPathComponent
    }
    return folder == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL ? "Home" : folder.lastPathComponent
}

private func repositoryName(for path: String) -> String? {
    var folder = URL(fileURLWithPath: path).standardizedFileURL
    let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    // A home folder kept in Git (dotfiles) isn't the project of everything inside it.
    while folder.path != "/", folder != home {
        let git = folder.appendingPathComponent(".git")
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: git.path, isDirectory: &isFolder) {
            // In a worktree, .git is a file that points into the main repository.
            if !isFolder.boolValue, let link = try? String(contentsOf: git, encoding: .utf8),
               let range = link.range(of: "/.git/worktrees/") {
                return (String(link[..<range.lowerBound]) as NSString).lastPathComponent
            }
            return folder.lastPathComponent
        }
        folder.deleteLastPathComponent()
    }
    return nil
}

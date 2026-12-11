import Foundation

/// The project folder Save changes writes into, found from the file that declares the panel,
/// like dialkit-ios's helper writes only to the project it runs in. No prompt: the inspector
/// already runs on your Mac with your permissions, and SourceSaver only changes value literals
/// in `.swift` files under this folder.
enum SourceSaveFolders {
    /// The nearest folder above `file` that is a git checkout's root, or else the nearest one
    /// that holds an Xcode project, workspace or Package.swift. Nil when neither is found
    /// below your home folder, so a stray file can't widen the scope to everything.
    static func projectRoot(for file: String, fileManager: FileManager = .default) -> URL? {
        let start = URL(fileURLWithPath: file).resolvingSymlinksInPath().standardizedFileURL
            .deletingLastPathComponent()
        let home = fileManager.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path
        var projectRoot: URL?
        var folder = start
        while folder.path != "/" && folder.path != home {
            let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
            if names.contains(".git") { return folder }
            if projectRoot == nil, names.contains(where: {
                $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") || $0 == "Package.swift"
            }) {
                projectRoot = folder
            }
            folder = folder.deletingLastPathComponent()
        }
        return projectRoot
    }
}

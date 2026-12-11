import AppKit
import Foundation

/// The folders Save changes may write into. The inspector only edits Swift files inside a
/// folder you allowed once with an Open panel, like dialkit-ios's helper only writes to the
/// project it was started in. The list is kept in the inspector's preferences.
@MainActor
enum SourceSaveFolders {
    static let defaultsKey = "dialkit.inspector.saveFolders"

    static var allowed: [URL] {
        (UserDefaults.standard.stringArray(forKey: defaultsKey) ?? [])
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// The allowed folder that holds `file`. The deepest one wins, so a project allowed
    /// inside a larger folder keeps its own scope.
    static func allowedRoot(for file: String, allowed folders: [URL]? = nil) -> URL? {
        let path = normalized(URL(fileURLWithPath: file)).path
        return (folders ?? allowed)
            .map(normalized)
            .filter { contains($0, path: path) }
            .max { $0.path.count < $1.path.count }
    }

    static func allow(_ folder: URL) {
        let path = normalized(folder).path
        var paths = UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
        guard !paths.contains(path) else { return }
        paths.append(path)
        UserDefaults.standard.set(paths, forKey: defaultsKey)
    }

    static func forgetAll() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }

    /// The folder to suggest for `file`: the nearest one above it that holds an Xcode
    /// project, workspace or Package.swift, or else a git checkout's root. Falls back to
    /// the file's own folder.
    static func suggestedRoot(for file: String, fileManager: FileManager = .default) -> URL {
        let start = normalized(URL(fileURLWithPath: file)).deletingLastPathComponent()
        let home = normalized(fileManager.homeDirectoryForCurrentUser).path
        var gitRoot: URL?
        var projectRoot: URL?
        var folder = start
        while folder.path != "/" && folder.path != home {
            let names = (try? fileManager.contentsOfDirectory(atPath: folder.path)) ?? []
            if projectRoot == nil, names.contains(where: {
                $0.hasSuffix(".xcodeproj") || $0.hasSuffix(".xcworkspace") || $0 == "Package.swift"
            }) {
                projectRoot = folder
            }
            if names.contains(".git") {
                gitRoot = folder
                break
            }
            folder = folder.deletingLastPathComponent()
        }
        return gitRoot ?? projectRoot ?? start
    }

    enum Choice {
        case allowed(URL)
        case cancelled
        case doesNotContainFile(URL)
    }

    /// Ask once which folder Save changes may write to, starting at the suggested one.
    static func ask(for file: String, panelName: String) -> Choice {
        let suggested = suggestedRoot(for: file)
        let panel = NSOpenPanel()
        panel.title = "Allow Save Changes"
        panel.message = "Choose the project folder Dialkit macOS may save “\(panelName)” values into. "
            + "It only changes value literals in Swift files inside this folder."
        panel.prompt = "Allow"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = suggested
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let folder = panel.url else { return .cancelled }
        guard allowedRoot(for: file, allowed: [folder]) != nil else { return .doesNotContainFile(folder) }
        allow(folder)
        return .allowed(normalized(folder))
    }

    private static func normalized(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }

    private static func contains(_ folder: URL, path: String) -> Bool {
        let root = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
        return path.hasPrefix(root)
    }
}

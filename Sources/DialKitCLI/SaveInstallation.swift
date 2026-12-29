import CryptoKit
import Foundation
import DialkitmacOSProtocol

struct SaveInstallation {
    let registry: DialKitSaveRegistry
    init(registry: DialKitSaveRegistry = .init()) { self.registry = registry }

    private func credentialURL(_ project: URL, target: String) -> URL {
        let hash = SHA256.hash(data: Data(project.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return registry.directory.appendingPathComponent("Build/\(hash)-\(target).json")
    }

    func enable(_ options: InstallOptions) throws -> String {
        let project = URL(fileURLWithPath: options.projectPath).resolvingSymlinksInPath().standardizedFileURL
        let file = project.appendingPathComponent("project.pbxproj")
        guard project.pathExtension == "xcodeproj", file.resolvingSymlinksInPath().path == file.path else {
            throw CLIError("Expected a local Xcode project.")
        }
        let original = try Data(contentsOf: file)
        let (target, updated) = try Self.addBuildPhase(original, target: options.targetName)
        let grant = try DialKitSaveGrant(project: project, target: target,
                                         additionalRoots: options.sourceRoots.map { URL(fileURLWithPath: $0) })
        let local = credentialURL(project, target: target)
        guard (try Data(contentsOf: file)) == original else { throw CLIError("Project changed during installation. Try again.") }
        if updated != original { try updated.write(to: file, options: .atomic) }
        _ = try registry.revoke(project: project, target: target)
        try DialKitSaveRegistry.write(grant.credential, to: local)
        try registry.register(grant)
        return "Enabled Save changes for \(options.targetName). Rebuild in Debug.\nAllowed source folders:\n" +
            grant.roots.map { "  " + $0.path }.joined(separator: "\n")
    }

    func revoke(_ arguments: [String]) throws -> String {
        guard arguments.count == 2, arguments[0] == "--project", !arguments[1].isEmpty else {
            throw CLIError("Usage: swift run dialkit uninstall-save --project MyApp.xcodeproj")
        }
        let project = URL(fileURLWithPath: arguments[1]).resolvingSymlinksInPath().standardizedFileURL
        let targets = try registry.revoke(project: project)
        for target in targets where Self.validID(target) {
            let url = credentialURL(project, target: target)
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
        return "Revoked Save changes for \(targets.count) target(s). The shared build phase stays available for other developers."
    }

    private static func validID(_ value: String) -> Bool {
        value.count == 24 && value.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// Patch only the selected target's phase list and the objects dictionary.
    /// Validate the entire parsed result to preserve all other project settings.
    static func addBuildPhase(_ data: Data, target name: String) throws -> (String, Data) {
        let error = CLIError("Unsupported Xcode project layout. No project changes made.")
        func plist(_ data: Data) throws -> [String: Any] {
            guard let value = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw error }
            return value
        }
        var expected = try plist(data)
        guard var objects = expected["objects"] as? [String: [String: Any]] else { throw error }
        let matches = objects.filter { $0.value["isa"] as? String == "PBXNativeTarget" && $0.value["name"] as? String == name }
        guard matches.count == 1, let (target, original) = matches.first, validID(target),
              original["productType"] as? String == "com.apple.product-type.application",
              let phases = original["buildPhases"] as? [String] else { throw error }
        let phaseName = "DialKit Debug Save"
        let script = """
        set -eu
        umask 077
        hash="$(printf '%s' "$PROJECT_FILE_PATH" | /usr/bin/shasum -a 256)"
        key="$HOME/Library/Application Support/DialKit/Save/Build/${hash%% *}-\(target).json"
        if [ "$CONFIGURATION" = Debug ] && [ "$ACTION" != install ] && [ -f "$key" ] && [ ! -L "$key" ]; then
          /bin/cat "$key" > "$SCRIPT_OUTPUT_FILE_0"
        else
          /bin/rm -f "$SCRIPT_OUTPUT_FILE_0"
        fi
        """
        for phase in phases where objects[phase]?["name"] as? String == phaseName {
            guard objects[phase]?["shellScript"] as? String == script else { throw error }
            return (target, data)
        }
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24))
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        let phase = """
        {
        \t\t\tisa = PBXShellScriptBuildPhase;
        \t\t\talwaysOutOfDate = 1;
        \t\t\tbuildActionMask = 2147483647;
        \t\t\tfiles = ();
        \t\t\tinputPaths = ();
        \t\t\tname = "\(phaseName)";
        \t\t\toutputPaths = ("$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/DialKitSave.json",);
        \t\t\trunOnlyForDeploymentPostprocessing = 0;
        \t\t\tshellPath = /bin/sh;
        \t\t\tshellScript = "\(escaped)";
        \t\t}
        """
        guard var text = String(data: data, encoding: .utf8),
              let list = text.range(of: #"(?m)^\s*"# + target + #"(?:\s*/\*[^\n]*?\*/)?\s*=\s*\{\s*isa\s*=\s*PBXNativeTarget;[^{}]*?buildPhases\s*=\s*\("#, options: .regularExpression)
        else { throw error }
        text.insert(contentsOf: "\n\t\t\t\t\(id) /* \(phaseName) */,", at: list.upperBound)
        guard let start = text.range(of: #"\bobjects\s*=\s*\{"#, options: .regularExpression) else { throw error }
        text.insert(contentsOf: "\n\t\t\(id) /* \(phaseName) */ = \(phase);", at: start.upperBound)
        let updated = Data(text.utf8)
        objects[target]?["buildPhases"] = [id] + phases
        objects[id] = try plist(Data(phase.utf8))
        expected["objects"] = objects
        guard try NSDictionary(dictionary: expected).isEqual(to: plist(updated)) else { throw error }
        return (target, updated)
    }
}

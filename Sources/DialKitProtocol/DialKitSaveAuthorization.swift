import CryptoKit
import Foundation

/// Only this credential goes in the locally built Debug app. The writer's
/// allowed directories are never loaded from the bundle or the network.
package struct DialKitSaveCredential: Codable, Sendable {
    package let id: UUID
    private let secret: Data

    package init() {
        self.id = UUID()
        self.secret = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    package static func bundled() -> Self? {
        #if DEBUG
        guard let url = Bundle.main.url(forResource: "DialKitSave", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let value = try? JSONDecoder().decode(Self.self, from: data),
              value.secret.count == 32 else { return nil }
        return value
        #else
        return nil
        #endif
    }

    private func message(_ challenge: UUID, _ payload: Data) -> Data {
        Data("DialKit.Save.v1/\(id)/\(challenge)/".utf8) + payload
    }

    package func proof(_ challenge: UUID, payload: Data = Data()) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: message(challenge, payload), using: SymmetricKey(data: secret)))
    }

    package func verifies(_ proof: Data, challenge: UUID, payload: Data = Data()) -> Bool {
        secret.count == 32 && proof.count == 32 &&
            HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: message(challenge, payload), using: SymmetricKey(data: secret))
    }
}

/// Authenticate the original encoded bytes, including the destination and
/// fresh request ID, without relying on JSON dictionary ordering.
package struct DialKitSavePayload: Codable {
    package let requestID: UUID
    package let panelID: UUID
    package let site: DialKitSourceSite
    package let edits: [DialKitSourceEdit]

    package init(requestID: UUID, panelID: UUID, site: DialKitSourceSite, edits: [DialKitSourceEdit]) {
        self.requestID = requestID
        self.panelID = panelID
        self.site = site
        self.edits = edits
    }
}

#if os(macOS)
/// Pin both location and identity. A replacement checkout at the same path
/// does not inherit the original's grant.
package struct DialKitSaveDirectory: Codable, Equatable, Sendable {
    package let path: String
    private let device: dev_t
    private let inode: ino_t
    private let created: time_t
    private let nanos: Int

    package init(_ url: URL) throws {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        var info = stat()
        guard path != "/", path != home, !home.hasPrefix(path + "/"),
              lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: path])
        }
        self.path = path
        device = info.st_dev
        inode = info.st_ino
        created = info.st_birthtimespec.tv_sec
        nanos = info.st_birthtimespec.tv_nsec
    }

    package var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    package var isCurrent: Bool { (try? Self(url)) == self }
}

package struct DialKitSaveGrant: Codable, Sendable {
    package let project: DialKitSaveDirectory
    package let target: String
    package let roots: [DialKitSaveDirectory]
    package let credential: DialKitSaveCredential

    package init(project: URL, target: String, additionalRoots: [URL]) throws {
        self.project = try DialKitSaveDirectory(project)
        self.target = target
        self.credential = DialKitSaveCredential()
        var roots = [try DialKitSaveDirectory(self.project.url.deletingLastPathComponent())]
        for url in additionalRoots {
            let root = try DialKitSaveDirectory(url)
            if !roots.contains(root) { roots.append(root) }
        }
        self.roots = roots
    }

    package var isCurrent: Bool { project.isCurrent && roots.allSatisfy(\.isCurrent) }
}

package struct DialKitSaveRegistry: Sendable {
    package let directory: URL

    package init(directory: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/DialKit/Save")) {
        self.directory = directory
    }

    package func file(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".json") }

    package func read(_ id: UUID) -> DialKitSaveGrant? {
        guard let data = try? Data(contentsOf: file(id)),
              let grant = try? JSONDecoder().decode(DialKitSaveGrant.self, from: data),
              grant.credential.id == id else { return nil }
        return grant
    }

    package func register(_ grant: DialKitSaveGrant) throws {
        try Self.write(grant, to: file(grant.credential.id))
    }

    package static func write(_ value: some Encodable, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard folder.resolvingSymlinksInPath().path == folder.standardizedFileURL.path else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    package func revoke(project: URL, target: String? = nil) throws -> [String] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return [] }
        var targets = [String]()
        for url in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            guard url.pathExtension == "json", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let grant = read(id), grant.project.path == project.path,
                  target == nil || grant.target == target else { continue }
            try manager.removeItem(at: file(id))
            targets.append(grant.target)
        }
        return targets
    }
}
#endif

import Foundation
import DialkitmacOSProtocol
import DialkitmacOSSourceSave
import os

/// A single authenticated connection / Preview activation. A background save
/// retains its original session, never a pointer to the next connection's grant.
final class SourceSaveSession: Sendable {
    let challenge: UUID
    private let grant: DialKitSaveGrant
    private let registry: DialKitSaveRegistry
    private let active = OSAllocatedUnfairLock(initialState: true)

    init?(registry: DialKitSaveRegistry, id: UUID, challenge: UUID, proof: Data) {
        guard let grant = registry.read(id),
              grant.credential.verifies(proof, challenge: challenge),
              grant.isCurrent else { return nil }
        self.challenge = challenge
        self.grant = grant
        self.registry = registry
    }

    func invalidate() { active.withLock { $0 = false } }

    var isCurrent: Bool {
        guard active.withLock({ $0 }),
              let stored = registry.read(grant.credential.id),
              stored.project == grant.project, stored.roots == grant.roots, stored.target == grant.target,
              stored.credential.verifies(grant.credential.proof(challenge), challenge: challenge),
              grant.isCurrent else { return false }
        return active.withLock { $0 }
    }

    func apply(_ request: SourceSaveRequest) -> SourceSaver.Outcome {
        SourceSaver(grant: grant, authorized: { self.isCurrent }).apply(request)
    }

    func validate(_ data: Data, proof: Data) -> DialKitSavePayload? {
        guard grant.credential.verifies(proof, challenge: challenge, payload: data) else { return nil }
        return try? JSONDecoder().decode(DialKitSavePayload.self, from: data)
    }
}

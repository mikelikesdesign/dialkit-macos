import CryptoKit
import Darwin
import Foundation
import Network
import Security

/// A fresh key for one inspector listener. Only the public protocol label goes on the wire.
package struct DialKitSessionKey: Sendable {
    private let bytes: Data
    private static let identity = Data("dialkit-v1".utf8)
    private static let suite = tls_ciphersuite_t(rawValue: UInt16(TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256))!

    package init() {
        bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    package func parameters() -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let key = bytes.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Self.identity.withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, key as __DispatchData, identity as __DispatchData)
        // Network.framework's ECDHE-PSK suite uses TLS 1.2. Require the shared
        // key on every connection, including reconnects after a key change.
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, Self.suite)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        sec_protocol_options_set_verify_block(options, { _, _, complete in complete(false) }, .global())
        return NWParameters(tls: tls)
    }

    package static func authenticated(_ connection: NWConnection) -> Bool {
        guard let tls = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return false }
        return sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata) == suite
    }

    // Simulator and native processes have different home and temporary directories.
    // The host's sticky temporary directory is shared. Never follow a link or
    // take a credential from another user, a non-regular file or a dead listener.
    private static func path(for port: UInt16) -> String {
        "/private/tmp/dev.dialkit.\(geteuid()).\(port).key"
    }

    package init(port: UInt16) throws {
        try self.init(reading: Self.path(for: port))
    }

    init(reading path: String) throws {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
              info.st_mode == S_IFREG | 0o600, info.st_size == 32,
              flock(fd, LOCK_SH | LOCK_NB) == -1, errno == EWOULDBLOCK else {
            throw POSIXError(.EACCES)
        }
        var data = Data(count: 32)
        guard data.withUnsafeMutableBytes({ read(fd, $0.baseAddress, $0.count) }) == 32 else { throw POSIXError(.EIO) }
        bytes = data
    }

    #if os(macOS)
    /// Publish only after binding the port. A second inspector that loses the
    /// bind race must never overwrite the running inspector's credential.
    package func publish(port: UInt16) throws -> Publication {
        let path = Self.path(for: port)
        let temporary = path + "." + UUID().uuidString
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0,
              bytes.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == bytes.count,
              rename(temporary, path) == 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            close(fd)
            unlink(temporary)
            throw error
        }
        return Publication(path: path, fd: fd)
    }

    package final class Publication {
        private let path: String
        private let fd: Int32

        fileprivate init(path: String, fd: Int32) {
            self.path = path
            self.fd = fd
        }

        deinit {
            var held = stat(), current = stat()
            if fstat(fd, &held) == 0, lstat(path, &current) == 0,
               held.st_dev == current.st_dev, held.st_ino == current.st_ino {
                unlink(path)
            }
            close(fd)
        }
    }
    #endif
}

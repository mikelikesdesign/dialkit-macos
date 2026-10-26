import Foundation

/// Copy exports travel only on request, independently of the snapshot frame limit.
public struct DialKitCopyTransfer {
    public static let chunkBytes = 64 * 1024
    public static let maximumBytes = 16 * 1024 * 1024
    private var data = Data()
    private var nextIndex = 0
    private var finished = false

    public init() {}

    public mutating func append(index: Int, chunk: Data, isLast: Bool) throws -> String? {
        guard !finished, index == nextIndex, !chunk.isEmpty,
              chunk.count <= Self.chunkBytes,
              data.count <= Self.maximumBytes - chunk.count else {
            throw DialKitCopyTransferError.invalidTransfer
        }
        data.append(chunk)
        nextIndex += 1
        guard isLast else { return nil }
        finished = true
        guard let text = String(data: data, encoding: .utf8) else {
            throw DialKitCopyTransferError.invalidTransfer
        }
        return text
    }
}

public enum DialKitCopyTransferError: Error, LocalizedError {
    case invalidTransfer
    case unavailable
    case timedOut
    case rejected(String)

    public var errorDescription: String? {
        switch self {
        case .invalidTransfer: return "The copy response was invalid or exceeded the 16 MiB limit."
        case .unavailable: return "The app is no longer connected."
        case .timedOut: return "The app did not finish copying parameters. Please try again."
        case let .rejected(reason): return reason
        }
    }
}

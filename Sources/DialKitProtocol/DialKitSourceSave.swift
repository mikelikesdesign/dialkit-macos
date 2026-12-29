import Foundation

// Save changes: the inspector writes tuned values straight into the Swift source
// that declares a panel. The agent says where the panel was declared and which
// model values differ from that code; the inspector, which runs on the Mac that
// holds the source, finds the literals and rewrites them.

/// A JSON value, used to describe model values for Save changes.
public enum DialKitJSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([DialKitJSONValue])
    case object([String: DialKitJSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([DialKitJSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: DialKitJSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    /// The JSON a Codable value encodes to, or nil if it can't be encoded.
    public init?<Value: Encodable>(encoding value: Value) {
        guard let data = try? JSONEncoder().encode(value),
              let json = try? JSONDecoder().decode(DialKitJSONValue.self, from: data) else { return nil }
        self = json
    }

    /// Decodes this JSON as a Codable value.
    public func decode<Value: Decodable>(as type: Value.Type) -> Value? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

/// Where a panel was declared in your code. Recorded automatically by `DialPanelState`.
public struct DialKitSourceSite: Codable, Equatable, Sendable {
    /// The absolute path of the Swift file that creates the panel (`#filePath`).
    public var file: String
    /// The line of the `DialPanelState(...)` call.
    public var line: Int
    /// The model's full type name, such as `MyApp.Settings.Config`.
    public var modelType: String

    public init(file: String, line: Int, modelType: String) {
        self.file = file
        self.line = line
        self.modelType = modelType
    }
}

/// One top-level model property whose value differs from your code.
public struct DialKitSourceEdit: Codable, Equatable, Sendable {
    public var key: String
    public var old: DialKitJSONValue
    public var new: DialKitJSONValue
    /// The selection at the time of the request. A save may finish after a version switch.
    package var presetID: UUID?

    public init(key: String, old: DialKitJSONValue, new: DialKitJSONValue) {
        self.key = key
        self.old = old
        self.new = new
    }
}

public enum DialKitSourceEditsError: Error, Equatable, LocalizedError {
    case unavailable
    case timedOut
    case rejected(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable: return "The app is no longer connected."
        case .timedOut: return "The app didn't answer in time."
        case let .rejected(reason): return reason
        }
    }
}

/// The top-level properties of `values` that differ from `defaults`.
/// A model that doesn't encode as a keyed object has nothing to save.
public func dialKitSourceEdits<Model: Encodable>(values: Model, defaults: Model) -> [DialKitSourceEdit] {
    guard case let .object(current)? = DialKitJSONValue(encoding: values),
          case let .object(original)? = DialKitJSONValue(encoding: defaults) else { return [] }
    return current.keys.sorted().compactMap { key in
        let new = current[key] ?? .null
        let old = original[key] ?? .null
        return new == old ? nil : DialKitSourceEdit(key: key, old: old, new: new)
    }
}

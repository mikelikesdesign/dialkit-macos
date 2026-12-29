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
    // Keep integer tokens outside Double's consecutive range exact, including
    // untouched fields when a save acknowledgement rebuilds the whole model.
    case integer(Int64)
    case unsignedInteger(UInt64)
    case string(String)
    case array([DialKitJSONValue])
    case object([String: DialKitJSONValue])

    package var isNumber: Bool {
        switch self {
        case .number, .integer, .unsignedInteger: return true
        default: return false
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            if abs(value) >= 0x1p53, let integer = try? container.decode(Int64.self) {
                self = .integer(integer)
            } else if value >= 0x1p63, let integer = try? container.decode(UInt64.self) {
                self = .unsignedInteger(integer)
            } else {
                self = .number(value)
            }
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
        case let .integer(value): try container.encode(value)
        case let .unsignedInteger(value): try container.encode(value)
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

private extension DialKitJSONValue {
    /// Overlay only the leaves that actually made it to disk.
    func copying(from new: Self, paths: [ArraySlice<String>]) -> Self {
        if paths.contains(where: \.isEmpty) { return new }
        let groups = Dictionary(grouping: paths, by: { $0.first! })
        switch (self, new) {
        case (.object(var fields), .object(let updates)):
            for (key, group) in groups {
                fields[key] = updates[key].map { value in
                    (fields[key] ?? .null).copying(from: value, paths: group.map { $0.dropFirst() })
                }
            }
            return .object(fields)
        case (.array(var values), .array(let updates)) where values.count == updates.count:
            for (key, group) in groups {
                guard let i = Int(key), values.indices.contains(i) else { continue }
                values[i] = values[i].copying(from: updates[i], paths: group.map { $0.dropFirst() })
            }
            return .array(values)
        default: return self
        }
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
    /// Relative paths in a save acknowledgement. The selected version can
    /// have different siblings than the source, including local image data.
    package var savedPaths: [[String]]?

    package func applying(to value: DialKitJSONValue) -> DialKitJSONValue {
        guard let savedPaths else { return new }
        return value.copying(from: new, paths: savedPaths.map { $0[...] })
    }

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

// The source saver skips data URLs. Preserve the marker for reporting without
// sending the image back to the inspector or crowding out unrelated edits.
package extension DialKitSourceEdit {
    var withoutImageData: Self {
        func compact(_ value: DialKitJSONValue) -> DialKitJSONValue {
            switch value {
            case let .string(s) where s.hasPrefix("data:image/"): return .string("data:image/")
            case let .object(fields): return .object(fields.mapValues(compact))
            case let .array(items): return .array(items.map(compact))
            default: return value
            }
        }
        var edit = self
        edit.old = compact(old)
        edit.new = compact(new)
        return edit
    }
}

import CoreGraphics
import Foundation
import CryptoKit

public enum DialKitConnectionDefaults {
    public static let host = "127.0.0.1"
    public static let port: UInt16 = 44777
}

public struct DialKitSessionSnapshot: Codable, Equatable, Identifiable {
    public var id: UUID
    public var appName: String
    public var panels: [DialKitPanelSnapshot]
    /// Identifies the inspector edit processed before this snapshot was captured.
    public var acknowledgedEditID: UUID?
    /// Present only for Xcode Previews. Older peers omit this metadata.
    public var previewSession: DialKitPreviewSession?
    package var saveCredentialID: UUID?

    public init(id: UUID = UUID(), appName: String, panels: [DialKitPanelSnapshot]) {
        self.id = id
        self.appName = appName
        self.panels = panels
    }
}

/// Identifies an explicit preview activation, independently of automatic retries.
public struct DialKitPreviewSession: Codable, Equatable {
    public var id: UUID
    public var appID: String
    public var startedAt: Date

    public init(id: UUID = UUID(), appID: String, startedAt: Date = Date()) {
        self.id = id
        self.appID = appID
        self.startedAt = startedAt
    }
}

public struct DialKitPanelSnapshot: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var controls: [DialKitControlSnapshot]
    public var presets: [DialKitPresetSnapshot]
    public var activePresetID: UUID?
    public var nextPresetName: String
    public var baseVersionName: String?
    public var supportsVersionGallery: Bool?
    public var supportsAppVersionOverview: Bool?
    public var supportsCopyInstructionRequests: Bool?
    /// Export generated from the current model, preserving its actual Codable keys.
    /// Older agents omit this; inspectors can export the control paths instead.
    public var copyInstructionText: String?
    /// Where the panel was declared, for Save changes. Older agents and
    /// release builds omit it; the inspector then offers only Copy.
    public var sourceSite: DialKitSourceSite?
    /// Whether any value differs from the code that declares the panel.
    public var hasSourceChanges: Bool?
    public var shortcuts: [String: String]?
    public var shortcutOptions: [String: DialShortcut]?
    public var isOpen: Bool?
    public var pathCanvases: [String: DialPathTool]?
    public var lockedPaths: Set<String>?
    public var playbackSpeed: Double?
    public var timeline: DialKitTimelineSnapshot?

    public init(
        id: UUID,
        name: String,
        controls: [DialKitControlSnapshot],
        presets: [DialKitPresetSnapshot],
        activePresetID: UUID?,
        nextPresetName: String
    ) {
        self.id = id
        self.name = name
        self.controls = controls
        self.presets = presets
        self.activePresetID = activePresetID
        self.nextPresetName = nextPresetName
    }
}

public struct DialKitPresetSnapshot: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }
}

public struct DialKitControlSnapshot: Codable, Equatable, Identifiable {
    public var path: String
    public var label: String
    public var kind: DialKitControlKind
    /// Older snapshots omit this field. Missing metadata uses exact Double matching.
    public var numericType: DialKitSliderValueType?
    public var allowGradient: Bool?
    /// Identifies a selected upload without retransmitting its data on every edit.
    public var imageID: String?

    package static func uploadID(_ dataURL: String) -> String {
        Data(SHA256.hash(data: Data(dataURL.utf8))).base64EncodedString()
    }

    public var id: String { path }

    public init(path: String, label: String, kind: DialKitControlKind, numericType: DialKitSliderValueType? = nil) {
        self.path = path
        self.label = label
        self.kind = kind
        self.numericType = numericType
    }
}

public enum DialKitSliderValueType: String, Codable {
    case double
    case float
}

public indirect enum DialKitControlKind: Codable, Equatable {
    case range(DialAxis, [Double])
    case angle(step: Double, value: Double)
    case vector([DialAxis], linked: Bool?, values: [Double])
    case anchor(String)
    case integer(DialAxis, seed: Bool, value: Int)
    case progress(duration: Double, loop: Bool, value: Double)
    case pad(DialAxis, DialAxis, initial: CGPoint, value: CGPoint)
    case path(CGSize, String)
    case image([DialKitOptionSnapshot], String)
    case monitor(range: ClosedRange<Double>?, interval: Int, decimals: Int, unit: String)
    case slider(value: Double, lowerBound: Double, upperBound: Double, step: Double, unit: String?)
    case toggle(value: Bool)
    case text(value: String, placeholder: String?)
    case color(value: String)
    case select(value: String, options: [DialKitOptionSnapshot])
    case spring(value: DialKitSpringValue)
    case transition(value: DialKitTransitionValue)
    case group(collapsed: Bool, controls: [DialKitControlSnapshot])
    case action
}

public struct DialKitOptionSnapshot: Codable, Equatable, Identifiable {
    public var value: String
    public var label: String

    public var id: String { value }

    public init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

public enum DialKitControlValue: Codable, Equatable {
    case numbers([Double])
    case number(Double)
    case integer(Int)
    case bool(Bool)
    case string(String)
    case spring(DialKitSpringValue)
    case transition(DialKitTransitionValue)

    // Keep the existing wire format whenever it can carry the exact value.
    package static func integerEdit(_ value: Int) -> Self {
        if let number = Double(exactly: value) { return .number(number) }
        return .integer(value)
    }
}

public enum DialKitSpringValue: Codable, Equatable {
    case time(duration: Double, bounce: Double)
    case physics(stiffness: Double, damping: Double, mass: Double)
}

public struct DialKitBezierValue: Codable, Equatable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    public static let standard = DialKitBezierValue(x1: 0.25, y1: 0.1, x2: 0.25, y2: 1)
}

public enum DialKitTransitionValue: Codable, Equatable {
    case easing(duration: Double, bezier: DialKitBezierValue)
    case spring(DialKitSpringValue)
}

public struct DialKitCaptureFrame: Codable, Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public struct DialKitTimelineSnapshot: Codable, Equatable {
    public var clips: DialKitJSONValue
    public var time: Double
    public var duration: Double
    public var isPlaying: Bool

    package init(clips: DialKitJSONValue, time: Double, duration: Double, isPlaying: Bool) {
        self.clips = clips
        self.time = time
        self.duration = duration
        self.isPlaying = isPlaying
    }
}

public enum DialPathTool: String, Codable { case off, edit, draw }

public struct DialShortcut: Codable, Equatable {
    public enum Modifier: String, Codable { case option, shift, command }
    public enum Interaction: String, Codable { case scroll, drag, move, scrollOnly }
    public enum Mode: String, Codable { case fine, normal, coarse }

    public let key: String
    public let modifier: Modifier?
    public let interaction: Interaction
    public let mode: Mode

    public init(_ key: String = "", modifier: Modifier? = nil, interaction: Interaction = .scroll, mode: Mode = .normal) {
        self.key = key.lowercased()
        self.modifier = modifier
        self.interaction = interaction
        self.mode = mode
    }
}

public enum DialKitPanelCommand: Codable, Equatable {
    case setOpen(Bool)
    case pathTool(path: String, tool: DialPathTool)
    case lock(path: String, locked: Bool)
    case randomize(folder: String?)
    case reset(folder: String?)
    case cycleSpeed
    case play, pause, replay, seek(Double)
    case editClip(name: String, clip: DialKitJSONValue)
}

public enum DialKitAgentMessage: Codable, Equatable {
    case sample(panelID: UUID, path: String, value: Double)
    case hello(DialKitSessionSnapshot)
    case snapshot(DialKitSessionSnapshot)
    case log(String)
    case versionCaptureFrame(DialKitCaptureFrame?)
    case versionOverviewState(panelID: UUID, isPresented: Bool)
    case versionThumbnail(panelID: UUID, presetID: UUID?, data: Data?)
    case copyInstructionChunk(requestID: UUID, index: Int, data: Data, isLast: Bool)
    case copyInstructionFailed(requestID: UUID, reason: String)
    case saveProof(Data)
    case signedSourceEdits(payload: Data, proof: Data)
    case sourceEdits(requestID: UUID, edits: [DialKitSourceEdit])
    case sourceEditsFailed(requestID: UUID, reason: String)
}

public enum DialKitInspectorMessage: Codable, Equatable {
    case panelCommand(panelID: UUID, command: DialKitPanelCommand)
    case requestSample(panelID: UUID, path: String)
    case imageChunk(panelID: UUID, path: String, index: Int, data: Data, isLast: Bool)
    case requestSnapshot
    case requestCopyInstruction(panelID: UUID, requestID: UUID)
    /// Copy only the given top-level keys, such as the values Save changes couldn't write.
    case requestKeyedCopyInstruction(panelID: UUID, requestID: UUID, keys: [String])
    /// Ask for the values that differ from code, to write them into the source.
    case saveChallenge(UUID)
    case requestSourceEdits(panelID: UUID, requestID: UUID)
    /// The inspector wrote these values into the source; they are the code's values now.
    case markSourceSaved(panelID: UUID, edits: [DialKitSourceEdit])
    case setVersionOverview(panelID: UUID, isPresented: Bool, dark: Bool)
    case requestVersionThumbnails(panelID: UUID)
    case captureVersionThumbnail(panelID: UUID)
    case renameVersion(panelID: UUID, presetID: UUID?, name: String)
    case setControlValue(panelID: UUID, path: String, value: DialKitControlValue, editID: UUID? = nil)
    case setMotionComponent(panelID: UUID, path: String, component: DialKitMotionComponent, editID: UUID? = nil)
    case triggerAction(panelID: UUID, path: String)
    case savePreset(panelID: UUID, name: String)
    case loadPreset(panelID: UUID, presetID: UUID)
    case clearActivePreset(panelID: UUID)
    case deletePreset(panelID: UUID, presetID: UUID)
}

public enum DialKitWireCodec {
    private static let newline = UInt8(10)
    public static let maximumFrameBytes = 1024 * 1024

    public static func encode<Message: Encodable>(_ message: Message) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(message)
        guard data.count <= maximumFrameBytes else { throw DialKitWireError.frameTooLarge }
        data.append(newline)
        return data
    }

    /// Decodes complete frames independently. Malformed frames are reported and
    /// skipped without losing valid neighbours; incomplete frames remain buffered.
    public static func decodeAvailableMessages<Message: Decodable>(
        from buffer: inout Data,
        as type: Message.Type,
        onDecodingError: (Error) -> Void = { _ in }
    ) throws -> [Message] {
        var messages: [Message] = []
        let decoder = JSONDecoder()

        while let newlineIndex = buffer.firstIndex(of: newline) {
            let line = buffer[..<newlineIndex]
            guard line.count <= maximumFrameBytes else {
                buffer.removeAll()
                throw DialKitWireError.frameTooLarge
            }
            buffer.removeSubrange(...newlineIndex)

            guard !line.isEmpty else {
                continue
            }

            do {
                let message = try decoder.decode(Message.self, from: Data(line))
                if let agentMessage = message as? DialKitAgentMessage {
                    switch agentMessage {
                    case let .hello(snapshot), let .snapshot(snapshot):
                        guard snapshot.panels.allSatisfy({ $0.controls.allSatisfy { $0.kind.isValid } }) else {
                            throw DialKitWireError.invalidSnapshot
                        }
                    case .sample, .log, .versionThumbnail, .versionOverviewState, .versionCaptureFrame,
                         .copyInstructionChunk, .copyInstructionFailed,
                         .sourceEdits, .sourceEditsFailed, .saveProof, .signedSourceEdits: break
                    }
                }
                messages.append(message)
            } catch {
                onDecodingError(error)
            }
        }

        guard buffer.count <= maximumFrameBytes else {
            buffer.removeAll()
            throw DialKitWireError.frameTooLarge
        }

        return messages
    }
}

public enum DialKitWireError: Error, Equatable, LocalizedError {
    case frameTooLarge
    case invalidSnapshot

    public var errorDescription: String? {
        switch self {
        case .frameTooLarge: return "DialKit message exceeds the 1 MiB size limit."
        case .invalidSnapshot: return "DialKit snapshot contains invalid control parameters."
        }
    }
}

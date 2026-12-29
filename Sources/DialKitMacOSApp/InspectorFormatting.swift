import Foundation
import DialkitmacOSProtocol

enum InspectorMotionParameters {
    static let stiffnessRange = 1.0...1000.0
    static let stiffnessStep = 1.0
}

func formatted(_ value: Double, step: Double, unit: String?) -> String {
    DialNumber.format(value, step: step) + (unit ?? "")
}

/// Progress uses thousandths in the model and tenths of a percent in the slider.
/// Convert through whole ticks so 0.979 never displays as 97.89999999999999%.
enum DialProgressScale {
    static func percent(_ fraction: Double) -> Double {
        (fraction * 1_000).rounded() / 10
    }

    static func fraction(_ percent: Double) -> Double {
        (percent * 10).rounded() / 1_000
    }
}

/// Return a validated value or the current value so invalid drafts visibly revert
/// on both Return and focus loss.
enum InspectorDraft {
    static func color(_ draft: String, fallback: String) -> String {
        var normalized = draft.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !normalized.hasPrefix("#") { normalized = "#" + normalized }
        let pattern = "^#([0-9A-F]{3,4}|[0-9A-F]{6}|[0-9A-F]{8})$"
        return normalized.range(of: pattern, options: .regularExpression) != nil
            ? normalized : fallback.uppercased()
    }

    static func bezier(_ draft: String, fallback: DialKitBezierValue) -> DialKitBezierValue {
        let parts = draft.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return fallback }
        let values = parts.compactMap { DialNumber.parse(String($0)) }
        guard values.count == 4, (0...1).contains(values[0]), (0...1).contains(values[2]) else {
            return fallback
        }
        return DialKitBezierValue(x1: values[0], y1: values[1], x2: values[2], y2: values[3])
    }
}

func copyInstructionText(for panel: DialKitPanelSnapshot) -> String {
    if let instruction = panel.copyInstructionText, !instruction.isEmpty {
        return instruction
    }

    // Older agents provide only control snapshots. Keep their stable paths and
    // raw values; display labels, rounded strings, and units aren't code defaults.
    let values = copyValues(for: panel.controls)
    guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]),
          let json = String(data: data, encoding: .utf8) else { return "" }
    return DialKitCopyInstruction.make(panelName: panel.name, valuesJSON: json)
}

private func copyValues(for controls: [DialKitControlSnapshot]) -> [String: Any] {
    var values: [String: Any] = [:]
    for control in controls {
        switch control.kind {
        case let .group(_, children):
            values.merge(copyValues(for: children)) { _, new in new }
        case let .slider(value, _, _, _, _):
            values[control.path] = value
        case let .toggle(value):
            values[control.path] = value
        case let .text(value, _), let .color(value), let .select(value, _):
            values[control.path] = value
        case let .spring(value):
            values[control.path] = copyJSON(value)
        case let .transition(value):
            values[control.path] = copyJSON(value)
        case let .range(_, v), let .vector(_, _, v): values[control.path] = v
        case let .angle(_, v), let .progress(_, _, v): values[control.path] = v
        case let .integer(_, _, v): values[control.path] = v
        case let .pad(_, _, _, v): values[control.path] = [v.x, v.y]
        case let .anchor(v), let .path(_, v), let .image(_, v): values[control.path] = v
        case .monitor, .action:
            break
        }
    }
    return values
}

private func copyJSON<Value: Encodable>(_ value: Value) -> Any? {
    guard let data = try? JSONEncoder().encode(value) else { return nil }
    return try? JSONSerialization.jsonObject(with: data)
}

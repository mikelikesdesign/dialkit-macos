import CoreGraphics
import Foundation
import DialkitmacOSProtocol

package struct DialResolvedControl: Identifiable {
    package let path: String
    package let label: String
    package let kind: DialResolvedControlKind

    package init(path: String, label: String, kind: DialResolvedControlKind) {
        self.path = path
        self.label = label
        self.kind = kind
    }

    package var id: String {
        switch kind {
        case let .group(group):
            return "\(path)|group|\(group.collapsed)"
        default:
            return path
        }
    }
}

package indirect enum DialResolvedControlKind {
    case range(DialAxis, DialBinding<[Double]>)
    case angle(Double, DialBinding<Double>)
    case vector([DialAxis], Bool?, DialBinding<[Double]>)
    case anchor(DialBinding<String>)
    case integer(DialAxis, seed: Bool, DialBinding<Int>)
    case progress(duration: Double, loop: Bool, DialBinding<Double>)
    case pad(DialAxis, DialAxis, CGPoint, DialBinding<CGPoint>)
    case path(CGSize, DialBinding<String>)
    case image([DialOption], DialBinding<String>)
    case monitor(DialMonitor)
    case slider(DialResolvedSlider)
    case toggle(DialResolvedToggle)
    case text(DialResolvedText)
    case color(DialResolvedColor)
    case select(DialResolvedSelect)
    case spring(DialResolvedSpring)
    case transition(DialResolvedTransition)
    case group(DialResolvedGroup)
    case action(DialResolvedAction)
}

package struct DialResolvedSlider {
    package let range: ClosedRange<Double>
    package let step: Double
    package let unit: String?
    package let numericType: DialKitSliderValueType
    package let get: () -> Double
    package let set: (Double) -> Void

    package init(range: ClosedRange<Double>, step: Double, unit: String?, numericType: DialKitSliderValueType = .double, get: @escaping () -> Double, set: @escaping (Double) -> Void) {
        self.range = range
        self.step = step
        self.unit = unit
        self.numericType = numericType
        self.get = get
        self.set = set
    }
}

package struct DialResolvedToggle {
    package let get: () -> Bool
    package let set: (Bool) -> Void

    package init(get: @escaping () -> Bool, set: @escaping (Bool) -> Void) {
        self.get = get
        self.set = set
    }
}

package struct DialResolvedText {
    package let placeholder: String?
    package let get: () -> String
    package let set: (String) -> Void

    package init(placeholder: String?, get: @escaping () -> String, set: @escaping (String) -> Void) {
        self.placeholder = placeholder
        self.get = get
        self.set = set
    }
}

package struct DialResolvedColor {
    package var allowGradient = true
    package let get: () -> String
    package let set: (String) -> Void

    package init(get: @escaping () -> String, set: @escaping (String) -> Void) {
        self.get = get
        self.set = set
    }
}

package struct DialResolvedSelect {
    package let options: [DialOption]
    package let get: () -> String
    package let set: (String) -> Void

    package init(options: [DialOption], get: @escaping () -> String, set: @escaping (String) -> Void) {
        self.options = options
        self.get = get
        self.set = set
    }
}

package struct DialResolvedSpring {
    package let get: () -> DialSpring
    package let set: (DialSpring) -> Void

    package init(get: @escaping () -> DialSpring, set: @escaping (DialSpring) -> Void) {
        self.get = get
        self.set = set
    }
}

package struct DialResolvedTransition {
    package let get: () -> DialTransition
    package let set: (DialTransition) -> Void

    package init(get: @escaping () -> DialTransition, set: @escaping (DialTransition) -> Void) {
        self.get = get
        self.set = set
    }
}

package struct DialResolvedGroup {
    package let collapsed: Bool
    package let children: [DialResolvedControl]

    package init(collapsed: Bool, children: [DialResolvedControl]) {
        self.collapsed = collapsed
        self.children = children
    }
}

package struct DialResolvedAction {
    package let trigger: () -> Void

    package init(trigger: @escaping () -> Void) {
        self.trigger = trigger
    }
}

package struct DialBinding<Value> {
    package let get: () -> Value
    package let set: (Value) -> Void
    let baseline: Value
}

struct DialEditContext<Model> {
    let defaults: Model
    let baseline: Model

    func field<Value>(_ key: KeyPath<Model, Value>) -> DialEditContext<Value> {
        .init(defaults: defaults[keyPath: key], baseline: baseline[keyPath: key])
    }
}

// Keep the key path and validation together. The UI, controller, reconfiguration
// and batch tools all use the same typed field.
struct DialField<Model> {
    let path: String
    let label: String
    let rangeKey: WritableKeyPath<Model, [Double]>?
    let matches: (Model) -> (Model) -> Bool
    let normalize: (inout Model, Model) -> Void
    let validateAssignment: Bool
    let assign: (inout Model, Any, DialEditContext<Model>) -> Bool
    let reset: (inout Model, Model, Set<String>) -> Void
    let randomize: ((inout Model, Model) -> Void)?
    let resolve:
        (@escaping () -> Model, @escaping (@escaping (inout Model) -> Bool) -> Void, DialEditContext<Model>) -> DialResolvedControlKind
}

indirect enum DialControlNode<Model> {
    case field(DialField<Model>)
    case group(String, String, Bool, [DialControlNode<Model>])
    case action(String, String)
    case monitor(String, String, DialMonitor)

    func fields(prefix: String = "") -> [(String, DialField<Model>)] {
        switch self {
        case let .field(field): return [(dialResolvedPath(prefix: prefix, path: field.path), field)]
        case let .group(path, _, _, children):
            return children.flatMap { $0.fields(prefix: dialResolvedPath(prefix: prefix, path: path)) }
        default: return []
        }
    }

    func normalize(current: inout Model, fallback: Model, assignment: Bool = false) {
        for (_, field) in fields() where !assignment || field.validateAssignment {
            field.normalize(&current, fallback)
        }
    }

    func resolve(state: DialPanelState<Model>, prefix: String = "") -> DialResolvedControl
    where Model: Codable & Equatable {
        func full(_ path: String) -> String { dialResolvedPath(prefix: prefix, path: path) }
        switch self {
        case let .field(field):
            let path = full(field.path)
            let kind = field.resolve(
                { state.values },
                { edit in
                    state.edit(path: path, edit)
                }, state.editContext)
            return .init(path: path, label: field.label, kind: kind)
        case let .group(path, label, collapsed, children):
            let items = children.map { $0.resolve(state: state, prefix: full(path)) }
            return .init(path: full(path), label: label, kind: .group(.init(collapsed: collapsed, children: items)))
        case let .action(path, label):
            return .init(path: full(path), label: label, kind: .action(.init { state.triggerAction(path: full(path)) }))
        case let .monitor(path, label, spec):
            return .init(path: full(path), label: label, kind: .monitor(spec))
        }
    }
}

public struct DialControl<Model> {
    let node: DialControlNode<Model>

    static func field<Value: Equatable>(
        _ path: String, _ key: WritableKeyPath<Model, Value>, _ label: String?,
        rangeKey: WritableKeyPath<Model, [Double]>? = nil,
        normalize: @escaping (Value, Value) -> Value? = { value, _ in value },
        normalizeEdit: ((Value, Value, DialEditContext<Value>) -> Value?)? = nil,
        fallbackValue: ((Value) -> Value)? = nil, validateAssignment: Bool = false,
        random: ((Value, Value) -> Value)? = nil,
        resolve: @escaping (DialBinding<Value>, Value) -> DialResolvedControlKind
    ) -> Self {
        func write(_ model: inout Model, _ value: Value, _ context: DialEditContext<Value>) -> Bool {
            let current = model[keyPath: key]
            let candidate: Value?
            if let normalizeEdit { candidate = normalizeEdit(value, current, context) }
            else { candidate = normalize(value, context.defaults) }
            guard let valid = candidate, valid != current else { return false }
            model[keyPath: key] = valid
            return true
        }
        return Self(
            node: .field(
                DialField(
                    path: path, label: label ?? dialFormattedLabel(path), rangeKey: rangeKey,
                    matches: { model in
                        let captured = model[keyPath: key]
                        return { $0[keyPath: key] == captured }
                    },
                    normalize: { model, fallback in
                        let initial = fallback[keyPath: key]
                        model[keyPath: key] = normalize(model[keyPath: key], initial) ?? fallbackValue?(initial) ?? initial
                    },
                    validateAssignment: validateAssignment,
                    assign: { model, raw, context in
                        let value: Value?
                        if let int = raw as? Int, Value.self == Double.self {
                            value = Double(int) as? Value
                        } else if let numbers = raw as? [Int], Value.self == [Double].self {
                            value = numbers.map(Double.init) as? Value
                        } else {
                            value = raw as? Value
                        }
                        guard let value else { return false }
                        return write(&model, value, context.field(key))
                    },
                    reset: { model, defaults, locks in
                        guard !locks.isEmpty, Value.self == DialSpring.self || Value.self == DialTransition.self else {
                            model[keyPath: key] = defaults[keyPath: key]
                            return
                        }
                        let current = model[keyPath: key], initial = defaults[keyPath: key]
                        if let old = current as? DialTransition, let fresh = initial as? DialTransition,
                            let result = old.resetting(to: fresh, locks: locks) as? Value
                        {
                            model[keyPath: key] = result
                        }
                        if let old = current as? DialSpring, let fresh = initial as? DialSpring,
                            case let .spring(result) = DialTransition.spring(old).resetting(
                                to: .spring(fresh), locks: locks),
                            let value = result as? Value
                        {
                            model[keyPath: key] = value
                        }
                    },
                    randomize: random.map { generate in
                        { model, defaults in
                            let initial = defaults[keyPath: key]
                            let value = generate(model[keyPath: key], initial)
                            _ = write(&model, value, .init(defaults: initial, baseline: initial))
                        }
                    },
                    resolve: { read, edit, context in
                        let field = context.field(key)
                        return resolve(
                            .init(
                                get: { read()[keyPath: key] },
                                set: { value in
                                    edit { write(&$0, value, field) }
                                }, baseline: field.baseline), field.defaults)
                    }
                )))
    }

    /// Infer bounds from the declared value, keeping them stable as it changes.
    public static func slider<Value: DialNumericValue>(
        _ path: String, keyPath: WritableKeyPath<Model, Value>, label: String? = nil, unit: String? = nil
    ) -> Self {
        func axis(_ initial: Value) -> DialAxis {
            let value = initial.dialDoubleValue
            if !value.isFinite || !(value * 3).isFinite { return DialAxis(0...1) }
            if value < 0 { return DialAxis((3 * value)...(-3 * value), step: 1) }
            let step = value <= 1 ? 0.01 : value <= 10 ? 0.1 : value <= 100 ? 1.0 : 10.0
            return DialAxis(0...(value <= 1 ? 1 : value * 3), step: Value.self == Int.self ? max(1, step) : step)
        }
        // Inferred limits guide edits, but a new default must not quantize
        // stored versions. Keep the original selection reachable during a drag.
        func editAxis(_ initial: Value, _ baseline: Value, _ current: Value) -> DialAxis {
            let limits = axis(initial)
            let lower = min(limits.range.lowerBound, baseline.dialDoubleValue, current.dialDoubleValue)
            let upper = max(limits.range.upperBound, baseline.dialDoubleValue, current.dialDoubleValue)
            return DialAxis(lower...upper, step: limits.step)
        }
        return field(
            path, keyPath, label,
            normalize: { value, _ in value.dialDoubleValue.isFinite ? value : nil },
            normalizeEdit: { value, current, context in
                guard value.dialDoubleValue.isFinite else { return nil }
                if value == context.defaults || value == context.baseline { return value }
                let limits = editAxis(context.defaults, context.baseline, current)
                return Value(dialDoubleValue: limits.snap(value.dialDoubleValue))
            }, random: { _, initial in Value(dialDoubleValue: axis(initial).sample()) }
        ) { binding, initial in
            let limits = editAxis(initial, binding.baseline, binding.get())
            return .slider(
                .init(
                    range: limits.range, step: limits.step, unit: unit, numericType: Value.self == Float.self ? .float : .double,
                    get: { binding.get().dialDoubleValue },
                    set: { if $0.isFinite { binding.set(Value(dialDoubleValue: $0)) } }))
        }
    }

    public static func slider<Value: DialNumericValue>(
        _ path: String, keyPath: WritableKeyPath<Model, Value>, label: String? = nil,
        range: ClosedRange<Value>, step: Value? = nil, unit: String? = nil
    ) -> Self {
        // Preserve Float's intended decimal precision when describing a stepped
        // control. Promoting its binary representation to Double adds digits
        // that were never present in the model's value or step.
        func decimalValue(_ value: Value) -> Double {
            if let float = value as? Float, let decimal = Double(String(float)) { return decimal }
            return value.dialDoubleValue
        }
        let doubleRange = decimalValue(range.lowerBound)...decimalValue(range.upperBound)
        var doubleStep = step.map(decimalValue) ?? dialInferredStep(for: doubleRange)
        if Value.self == Int.self {
            // Integer models cannot acknowledge fractional slider values.
            doubleStep = max(1, doubleStep)
        }
        func snap(_ value: Value) -> Value {
            let number = doubleStep > 0 ? decimalValue(value) : value.dialDoubleValue
            let rounded = dialRound(number, step: doubleStep, within: doubleRange)
            if range.contains(value), number == rounded { return value }
            return min(max(Value(dialDoubleValue: rounded), range.lowerBound), range.upperBound)
        }
        return field(path, keyPath, label, normalize: { value, _ in snap(value) },
                     random: { current, _ in
                         guard (doubleRange.upperBound - doubleRange.lowerBound).isFinite else { return current }
                         return Value(dialDoubleValue: Double.random(in: doubleRange))
                     }) { binding, _ in
            .slider(.init(range: doubleRange, step: doubleStep, unit: unit,
                          numericType: Value.self == Float.self ? .float : .double,
                          get: { doubleStep > 0 ? decimalValue(binding.get()) : binding.get().dialDoubleValue },
                          set: { number in
                              guard number.isFinite, binding.get().dialDoubleValue != number else { return }
                              let rounded = dialRound(number, step: doubleStep, within: doubleRange)
                              binding.set(Value(dialDoubleValue: rounded))
                          }))
        }
    }

    public static func toggle(_ path: String, keyPath: WritableKeyPath<Model, Bool>, label: String? = nil) -> Self {
        field(path, keyPath, label, random: { _, _ in Bool.random() }) { value, _ in
            .toggle(.init(get: value.get, set: value.set))
        }
    }

    public static func text(
        _ path: String, keyPath: WritableKeyPath<Model, String>, label: String? = nil,
        placeholder: String? = nil
    ) -> Self {
        field(path, keyPath, label) { value, _ in .text(.init(placeholder: placeholder, get: value.get, set: value.set)) }
    }

    public static func color(
        _ path: String, keyPath: WritableKeyPath<Model, String>, label: String? = nil,
        allowGradient: Bool = true
    ) -> Self {
        field(
            path, keyPath, label,
            normalize: { value, _ in
                guard let fill = DialFill(value), allowGradient || fill.mode == .solid else { return nil }
                return value
            },
            random: { current, _ in
                DialFill(current)?.randomized() ?? "#7AD8EC"
            }
        ) { value, _ in
            var color = DialResolvedColor(get: value.get, set: value.set)
            color.allowGradient = allowGradient
            return .color(color)
        }
    }

    public static func select(
        _ path: String, keyPath: WritableKeyPath<Model, String>, label: String? = nil,
        options: [DialOption]
    ) -> Self {
        field(
            path, keyPath, label,
            normalize: { value, _ in
                options.contains { $0.value == value } ? value : nil
            }, fallbackValue: { value in
                options.contains { $0.value == value } ? value : options.first?.value ?? value
            }, random: { current, _ in options.randomElement()?.value ?? current }
        ) { value, _ in
            .select(.init(options: options, get: value.get, set: value.set))
        }
    }

    public static func select(
        _ path: String, keyPath: WritableKeyPath<Model, String>, label: String? = nil,
        options: [String]
    ) -> Self {
        select(path, keyPath: keyPath, label: label, options: options.map { DialOption($0) })
    }

    public static func spring(_ path: String, keyPath: WritableKeyPath<Model, DialSpring>, label: String? = nil) -> Self {
        field(path, keyPath, label,
              normalize: { value, _ in DialKitSpringValue(value).isValid ? value : nil },
              fallbackValue: { DialKitSpringValue($0).isValid ? $0 : .default },
              validateAssignment: true) { value, _ in .spring(.init(get: value.get, set: value.set)) }
    }

    public static func transition(_ path: String, keyPath: WritableKeyPath<Model, DialTransition>, label: String? = nil)
        -> Self
    {
        field(path, keyPath, label,
              normalize: { value, _ in DialKitTransitionValue(value).isValid ? value : nil },
              fallbackValue: { DialKitTransitionValue($0).isValid ? $0 : .default },
              validateAssignment: true) { value, _ in .transition(.init(get: value.get, set: value.set)) }
    }

    public static func group(_ path: String, label: String? = nil, collapsed: Bool = false, children: [Self]) -> Self {
        Self(node: .group(path, label ?? dialFormattedLabel(path), collapsed, children.map(\.node)))
    }

    public static func action(_ path: String, label: String? = nil) -> Self {
        Self(node: .action(path, label ?? dialFormattedLabel(path)))
    }
}

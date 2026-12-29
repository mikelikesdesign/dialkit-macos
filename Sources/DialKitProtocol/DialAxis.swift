import Foundation

public struct DialAxis: Equatable, Codable {
    public let range: ClosedRange<Double>
    public let step: Double
    public let unit: String?
    public let label: String?
    private var exactIntegers: DialIntegerAxis?

    package init(integers: DialIntegerAxis, unit: String?) {
        self.init(Double(integers.range.lowerBound)...Double(integers.range.upperBound),
                  step: Double(integers.step), unit: unit)
        exactIntegers = integers
    }

    package var integers: DialIntegerAxis {
        if let exactIntegers { return exactIntegers }
        // Older snapshots only include floating-point bounds.
        func bound(_ value: Double) -> Int {
            if value >= Double(Int.max) { return Int.max }
            if value <= Double(Int.min) { return Int.min }
            return value.isFinite ? Int(value) : 0
        }
        return DialIntegerAxis(range: bound(range.lowerBound)...bound(range.upperBound), step: max(1, bound(step)))
    }

    public init(_ range: ClosedRange<Double> = -1...1, step: Double? = nil, unit: String? = nil, label: String? = nil) {
        self.range = range
        let increment = step ?? (range.upperBound - range.lowerBound) / 200
        self.step = increment.isFinite && increment > 0 ? increment : 0.01
        self.unit = unit
        self.label = label
    }

    package func snap(_ value: Double) -> Double {
        DialNumber.round(value, step: step, within: range)
    }

    package func sample() -> Double {
        guard (range.upperBound - range.lowerBound).isFinite else { return 0 }
        return snap(.random(in: range))
    }

    package var isValid: Bool {
        (range.upperBound - range.lowerBound).isFinite && step.isFinite && step > 0 && (exactIntegers?.step ?? 1) > 0
    }
}

package struct DialIntegerAxis: Equatable, Codable {
    package let range: ClosedRange<Int>
    package let step: Int

    package init(range: ClosedRange<Int>, step: Int) {
        self.range = range
        self.step = max(1, step)
    }

    package func snap(_ value: Int) -> Int {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        guard step > 1 else { return clamped }
        // The nonnegative distance can span the entire unsigned range.
        let offset = UInt(bitPattern: clamped &- range.lowerBound)
        let remainder = Int(offset % UInt(step))
        let up = step - remainder
        if remainder < up { return clamped - remainder }
        let (rounded, overflow) = clamped.addingReportingOverflow(up)
        return overflow ? range.upperBound : min(rounded, range.upperBound)
    }

    package func adjusted(_ value: Int, steps: Int) -> Int {
        let start = min(max(value, range.lowerBound), range.upperBound)
        let limit = steps < 0 ? range.lowerBound : range.upperBound
        let distance = UInt(bitPattern: steps < 0 ? start &- limit : limit &- start)
        let (delta, overflow) = steps.magnitude.multipliedReportingOverflow(by: UInt(step))
        guard !overflow, delta < distance else { return snap(limit) }
        return snap(steps < 0 ? start &- Int(bitPattern: delta) : start &+ Int(bitPattern: delta))
    }

    package func roll(excluding value: Int) -> Int {
        guard range.lowerBound < range.upperBound else { return range.lowerBound }
        guard range.contains(value) else { return Int.random(in: range) }
        let roll = Int.random(in: range.lowerBound..<range.upperBound)
        return roll >= value ? roll + 1 : roll
    }
}

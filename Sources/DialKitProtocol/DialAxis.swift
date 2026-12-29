import Foundation

public struct DialAxis: Equatable, Codable {
    public let range: ClosedRange<Double>
    public let step: Double
    public let unit: String?
    public let label: String?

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
        (range.upperBound - range.lowerBound).isFinite && step.isFinite && step > 0
    }
}

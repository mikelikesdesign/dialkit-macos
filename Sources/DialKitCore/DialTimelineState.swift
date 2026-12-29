import Combine
import DialkitmacOSProtocol
import Foundation

public struct DialStep: Equatable, Codable {
    public var duration: Double
    public var to: [String: Double]
    public var transition: DialTransition?

    package func length(inheriting fallback: DialTransition) -> Double {
        let curve = transition ?? fallback
        return curve.isPhysics ? curve.timelineDuration : max(0.001, duration)
    }

    package mutating func resize(to seconds: Double) {
        let next = max(0.001, seconds)
        if let curve = transition, curve.timelineDuration == duration, !curve.isPhysics {
            transition = curve.retimed(to: next)
        }
        duration = next
    }

    public init(duration: Double, to: [String: Double], transition: DialTransition? = nil) {
        self.duration = duration
        self.to = to
        self.transition = transition
    }
}

public struct DialTrack: Equatable, Codable {
    public var delay: Double
    public var from: Double
    public var steps: [DialStep]

    /// Steps use "value" as the property name for this scalar track.
    public init(delay: Double = 0, from: Double, steps: [DialStep]) {
        self.delay = delay
        self.from = from
        self.steps = steps
    }

    public init(delay: Double = 0, from: Double, to: Double, duration: Double, transition: DialTransition? = nil) {
        self.init(delay: delay, from: from, steps: [.init(duration: duration, to: ["value": to], transition: transition)])
    }

    public var length: Double { length(inheriting: .default) }

    func length(inheriting transition: DialTransition) -> Double {
        steps.reduce(0) { $0 + $1.length(inheriting: transition) }
    }
}

public struct DialClip: Equatable, Codable {
    public var at: Double
    public var duration: Double
    public var from: [String: Double]
    public var to: [String: Double]
    public var transition: DialTransition
    public var loop: Bool
    public var steps: [DialStep]
    public var props: [String: DialTrack]

    public init(
        at: Double = 0, duration: Double? = nil, from: [String: Double] = [:], to: [String: Double] = [:],
        transition: DialTransition = .spring(.time(duration: 0.5, bounce: 0.2)), loop: Bool = false,
        steps: [DialStep] = [], props: [String: DialTrack] = [:]
    ) {
        self.at = max(0, at)
        self.duration = max(0.001, duration ?? transition.timelineDuration)
        self.from = from
        self.to = to
        self.transition = transition
        self.loop = loop
        self.steps = steps
        self.props = props
    }

    public var length: Double {
        if !props.isEmpty {
            return max(0.001, props.values.map { $0.delay + $0.length(inheriting: transition) }.max() ?? 0)
        }
        if !steps.isEmpty { return steps.reduce(0) { $0 + $1.length(inheriting: transition) } }
        return transition.isPhysics ? transition.timelineDuration : max(0.001, duration)
    }

    package var physicsTimed: Bool {
        if !props.isEmpty {
            return props.values.contains { track in track.steps.contains { ($0.transition ?? transition).isPhysics } }
        }
        return steps.isEmpty ? transition.isPhysics : steps.contains { ($0.transition ?? transition).isPhysics }
    }

    package var isValid: Bool {
        func valid(_ steps: [DialStep]) -> Bool {
            steps.allSatisfy { step in
                step.duration > 0 && (step.transition.map { DialKitTransitionValue($0).isValid } ?? true)
            }
        }
        guard props.isEmpty || (steps.isEmpty && from.isEmpty && to.isEmpty) else { return false }
        return at >= 0 && duration > 0 && (at + length).isFinite && DialKitTransitionValue(transition).isValid
            && valid(steps) && props.values.allSatisfy { $0.delay >= 0 && valid($0.steps) }
    }

    package mutating func resize(to newLength: Double) {
        guard !physicsTimed, newLength.isFinite else { return }
        let ratio = max(0.01, newLength) / length
        if steps.isEmpty && props.isEmpty {
            if transition.timelineDuration == duration { transition = transition.retimed(to: duration * ratio) }
            duration *= ratio
        }
        for i in steps.indices { steps[i].resize(to: steps[i].duration * ratio) }
        for key in props.keys {
            guard var track = props[key] else { continue }
            track.delay *= ratio
            for i in track.steps.indices { track.steps[i].resize(to: track.steps[i].duration * ratio) }
            props[key] = track
        }
    }

    public func sample(at time: Double, wrapped: Double = 0, ended: Bool = false) -> DialClipSample {
        let elapsed = time - at + (loop ? wrapped : 0)
        let timelineTime = time + (loop ? wrapped : 0)
        func phase(delay: Double = 0, length: Double) -> Double {
            let t = elapsed - delay
            // Compare in timeline coordinates before subtracting offsets, which
            // can round a completed spring just below its final fraction.
            if (!loop || ended) && time >= at + (delay + length) { return length }
            guard t > 0, length > 0 else { return 0 }
            guard loop && !ended else { return min(t, length) }
            let remainder = t.truncatingRemainder(dividingBy: length)
            // Offset subtraction can put an exact boundary on either side of
            // the wrap. Only snap within the rounding error of the time inputs.
            let tolerance = min(length / 4, time.ulp + at.ulp + wrapped.ulp + delay.ulp + t.ulp)
            return min(remainder, length - remainder) <= tolerance ? 0 : remainder
        }
        let local = phase(length: length)
        var start = from, end = to, index = 0
        var current: [String: Double]
        if !props.isEmpty {
            start = [:]
            end = [:]
            current = [:]
            for (key, track) in props {
                let t = phase(delay: track.delay, length: track.length(inheriting: transition))
                let result = sequence(track.steps, start: ["value": track.from], time: t,
                                      timelineTime: timelineTime, delay: track.delay, cycle: max(0, elapsed - track.delay - t))
                start[key] = track.from
                end[key] = result.end["value"]
                current[key] = result.current["value"]
            }
        } else if !steps.isEmpty {
            let result = sequence(steps, start: from, time: local, timelineTime: timelineTime,
                                  delay: 0, cycle: max(0, elapsed - local))
            current = result.current
            end = result.end
            index = result.index
        } else {
            current = interpolate(from, to, transition.fraction(local / length))
        }
        let done = loop ? ended : local >= length
        return .init(
            at: at, duration: length, started: elapsed >= 0, active: elapsed >= 0 && !done,
            done: done, progress: local / length, step: index, from: start, to: end, current: current,
            loop: loop, transition: steps.isEmpty && props.isEmpty ? transition.retimed(to: length) : nil)
    }

    private func sequence(_ steps: [DialStep], start: [String: Double], time: Double,
                          timelineTime: Double, delay: Double, cycle: Double)
        -> (current: [String: Double], end: [String: Double], index: Int)
    {
        var offset = 0.0, previous = start, current = start, index = 0
        var local = time
        for (i, step) in steps.enumerated() {
            let duration = step.length(inheriting: transition)
            // Accumulate boundaries in the same order as length(inheriting:).
            let end = offset + duration
            // Subtracting a start or delay can put an exact step boundary
            // just inside the preceding spring. Keep adjacent frames distinct.
            if i > 0, timelineTime == at + (delay + (cycle + offset)) { local = offset }
            if local >= offset {
                if local < end {
                    let fraction = (step.transition ?? transition).fraction((local - offset) / duration)
                    current = interpolate(previous, step.to, fraction)
                }
                index = i
            }
            previous.merge(step.to) { _, next in next }
            offset = end
        }
        return (local >= offset ? previous : current, previous, index)
    }

    private func interpolate(_ start: [String: Double], _ end: [String: Double], _ fraction: Double) -> [String: Double] {
        start.merging(end) { a, b in a + fraction * (b - a) }
    }
}

public struct DialClipSample: Equatable {
    public let at, duration: Double
    public let started, active, done: Bool
    public let progress: Double
    public let step: Int
    public let from, to, current: [String: Double]
    public let loop: Bool
    public let transition: DialTransition?
    public var animate: [String: Double] { started ? to : from }
}

extension DialTransition {
    package var isPhysics: Bool {
        if case .spring(.physics) = self { return true }
        return false
    }

    package func retimed(to duration: Double) -> Self {
        switch self {
        case .easing(_, let bezier): return .easing(duration: duration, bezier: bezier)
        case .spring(.time(_, let bounce)): return .spring(.time(duration: duration, bounce: bounce))
        case .spring(.physics): return self
        }
    }

    package var timelineDuration: Double {
        switch self {
        case .easing(let duration, _), .spring(.time(let duration, _)): return duration
        case .spring(let spring):
            let physics = spring.resolvedPhysics
            let omega = sqrt(physics.stiffness / physics.mass)
            let decay = physics.damping / (2 * physics.mass)
            let rate = decay > omega ? decay - sqrt(decay * decay - omega * omega) : decay
            return min(60, 6 / max(0.001, rate))
        }
    }

    func fraction(_ t: Double) -> Double {
        guard t > 0 && t < 1 else { return t <= 0 ? 0 : 1 }
        switch self {
        case let .easing(_, curve):
            func coordinate(_ a: Double, _ b: Double, _ u: Double) -> Double {
                let v = 1 - u
                return 3 * v * v * u * a + 3 * v * u * u * b + u * u * u
            }
            var lo = 0.0, hi = 1.0
            for _ in 0..<20 {
                let mid = (lo + hi) / 2
                if coordinate(curve.x1, curve.x2, mid) < t { lo = mid } else { hi = mid }
            }
            return coordinate(curve.y1, curve.y2, (lo + hi) / 2)
        case let .spring(spring):
            let physics = spring.resolvedPhysics
            let w = sqrt(physics.stiffness / physics.mass)
            let z = physics.damping / (2 * physics.mass * w)
            let x: Double
            switch spring {
            case .time: x = t * 2 * .pi
            case .physics: x = t * timelineDuration * w
            }
            if abs(z - 1) < 0.0001 { return 1 - exp(-x) * (1 + x) }
            let d = sqrt(abs(1 - z * z))
            if z < 1 { return 1 - exp(-z * x) * (cos(d * x) + z / d * sin(d * x)) }
            return 1 - ((z + d) * exp((-z + d) * x) - (z - d) * exp((-z - d) * x)) / (2 * d)
        }
    }
}

@MainActor public final class DialTimelineState: ObservableObject {
    public let panel: DialPanelState<[String: DialClip]>
    public var clips: [String: DialClip] {
        get { panel.values }
        set { panel.values = newValue }
    }
    @Published public private(set) var time = 0.0 {
        didSet { panel.panelBox.objectWillChange.send() }
    }
    @Published public private(set) var isPlaying = false {
        didSet { panel.panelBox.objectWillChange.send() }
    }
    @Published public var loopFrom: Double?
    @Published public var minimumDuration: Double {
        didSet { clampPlayhead(to: duration) }
    }
    private var wrapped = 0.0
    private var task: Task<Void, Never>?
    private var subscription: AnyCancellable?
    private var clipsSubscription: AnyCancellable?

    #if DEBUG
        public convenience init(
            id: UUID = UUID(), name: String, clips: [String: DialClip], duration: Double = 0, loopFrom: Double? = nil,
            autoplay: Bool = true, persistKey: String? = nil, persistPresets: Bool = true,
            storage: UserDefaults = .standard, defaultCollapsed: Bool = false, sourceFile: String = #filePath, sourceLine: Int = #line
        ) {
            self.init(id, name, clips, duration, loopFrom, autoplay, persistKey, persistPresets,
                      storage, defaultCollapsed, (sourceFile, sourceLine))
        }
    #else
        public convenience init(
            id: UUID = UUID(), name: String, clips: [String: DialClip], duration: Double = 0, loopFrom: Double? = nil,
            autoplay: Bool = true, persistKey: String? = nil, persistPresets: Bool = true,
            storage: UserDefaults = .standard, defaultCollapsed: Bool = false, sourceFile: String = #fileID, sourceLine: Int = #line
        ) {
            self.init(id, name, clips, duration, loopFrom, autoplay, persistKey, persistPresets,
                      storage, defaultCollapsed, (sourceFile, sourceLine))
        }
    #endif

    private init(
        _ id: UUID, _ name: String, _ clips: [String: DialClip], _ duration: Double, _ loopFrom: Double?,
        _ autoplay: Bool, _ persistKey: String?, _ persistPresets: Bool, _ storage: UserDefaults,
        _ defaultCollapsed: Bool, _ site: (file: String, line: Int)
    ) {
        panel = DialPanelState(
            id: id, name: name, initial: clips, controls: [], persistKey: persistKey,
            persistPresets: persistPresets, storage: storage, defaultCollapsed: defaultCollapsed,
            sourceFile: site.file, sourceLine: site.line)
        minimumDuration = duration
        self.loopFrom = loopFrom
        subscription = panel.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        // Combine delivers the incoming clips before panel.values changes.
        clipsSubscription = panel.$values.sink { [weak self] clips in
            guard let self else { return }
            self.clampPlayhead(to: self.duration(for: clips))
        }
        panel.panelBox.timelineProvider = { [weak self] in
            guard let self, let clips = DialKitJSONValue(encoding: self.clips) else { return nil }
            return .init(clips: clips, time: self.time, duration: self.duration, isPlaying: self.isPlaying)
        }
        panel.panelBox.timelineCommand = { [weak self] command in
            guard let self else { return }
            switch command {
            case .play: self.play()
            case .pause: self.pause()
            case .replay: self.replay()
            case let .seek(time): self.seek(time)
            case let .editClip(key, data):
                guard self.clips[key] != nil, let clip = data.decode(as: DialClip.self),
                      clip.isValid else { return }
                self.clips[key] = clip
            default: break
            }
        }
        if autoplay { play() }
    }

    deinit { task?.cancel() }

    private func duration(for clips: [String: DialClip]) -> Double {
        clips.values.reduce(max(0.01, minimumDuration)) { max($0, $1.at + $1.length) }
    }

    private func clampPlayhead(to end: Double) {
        guard time > end else { return }
        wrapped = 0
        time = end
    }

    public var duration: Double { duration(for: clips) }
    public subscript(_ key: String) -> DialClipSample? {
        clips[key]?.sample(at: time, wrapped: wrapped, ended: time >= duration)
    }

    public func seek(_ seconds: Double) {
        wrapped = 0
        time = min(duration, max(0, seconds))
    }

    public func replay() { seek(0); play() }
    public func pause() { task?.cancel(); task = nil; isPlaying = false }

    public func play() {
        guard !isPlaying else { return }
        if time >= duration { seek(0) }
        isPlaying = true
        task = Task { [weak self] in
            var previous = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                let now = ProcessInfo.processInfo.systemUptime
                guard let self else { return }
                self.advance(now - previous)
                previous = now
            }
        }
    }

    func advance(_ delta: Double) {
        let next = time + delta * DialPlayback.shared.speed
        let end = duration
        if next < end {
            time = next
        } else if let start = loopFrom, (0..<end).contains(start) {
            let window = end - start
            let overshoot = (next - end).truncatingRemainder(dividingBy: window)
            wrapped += next - start - overshoot
            time = start + overshoot
        } else {
            time = end; pause()
        }
    }
}

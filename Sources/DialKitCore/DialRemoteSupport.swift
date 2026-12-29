import CoreGraphics
import Foundation
import DialkitmacOSProtocol

package extension AnyDialPanelBox {
    var remoteSnapshot: DialKitPanelSnapshot {
        var uploads: [String: (url: String, id: String)] = [:]
        func identify(_ path: String, _ url: String) -> String {
            let id = currentUploads[path].flatMap { $0.url == url ? $0.id : nil } ?? DialKitControlSnapshot.uploadID(url)
            uploads[path] = (url, id)
            return id
        }
        var snapshot = DialKitPanelSnapshot(
            id: id,
            name: name,
            controls: controls.map { DialKitControlSnapshot(resolved: $0, identify: identify) },
            presets: presets.map { DialKitPresetSnapshot(id: $0.id, name: $0.name) },
            activePresetID: activePresetID,
            nextPresetName: nextPresetName
        )
        currentUploads = uploads
        snapshot.lockedPaths = locks()
        snapshot.isOpen = openState()
        snapshot.shortcutOptions = shortcutOptions.isEmpty ? nil : shortcutOptions
        let paths = canvases()
        snapshot.pathCanvases = paths.isEmpty ? nil : paths
        snapshot.shortcuts = shortcuts.isEmpty ? nil : shortcuts
        snapshot.playbackSpeed = DialPlayback.shared.speed
        snapshot.timeline = timelineProvider?()
        snapshot.baseVersionName = baseVersionName
        snapshot.supportsVersionGallery = true
        snapshot.supportsAppVersionOverview = true
        snapshot.supportsCopyInstructionRequests = true
        if let site = sourceSite {
            snapshot.sourceSite = site
            snapshot.hasSourceChanges = hasSourceChanges
        }
        return snapshot
    }

    func setRemoteControlValue(path: String, value: DialKitControlValue) -> Bool {
        guard !locks().contains(path) else { return false }
        return applyRemoteControlValue(in: controls, path: path, value: value)
    }

    func setUploadedImage(path: String, url: String) {
        guard !locks().contains(path) else { return }
        func apply(_ controls: [DialResolvedControl]) {
            for control in controls {
                if control.path == path, case let .image(_, field) = control.kind {
                    field.set(url)
                    return
                }
                if case let .group(group) = control.kind { apply(group.children) }
            }
        }
        apply(controls)
    }

    func perform(_ command: DialKitPanelCommand) { panelCommand?(command) }

    func sample(path: String) -> Double? {
        func find(_ controls: [DialResolvedControl]) -> Double? {
            for control in controls {
                if control.path == path, case let .monitor(spec) = control.kind {
                    let value = spec.read()
                    return value.isFinite ? value : nil
                }
                if case let .group(group) = control.kind, let value = find(group.children) { return value }
            }
            return nil
        }
        return find(controls)
    }

    func triggerRemoteAction(path: String) -> Bool {
        performRemoteAction(in: controls, path: path)
    }

    func setRemoteMotionComponent(path: String, component: DialKitMotionComponent) -> Bool {
        guard !locks().contains(path) else { return false }
        return applyMotionComponent(in: controls, path: path, component: component)
    }
}

private extension DialKitControlSnapshot {
    init(resolved control: DialResolvedControl, identify: (String, String) -> String) {
        let numericType: DialKitSliderValueType?
        if case let .slider(slider) = control.kind { numericType = slider.numericType }
        else { numericType = nil }
        self.init(
            path: control.path,
            label: control.label,
            kind: DialKitControlKind(resolved: control.kind, identify: identify),
            numericType: numericType
        )
        if case let .image(_, binding) = control.kind, binding.get().hasPrefix("data:image/") {
            imageID = identify(control.path, binding.get())
        }
        if case let .color(color) = control.kind { allowGradient = color.allowGradient }
    }
}

private extension DialKitControlKind {
    init(resolved kind: DialResolvedControlKind, identify: (String, String) -> String) {
        switch kind {
        case let .range(axis, value): self = .range(axis, value.get())
        case let .angle(step, value): self = .angle(step: step, value: value.get())
        case let .vector(axes, linked, value): self = .vector(axes, linked: linked, values: value.get())
        case let .anchor(value): self = .anchor(value.get())
        case let .integer(axis, seed, value): self = .integer(axis, seed: seed, value: value.get())
        case let .progress(duration, loop, value): self = .progress(duration: duration, loop: loop, value: value.get())
        case let .pad(x, y, initial, value): self = .pad(x, y, initial: initial, value: value.get())
        case let .path(size, value): self = .path(size, value.get())
        case let .image(options, value):
            // Full uploads travel once in chunks. Keep them out of every subsequent snapshot.
            let current = value.get()
            self = .image(options.map { .init(value: $0.value, label: $0.label) },
                          current.hasPrefix("data:image/") ? "data:image/" : current)
        case let .monitor(spec):
            self = .monitor(range: spec.range, interval: spec.interval, decimals: spec.decimals, unit: spec.unit)
        case let .slider(slider):
            self = .slider(
                value: slider.get(),
                lowerBound: slider.range.lowerBound,
                upperBound: slider.range.upperBound,
                step: slider.step,
                unit: slider.unit
            )
        case let .toggle(toggle):
            self = .toggle(value: toggle.get())
        case let .text(text):
            self = .text(value: text.get(), placeholder: text.placeholder)
        case let .color(color):
            self = .color(value: color.get())
        case let .select(select):
            self = .select(
                value: select.get(),
                options: select.options.map { DialKitOptionSnapshot(value: $0.value, label: $0.label) }
            )
        case let .spring(spring):
            self = .spring(value: DialKitSpringValue(spring.get()))
        case let .transition(transition):
            self = .transition(value: DialKitTransitionValue(transition.get()))
        case let .group(group):
            self = .group(
                collapsed: group.collapsed,
                controls: group.children.map { DialKitControlSnapshot(resolved: $0, identify: identify) }
            )
        case .action:
            self = .action
        }
    }
}

extension DialKitSpringValue {
    init(_ spring: DialSpring) {
        switch spring {
        case let .time(duration, bounce):
            self = .time(duration: duration, bounce: bounce)
        case let .physics(stiffness, damping, mass):
            self = .physics(stiffness: stiffness, damping: damping, mass: mass)
        }
    }
}

private extension DialSpring {
    init(_ value: DialKitSpringValue) {
        switch value {
        case let .time(duration, bounce):
            self = .time(duration: duration, bounce: bounce)
        case let .physics(stiffness, damping, mass):
            self = .physics(stiffness: stiffness, damping: damping, mass: mass)
        }
    }
}

private extension DialKitBezierValue {
    init(_ bezier: DialBezier) {
        self.init(x1: bezier.x1, y1: bezier.y1, x2: bezier.x2, y2: bezier.y2)
    }
}

private extension DialBezier {
    init(_ value: DialKitBezierValue) {
        self.init(x1: value.x1, y1: value.y1, x2: value.x2, y2: value.y2)
    }
}

package extension DialKitTransitionValue {
    init(_ transition: DialTransition) {
        switch transition {
        case let .easing(duration, bezier):
            self = .easing(duration: duration, bezier: DialKitBezierValue(bezier))
        case let .spring(spring):
            self = .spring(DialKitSpringValue(spring))
        }
    }
}

package extension DialTransition {
    init(_ value: DialKitTransitionValue) {
        switch value {
        case let .easing(duration, bezier):
            self = .easing(duration: duration, bezier: DialBezier(bezier))
        case let .spring(spring):
            self = .spring(DialSpring(spring))
        }
    }
}

private func applyRemoteControlValue(
    in controls: [DialResolvedControl],
    path: String,
    value: DialKitControlValue
) -> Bool {
    for control in controls {
        if control.path == path {
            return setRemoteControlValue(control: control, value: value)
        }

        if case let .group(group) = control.kind,
           applyRemoteControlValue(in: group.children, path: path, value: value) {
            return true
        }
    }

    return false
}

private func setRemoteControlValue(control: DialResolvedControl, value: DialKitControlValue) -> Bool {
    switch (control.kind, value) {
    case let (.range(_, field), .numbers(values)):
        guard values.count == 2, values.allSatisfy(\.isFinite) else { return false }
        field.set(values)
        return true
    case let (.vector(axes, _, field), .numbers(values)):
        guard axes.count == values.count, values.allSatisfy(\.isFinite) else { return false }
        field.set(values)
        return true
    case let (.pad(_, _, _, field), .numbers(values)):
        guard values.count == 2, values.allSatisfy(\.isFinite) else { return false }
        field.set(CGPoint(x: values[0], y: values[1]))
        return true
    case let (.angle(_, field), .number(value)), let (.progress(_, _, field), .number(value)):
        guard value.isFinite else { return false }
        field.set(value)
        return true
    case let (.integer(_, _, field), .integer(integer)):
        field.set(integer)
        return true
    case let (.integer(_, _, field), .number(value)):
        guard let integer = Int(exactly: value) else { return false }
        field.set(integer)
        return true
    case let (.anchor(field), .string(value)):
        guard DialAnchors.positions.contains(value) else { return false }
        field.set(value)
        return true
    case let (.path(_, field), .string(value)):
        guard DialPath(value) != nil else { return false }
        field.set(value)
        return true
    case let (.image(options, field), .string(value)):
        guard value.isEmpty || options.contains(where: { $0.value == value }) || value.hasPrefix("data:image/") else { return false }
        field.set(value)
        return true
    case let (.slider(slider), .number(number)):
        slider.set(number)
        return true
    case let (.toggle(toggle), .bool(bool)):
        toggle.set(bool)
        return true
    case let (.text(text), .string(string)):
        text.set(string)
        return true
    case let (.color(color), .string(string)):
        guard let fill = DialFill(string), color.allowGradient || fill.mode == .solid else {
            return false
        }

        color.set(string)
        return true
    case let (.select(select), .string(string)):
        guard select.options.contains(where: { $0.value == string }) else {
            return false
        }

        select.set(string)
        return true
    case let (.spring(spring), .spring(value)):
        guard value.isValid else { return false }
        spring.set(DialSpring(value))
        return true
    case let (.transition(transition), .transition(value)):
        guard value.isValid else { return false }
        transition.set(DialTransition(value))
        return true
    default:
        return false
    }
}

private func applyMotionComponent(in controls: [DialResolvedControl], path: String, component: DialKitMotionComponent) -> Bool {
    for control in controls {
        if control.path == path {
            switch control.kind {
            case let .spring(spring):
                guard let next = component.applying(to: DialKitSpringValue(spring.get())) else { return false }
                spring.set(DialSpring(next))
                return true
            case let .transition(transition):
                guard let next = component.applying(to: DialKitTransitionValue(transition.get())) else { return false }
                transition.set(DialTransition(next))
                return true
            default: return false
            }
        }
        if case let .group(group) = control.kind,
           applyMotionComponent(in: group.children, path: path, component: component) {
            return true
        }
    }
    return false
}

private func performRemoteAction(in controls: [DialResolvedControl], path: String) -> Bool {
    for control in controls {
        if control.path == path,
           case let .action(action) = control.kind {
            action.trigger()
            return true
        }

        if case let .group(group) = control.kind,
           performRemoteAction(in: group.children, path: path) {
            return true
        }
    }

    return false
}

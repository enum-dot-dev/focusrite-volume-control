import ApplicationServices
import Foundation

/// A strip name repeats in each mix. Both must be identified on every operation.
nonisolated struct FC2MixerTarget: Sendable, Equatable {
    let mix: String
    let strip: String

    private static let mixes = ["Mix A", "Mix B", "Mix C", "Mix D", "Mix E", "Mix F"]

    // The monitor knob sets the physical output. Only adjust the Mac playback pair.
    static let scarlett18i20 = Self(mix: "Mix A", strip: FC2Channel.playback.rawValue)

    func controls<Node: FC2MixerElement>(in window: Node) throws -> (level: Node, mute: Node, tab: Node) {
        var strips: [Node] = []
        var selectedMixes: [Node] = []
        var mixCount = 0
        var remaining = 512

        func visit(_ parent: Node, depth: Int) throws {
            guard depth < 10, remaining > 0 else { throw FC2AccessibilityError.unexpectedValue("Mixer layout") }
            remaining -= 1
            for child in try parent.children() {
                switch try child.role() {
                case kAXGroupRole, kAXTabGroupRole, kAXScrollAreaRole:
                    let title = normalize(child.label())
                    // Inactive panels can remain in the tree alongside the selected mix.
                    if Self.mixes.contains(where: { $0.lowercased() == title }), title != normalize(mix) {
                        continue
                    }
                    if title == normalize(strip) {
                        strips.append(child)
                    } else {
                        try visit(child, depth: depth + 1)
                    }
                case kAXRadioButtonRole, kAXCheckBoxRole, kAXButtonRole:
                    let title = normalize(child.label())
                    if Self.mixes.contains(where: { $0.lowercased() == title }) {
                        mixCount += 1
                        if child.selected() { selectedMixes.append(child) }
                    }
                default:
                    break
                }
            }
        }
        try visit(window, depth: 0)
        guard mixCount > 0 else {
            throw FC2AccessibilityError.mixer("FC2 did not expose any mix selectors. Open the Mixer page and reconnect.")
        }
        guard selectedMixes.count == 1 else {
            throw FC2AccessibilityError.mixer("Could not confirm the active mix. FC2 reports \(selectedMixes.count) active selectors out of \(mixCount).")
        }
        let tab = selectedMixes[0]
        guard normalize(tab.label()) == normalize(mix) else {
            throw FC2AccessibilityError.mixer("A different mix is active. Select \(mix) in FC2 and reconnect.")
        }
        guard strips.count == 1 else {
            let detail = strips.isEmpty ? "no linked strip" : "\(strips.count) matching strips"
            throw FC2AccessibilityError.mixer("\(mix) is active. FC2 shows \(detail) for \(strip). Check the channel visibility and stereo link.")
        }
        let controls = try strips[0].children()
        func unique(_ role: String, _ label: String) throws -> Node {
            let matches = try controls.filter {
                try $0.role() == role && normalize($0.label()) == label
            }
            guard matches.count == 1 else {
                throw FC2AccessibilityError.mixer("\(mix) → \(strip) has \(matches.count) matching \(label) controls. Expected one.")
            }
            guard matches[0].enabled() else {
                throw FC2AccessibilityError.mixer("The \(label) control for \(mix) → \(strip) is disabled.")
            }
            return matches[0]
        }
        let level = try unique(kAXSliderRole, "level")
        guard level.writable() else { throw FC2AccessibilityError.mixer("The \(strip) level is read-only.") }
        return (level, try unique(kAXCheckBoxRole, "mute"), tab)
    }

    private func normalize(_ label: String?) -> String {
        (label ?? "").lowercased().replacingOccurrences(of: "–", with: "-")
            .split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "-")
    }
}

nonisolated protocol FC2MixerElement {
    func role() throws -> String
    func label() -> String?
    func children() throws -> [Self]
    func selected() -> Bool
    func enabled() -> Bool
    func writable() -> Bool
    func value() throws -> String
    func setLevel(_ db: Int) throws
    func press() throws
}

nonisolated struct FC2MixerAXElement: FC2MixerElement {
    let element: AXUIElement

    private func attribute(_ key: String) throws -> CFTypeRef {
        var result: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, key as CFString, &result)
        guard error == .success, let result else { throw FC2AccessibilityError.ax(error.rawValue) }
        return result
    }

    func role() throws -> String {
        guard let role = try attribute(kAXRoleAttribute) as? String else {
            throw FC2AccessibilityError.unexpectedValue("role")
        }
        return role
    }

    func label() -> String? {
        for key in [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute] {
            if let value = try? attribute(key) as? String, !value.isEmpty { return value }
        }
        return nil
    }

    func children() throws -> [Self] {
        guard let children = try attribute(kAXChildrenAttribute) as? [AXUIElement] else {
            throw FC2AccessibilityError.unexpectedValue("children")
        }
        return children.map(Self.init)
    }

    func selected() -> Bool {
        Self.isActive { try? attribute($0) }
    }

    // FC2 exposes Mix A as a checked checkbox (AXValue=1) even though AXSelected=0.
    // Never treat selection or keyboard focus as the checked state.
    static func isActive(_ read: (String) -> Any?) -> Bool {
        guard let role = read(kAXRoleAttribute) as? String else { return false }
        let key: String
        switch role {
        case kAXCheckBoxRole, kAXRadioButtonRole: key = kAXValueAttribute
        case kAXButtonRole: key = kAXSelectedAttribute
        default: return false
        }
        guard let raw = read(key) else { return false }
        return flag(raw) == true
    }

    func enabled() -> Bool {
        (try? Self.flag(attribute(kAXEnabledAttribute))) == true
    }

    static func flag(_ value: Any) -> Bool? {
        switch String(describing: value).lowercased() {
        case "true", "1": return true
        case "false", "0": return false
        default: return nil
        }
    }

    func writable() -> Bool {
        var result: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &result) == .success && result.boolValue
    }
}

nonisolated enum FC2MixerAction: Sendable {
    case read
    case toggleMute
    case step(Double, maximum: Double)
    case level(Double)
    case mute(Bool)
}

extension FC2MixerTarget {
    nonisolated func perform<Node: FC2MixerElement>(_ action: FC2MixerAction, in window: Node,
        checkOutput: () throws -> Void) throws -> FC2ChannelReading {
        let (level, mute, tab) = try controls(in: window)
        func reading() throws -> FC2ChannelReading {
            let raw = try level.value().lowercased().trimmingCharacters(in: .whitespaces)
            let text = raw.hasSuffix("db") ? String(raw.dropLast(2)).trimmingCharacters(in: .whitespaces) : raw
            guard let db = Double(text), (-128...6).contains(db) else {
                throw FC2AccessibilityError.mixer("Could not read the \(strip) level in dB.")
            }
            guard let muted = try FC2MixerAXElement.flag(mute.value()) else {
                throw FC2AccessibilityError.mixer("Could not read the \(strip) mute state.")
            }
            return FC2ChannelReading(volume: db, muted: muted)
        }
        let current = try reading()
        try checkOutput()
        guard tab.selected(), normalize(tab.label()) == normalize(mix) else {
            throw FC2AccessibilityError.mixer("The active mix changed. Reconnect with \(mix) selected.")
        }
        let resolved: FC2MixerAction
        switch action {
        case .toggleMute:
            resolved = .mute(!current.muted)
        case .step(let percentage, let maximum):
            if current.muted {
                if percentage <= 0 { return current }
                resolved = .mute(false)
            } else {
                if percentage < 0 && current.volume <= -127 { return current }
                if percentage > 0 && current.volume >= maximum { return current }
                resolved = .level(PlaybackCurve.step(from: current.volume, by: percentage, maximum: maximum))
            }
        default:
            resolved = action
        }
        switch resolved {
        case .read, .toggleMute, .step:
            return current
        case .level(let db):
            guard db.isFinite, (-127...6).contains(db) else { throw FC2AccessibilityError.unexpectedValue("Level") }
            try level.setLevel(Int(db.rounded()))
            let actual = try reading()
            guard actual.volume == db.rounded() else { throw FC2AccessibilityError.unexpectedValue("Level readback") }
            return actual
        case .mute(let muted):
            if current.muted == muted { return current }
            try mute.press()
            let actual = try reading()
            guard actual.muted == muted else { throw FC2AccessibilityError.unexpectedValue("Mute readback") }
            return actual
        }
    }
}

extension FC2MixerAXElement {
    nonisolated func value() throws -> String {
        String(describing: try attribute(kAXValueAttribute))
    }

    nonisolated func setLevel(_ db: Int) throws {
        let error = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, "\(db)dB" as CFString)
        guard error == .success else { throw FC2AccessibilityError.ax(error.rawValue) }
    }

    nonisolated func press() throws {
        let error = AXUIElementPerformAction(element, kAXPressAction as CFString)
        guard error == .success else { throw FC2AccessibilityError.ax(error.rawValue) }
    }
}

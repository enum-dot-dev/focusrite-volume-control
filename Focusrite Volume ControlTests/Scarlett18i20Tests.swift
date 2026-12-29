import Foundation
import Testing
@testable import Focusrite_Volume_Control

struct Scarlett18i20Tests {
    @Test func automaticallyTargetsOnlyScarlett18i20Playback() {
        let usb = AudioOutput(deviceID: 1, name: "Scarlett 18i20 USB", manufacturer: "Focusrite")
        let solo = AudioOutput(deviceID: 2, name: "Scarlett Solo", manufacturer: "Focusrite")
        let speakers = AudioOutput(deviceID: 3, name: "Built-in", manufacturer: "Apple")
        let expected = FC2MixerTarget(mix: "Mix A", strip: "Playback 1 - 2")
        #expect(AccessibilityBackend(output: usb).mixerTarget == expected)
        #expect(AccessibilityBackend(output: solo).mixerTarget == nil)
        #expect(AccessibilityBackend(output: speakers).mixerTarget == nil)
        #expect(AccessibilityBackend().mixerTarget == nil)
    }

    @Test func distinguishesScarlettOutputs() {
        let usb = AudioOutput(deviceID: 1, name: "Scarlett 18i20 USB", manufacturer: "Focusrite")
        #expect(usb.isScarlett18i20)
        #expect(AudioOutput(deviceID: 2, name: "18I20", manufacturer: "Focusrite").isScarlett18i20)
        #expect(!AudioOutput(deviceID: 3, name: "Scarlett Solo USB", manufacturer: "Focusrite").isScarlett18i20)
        #expect(!AudioOutput(deviceID: 4, name: "18i20", manufacturer: "Other").isScarlett18i20)
        #expect(!AudioOutput(deviceID: 5, name: "Scarlett 18i200", manufacturer: "").isScarlett18i20)
        #expect(usb != AudioOutput(deviceID: 6, name: usb.name, manufacturer: usb.manufacturer))
    }
}

private final class Reading {
    var text = "0"
    var writes = 0
    var deselected = false
}

private struct Control: FC2MixerElement {
    let reading = Reading()
    func value() -> String { reading.text }
    func setLevel(_ db: Int) {
        reading.text = "\(db)dB"
        reading.writes += 1
    }
    func press() {
        reading.text = reading.text == "0" ? "1" : "0"
        reading.writes += 1
    }
    let kind: String
    let title: String
    var items: [Control] = []
    var active = false
    var available = true
    var settable = true
    func role() -> String { kind }
    func label() -> String? { title }
    func children() -> [Self] { items }
    func selected() -> Bool { active && !reading.deselected }
    func enabled() -> Bool { available }
    func writable() -> Bool { settable }
}

extension Scarlett18i20Tests {
    @Test func requiresSelectedMixAndUniqueWritableStrip() throws {
        let target = FC2MixerTarget.scarlett18i20
        let tab = Control(kind: "AXRadioButton", title: "Mix A", active: true)
        let fader = Control(kind: "AXSlider", title: "Level")
        let mute = Control(kind: "AXCheckBox", title: "Mute")
        let strip = Control(kind: "AXGroup", title: "Playback 1–2", items: [mute, fader])
        let input = Control(kind: "AXGroup", title: "Analogue 1", items: [mute, fader])
        func window(_ items: [Control]) -> Control {
            Control(kind: "AXWindow", title: "Focusrite Control 2", items: [
                Control(kind: "AXGroup", title: "Mixer", items: [input] + items)
            ])
        }
        let result = try target.controls(in: window([tab, strip]))
        #expect(result.level.title == "Level")
        #expect(result.mute.title == "Mute")
        let valid = window([tab, strip])
        fader.reading.text = "-24 dB"
        #expect(try target.perform(.read, in: valid, checkOutput: {}).volume == -24)
        #expect(try target.perform(.level(-27), in: valid, checkOutput: {}).volume == -27)
        #expect(try target.perform(.mute(true), in: valid, checkOutput: {}).muted)
        #expect(try target.perform(.mute(true), in: valid, checkOutput: {}).volume == -27)
        #expect(mute.reading.writes == 1)
        #expect(fader.reading.writes == 1)
        #expect(throws: FC2AccessibilityError.self) { try target.perform(.level(.nan), in: valid, checkOutput: {}) }
        fader.reading.text = "not a level"
        #expect(throws: FC2AccessibilityError.self) { try target.perform(.mute(false), in: valid, checkOutput: {}) }
        #expect(mute.reading.writes == 1)
        fader.reading.text = "-20dB"
        var readOnly = strip
        readOnly.items[1].settable = false
        var disabled = strip
        disabled.items[0].available = false
        let other = Control(kind: "AXCheckBox", title: "Mix B", active: true)
        let inactive = Control(kind: "AXGroup", title: "Mix B", items: [strip])
        #expect(throws: FC2AccessibilityError.self) {
            try target.perform(.level(0), in: valid) { tab.reading.deselected = true }
        }
        tab.reading.deselected = false
        for items in [[tab, inactive], [tab], [strip], [other, strip], [tab, other, strip], [tab, strip, strip],
                      [tab, disabled], [tab, readOnly]] {
            #expect(throws: FC2AccessibilityError.self) { try target.perform(.level(0), in: window(items), checkOutput: {}) }
        }
        #expect(fader.reading.writes == 1)
        #expect(try target.perform(.step(6.25, maximum: 0), in: valid, checkOutput: {}).muted == false)
        #expect(try target.perform(.step(6.25, maximum: 0), in: valid, checkOutput: {}).volume > -20)
        fader.reading.text = "-42dB"
        #expect(try target.perform(.step(-6.25, maximum: 0), in: valid, checkOutput: {}).volume < -42)
        #expect(try target.perform(.toggleMute, in: valid, checkOutput: {}).muted)
    }
}

extension Scarlett18i20Tests {
    @Test func readsCheckedMixFromValueEvenWhenSelectionDisagrees() {
        // Minimal attributes from FC2 1.1250 on a Scarlett 18i20 (3rd Gen).
        var attributes: [String: Any] = ["AXRole": "AXCheckBox", "AXValue": NSNumber(value: 1),
                                         "AXSelected": NSNumber(value: 0)]
        #expect(FC2MixerAXElement.isActive { attributes[$0] })
        attributes["AXSelected"] = NSNumber(value: 1)
        attributes["AXValue"] = NSNumber(value: 0)
        #expect(!FC2MixerAXElement.isActive { attributes[$0] })
        attributes["AXValue"] = 2
        #expect(!FC2MixerAXElement.isActive { attributes[$0] })
        attributes["AXValue"] = nil
        #expect(!FC2MixerAXElement.isActive { attributes[$0] })
    }

    @Test func diagnosesMixSelectionSeparatelyFromStripLookup() throws {
        let target = FC2MixerTarget.scarlett18i20
        let tab = Control(kind: "AXCheckBox", title: "Mix A", active: true)
        let other = Control(kind: "AXCheckBox", title: "Mix B", active: true)
        let pair = Control(kind: "AXGroup", title: "Playback 1 - 2")
        func failure(_ items: [Control]) -> String {
            do {
                let window = Control(kind: "AXWindow", title: "FC2", items: items)
                _ = try target.controls(in: window)
                return "unexpected success"
            } catch {
                return String(describing: error)
            }
        }
        let failures = [
            failure([pair]), failure([tab]), failure([other, pair]),
            failure([tab, other, pair]), failure([tab, pair, pair])
        ]
        #expect(Set(failures).count == failures.count)
        let privateLabel = Control(kind: "AXGroup", title: "Private input name")
        #expect(!failure([privateLabel, pair]).contains("Private input name"))
    }
}

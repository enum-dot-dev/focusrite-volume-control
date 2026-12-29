//
//  AudioDeviceMonitor.swift
//  Focusrite Volume Control
//
//  Monitors the default audio output device using CoreAudio.
//  Detects whether a Focusrite Scarlett is the active output and
//  notifies observers when the device changes.
//

import Foundation
import CoreAudio
import Combine

/// Publish identity and profile together, including switches between two Scarlett devices.
nonisolated struct AudioOutput: Equatable {
    let deviceID: AudioDeviceID
    let name: String
    let manufacturer: String

    var isFocusrite: Bool {
        let combined = "\(name) \(manufacturer)".lowercased()
        return combined.contains("focusrite") || combined.contains("scarlett")
    }

    var isScarlett18i20: Bool {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        return isFocusrite && words.contains("18i20")
    }
}

class AudioDeviceMonitor: ObservableObject {

    @Published private(set) var output = AudioOutput(deviceID: 0, name: "Unknown", manufacturer: "")

    private var listenerBlock: AudioObjectPropertyListenerBlock?

    init() {
        refresh()
        startMonitoring()
    }

    deinit {
        stopMonitoring()
    }

    /// Re-check the current default output device
    func refresh() {
        output = Self.checkDefaultOutputDevice()
    }

    // MARK: - Device Detection

    nonisolated static func checkDefaultOutputDevice() -> AudioOutput {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil, &size, &deviceID
        ) == noErr else {
            return AudioOutput(deviceID: 0, name: "Unknown", manufacturer: "")
        }

        let name = getStringProperty(deviceID, selector: kAudioObjectPropertyName) ?? "Unknown"
        let manufacturer = getStringProperty(deviceID, selector: kAudioObjectPropertyManufacturer) ?? ""

        return AudioOutput(deviceID: deviceID, name: name, manufacturer: manufacturer)
    }

    nonisolated private static func getStringProperty(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)

        guard AudioObjectGetPropertyData(
            deviceID, &address, 0, nil, &size, &name
        ) == noErr else {
            return nil
        }

        return name as String
    }

    /// FC2 can display a different interface from the Mac default. Support the
    /// single-interface setup only, and recheck immediately before a mixer write.
    nonisolated static func isOnlyFocusriteOutput(_ expected: AudioOutput) -> Bool {
        guard expected.isScarlett18i20, expected == checkDefaultOutputDevice() else { return false }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var bytes: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &bytes) == noErr, bytes > 0 else { return false }
        var ids = [AudioDeviceID](repeating: 0, count: Int(bytes) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &bytes, &ids) == noErr,
              ids.contains(expected.deviceID) else { return false }
        for id in ids where id != expected.deviceID {
            let name = getStringProperty(id, selector: kAudioObjectPropertyName) ?? ""
            let maker = getStringProperty(id, selector: kAudioObjectPropertyManufacturer) ?? ""
            if AudioOutput(deviceID: id, name: name, manufacturer: maker).isFocusrite { return false }
        }
        return true
    }

    // MARK: - Change Monitoring

    private func startMonitoring() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
        listenerBlock = block

        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
    }

    private func stopMonitoring() {
        guard let block = listenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        listenerBlock = nil
    }
}

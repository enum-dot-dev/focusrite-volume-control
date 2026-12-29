//
//  PreferencesView.swift
//  Focusrite Volume Control
//
//  Preferences window for app settings
//

import SwiftUI

struct PreferencesView: View {
    @ObservedObject var volumeController: VolumeController
    @ObservedObject var shortcutManager = ShortcutManager.shared
    @ObservedObject var launchAtLogin = LaunchAtLoginManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
                // General Section
                VStack(alignment: .leading, spacing: 12) {
                    Text("General")
                        .font(.headline)

                    VStack(alignment: .leading, spacing: 10) {
                        // Launch at Login toggle
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Launch at Login", isOn: $launchAtLogin.isEnabled)

                            Text("Start automatically when you log in")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.leading, 20)
                        }

                        // Keep FC2 Minimized toggle with subtitle
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Keep Focusrite Control 2 Minimized", isOn: $volumeController.keepFC2Minimized)

                            Text("Keeps the app out of your way")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.leading, 20)
                        }

                        // Ensure Direct Monitor On toggle with subtitle
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Ensure Direct Monitor On", isOn: $volumeController.ensureDirectMonitorOn)
                                .disabled(volumeController.mixerTarget != nil)

                            Text(volumeController.mixerTarget == nil ? "Required for the Direct tab" : "Unused with the 18i20 mixer")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.leading, 20)
                        }

                        // Volume Step Size picker
                        VStack(alignment: .leading, spacing: 2) {
                            Picker("Volume Step Size", selection: $volumeController.volumeStepSetting) {
                                ForEach(VolumeStepSize.allCases) { size in
                                    Text(size.rawValue).tag(size)
                                }
                            }
                            .pickerStyle(.menu)

                            Text(volumeController.volumeStepSetting.description)
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.leading, 20)
                        }

                        // Allow Gain toggle with subtitle
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Allow Gain (0 to +6 dB)", isOn: $volumeController.allowGain)

                            Text("Enable volume boost above unity gain")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .padding(.leading, 20)
                        }
                    }
                }

                Divider()

            // Keyboard Shortcuts Section
            ShortcutsSectionView(supportsDirectMonitor: volumeController.mixerTarget == nil, shortcutManager: shortcutManager)

            Divider()

            // Support
            HStack(spacing: 6) {
                Image(systemName: "cup.and.saucer.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                Link("If this app saved you time, buy me a coffee",
                     destination: URL(string: "https://buymeacoffee.com/enum")!)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding()
        .frame(width: 380)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview {
    PreferencesView(volumeController: VolumeController())
}

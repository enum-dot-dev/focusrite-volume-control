import AppKit
import class SwiftUI.NSHostingView
import XCTest
@testable import Focusrite_Volume_Control

@MainActor
final class PopoverViewTests: XCTestCase {
    // A popover already open on a short status must have room for the next failure.
    // Long messages should scroll inside the same viewport.
    func testLongErrorFitsTheInitialDisconnectedPopover() {
        func size(for message: String) -> NSSize {
            let controller = VolumeController(backend: MockVolumeBackend())
            controller.statusMessage = message
            let view = PopoverView(volumeController: controller, onOpenPreferences: {})
            return NSHostingView(rootView: view).fittingSize
        }

        let initial = size(for: "Not connected")
        let failure = size(for: String(repeating: "Missing control in Mixer → Mix A → Playback 1–2.\n", count: 10) + "(-1728)")
        XCTAssertEqual(initial, failure)
    }
}

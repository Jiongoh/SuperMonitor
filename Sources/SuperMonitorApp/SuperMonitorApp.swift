import AppKit
import SuperMonitorCore
import SwiftUI

@main
@MainActor
final class SuperMonitorMain {
    static func main() {
        let app = NSApplication.shared
        // Run as an accessory floating widget app (no Dock icon clutter; accessible via floating black orb & menu bar).
        app.setActivationPolicy(.accessory)

        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: MonitorStore?
    private var controller: FloatingOrbController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = MonitorStore()
        let controller = FloatingOrbController(store: store)
        self.store = store
        self.controller = controller
        controller.show()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.stop()
    }
}

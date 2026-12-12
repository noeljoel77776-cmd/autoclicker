import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // SPM-built SwiftUI apps need this or the window never appears.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        _ = AppState.shared // registers global hotkeys
        DispatchQueue.main.async { AppState.shared.applyAlwaysOnTop() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) { AppState.shared.stopAll() }
}

@main
struct AutoClickerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup("Auto Clicker") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}

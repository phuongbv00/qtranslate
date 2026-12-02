import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // menu bar only, no Dock icon
        AppCoordinator.shared.start()
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows Settings,
    /// since a menu bar app has no other window to bring forward.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        AppCoordinator.shared.showSettings()
        return true
    }
}

@main
struct QTranslateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @ObservedObject private var coordinator = AppCoordinator.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(coordinator: coordinator, settings: coordinator.settings)
        } label: {
            MenuBarLabel()
        }

        // SwiftUI Settings scene: on macOS 26+ the system draws its toolbar tabs in Liquid Glass.
        Settings {
            SettingsSceneView(settings: coordinator.settings, coordinator: coordinator)
        }
    }
}

extension Notification.Name {
    static let qTranslateOpenSettings = Notification.Name("qTranslateOpenSettings")
}

/// The status bar icon. It is always alive, so it also relays "open Settings"
/// requests from AppKit code to SwiftUI's `openSettings` action.
private struct MenuBarLabel: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Image(systemName: "translate")
            .onReceive(NotificationCenter.default.publisher(for: .qTranslateOpenSettings)) { _ in
                openSettings()
            }
    }
}

private struct MenuContent: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var settings: SettingsStore

    var body: some View {
        Button("Translate Selection (\(settings.hotkey.displayString))") {
            Task { await coordinator.translateSelection() }
        }
        if !coordinator.hotkeyRegistered {
            Text("⚠︎ Shortcut is in use by another app")
        }
        Divider()
        Button("Settings…") { coordinator.showSettings() }
            .keyboardShortcut(",", modifiers: .command)
        Divider()
        Button("Quit qTranslate") { NSApp.terminate(nil) }
            .keyboardShortcut("q", modifiers: .command)
    }
}

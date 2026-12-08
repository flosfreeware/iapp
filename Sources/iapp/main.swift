import AppKit

@main
enum IApp {
    private static let appDelegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = appDelegate
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let launcher = LauncherController()
    private let info = SettingsWindowController()
    private var commandPressInterceptor: CommandPressInterceptor?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // no Dock icon and no menu-bar item
        commandPressInterceptor = CommandPressInterceptor(
            action: { [weak self] in self?.launcher.toggle() },
            commandDownAction: { [weak self] in self?.launcher.hideIfVisible() ?? false },
            launcherKeyAction: { [weak self] keyCode, text in
                self?.launcher.handleKey(keyCode: keyCode, text: text) ?? false
            }
        )

        if InstallationState.isFirstLaunch {
            info.showInstallation()
        } else if commandPressInterceptor?.isEnabled != true {
            info.showInfo()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            // Finder launches and opening iapp through the launcher are the
            // same macOS reopen event. Preserve iapp's settings window and
            // make the next Command search visible as the safe escape hatch.
            InvisibleSearchMode.isEnabled = false
            info.showInfo()
        }
        return true
    }
}

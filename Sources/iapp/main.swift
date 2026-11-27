import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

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
    private let info = InfoWindowController()
    private var commandPressInterceptor: CommandPressInterceptor?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // no Dock icon and no menu-bar item
        commandPressInterceptor = CommandPressInterceptor(
            action: { [weak self] in self?.launcher.toggle() },
            commandDownAction: { [weak self] in self?.launcher.hideIfVisible() ?? false }
        )

        if InstallationState.isFirstLaunch {
            info.showInstallation()
        } else if commandPressInterceptor?.isEnabled != true {
            info.showPermissions()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { info.showInfo() }
        return true
    }
}

private enum InstallationState {
    private static let installedAtKey = "installedAt"
    static var isFirstLaunch: Bool { UserDefaults.standard.object(forKey: installedAtKey) == nil }

    static var installedAt: Date {
        if let date = UserDefaults.standard.object(forKey: installedAtKey) as? Date { return date }
        let now = Date()
        UserDefaults.standard.set(now, forKey: installedAtKey)
        return now
    }
}

private final class InfoWindowController: NSWindowController {
    private var mode: InfoMode = .info
    private var closeMonitor: Any?

    func showInstallation() {
        mode = .installation
        showWindow(nil)
    }

    func showInfo() {
        mode = .info
        showWindow(nil)
    }

    func showPermissions() {
        mode = .permissions
        showWindow(nil)
    }

    override func loadWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "iapp"
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
    }

    override func showWindow(_ sender: Any?) {
        if window == nil { loadWindow() }
        guard let window else { return }
        window.contentView = NSHostingView(rootView: InfoView(mode: mode, close: { [weak self] in
            self?.close()
        }))
        if let closeMonitor { NSEvent.removeMonitor(closeMonitor) }
        closeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.modifierFlags.contains(.command), event.keyCode == UInt16(kVK_ANSI_W) else { return event }
            self?.close()
            return nil
        }
        super.showWindow(sender)
    }

    override func close() {
        if let closeMonitor { NSEvent.removeMonitor(closeMonitor) }
        closeMonitor = nil
        super.close()
    }
}

private enum InfoMode { case info, installation, permissions }

private struct InfoView: View {
    let mode: InfoMode
    let close: () -> Void
    @State private var startAtLogin = true
    @State private var loginItemError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(mode == .installation ? "Welcome to iapp" : "iapp")
                .font(.title2.weight(.semibold))

            if mode == .installation {
                Text("A quiet, instant application launcher.")
                    .foregroundStyle(.secondary)
                Text("Press and release Command on its own to open the launcher.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Open iapp at login", isOn: $startAtLogin)
                if let loginItemError {
                    Text(loginItemError).font(.caption).foregroundStyle(.red)
                }
                HStack {
                    Spacer()
                    Button("Continue") { finishInstallation() }
                        .keyboardShortcut(.defaultAction)
                }
            } else if mode == .permissions {
                Text("iapp needs keyboard permission")
                    .font(.title2.weight(.semibold))
                Text("The Command shortcut cannot start until macOS allows iapp to observe keyboard input.")
                    .foregroundStyle(.secondary)
                LabeledContent("Accessibility", value: AXIsProcessTrusted() ? "Allowed" : "Required")
                LabeledContent("Input Monitoring", value: CGPreflightListenEventAccess() ? "Allowed" : "Required")
                HStack {
                    Button("Accessibility Settings") { openPrivacyPane("Privacy_Accessibility") }
                    Button("Input Monitoring Settings") { openPrivacyPane("Privacy_ListenEvent") }
                }
                Spacer()
                Text("After enabling both, run make install-dev to restart iapp.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                LabeledContent("Contact", value: "cute.mistier5o@icloud.com")
                LabeledContent("Installed", value: InstallationState.installedAt.formatted(date: .long, time: .shortened))
                Divider()
                Spacer()
                HStack {
                    Spacer()
                    Button("Close", action: close).keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(22)
        .frame(width: 360, height: 220, alignment: .topLeading)
    }

    private func finishInstallation() {
        _ = InstallationState.installedAt
        if startAtLogin {
            do { try SMAppService.mainApp.register() }
            catch { loginItemError = "Could not enable login item: \(error.localizedDescription)"; return }
        }
        close()
    }

    private func openPrivacyPane(_ pane: String) {
        let modern = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)"
        guard let url = URL(string: modern) else { return }
        NSWorkspace.shared.open(url)
    }

}

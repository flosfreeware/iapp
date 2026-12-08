import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

enum InvisibleSearchMode {
    private static let key = "invisibleSearchMode"
    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

enum InstallationState {
    private static let installedAtKey = "installedAt"
    static var isFirstLaunch: Bool { UserDefaults.standard.object(forKey: installedAtKey) == nil }
    static var installedAt: Date {
        if let date = UserDefaults.standard.object(forKey: installedAtKey) as? Date { return date }
        let now = Date()
        UserDefaults.standard.set(now, forKey: installedAtKey)
        return now
    }
}

final class SettingsWindowController: NSWindowController {
    private var installation = false
    private var closeMonitor: Any?

    func showInstallation() {
        installation = true
        showWindow(nil)
    }

    func showInfo() {
        installation = false
        showWindow(nil)
    }

    override func loadWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "iapp"
        window.minSize = NSSize(width: 520, height: 480)
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
    }

    override func showWindow(_ sender: Any?) {
        if window == nil { loadWindow() }
        window?.contentView = NSHostingView(rootView: SettingsView(installation: installation, close: { [weak self] in self?.close() }))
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

private struct SettingsView: View {
    let installation: Bool
    let close: () -> Void
    @State private var startAtLogin = true
    @State private var invisibleSearch = InvisibleSearchMode.isEnabled
    @State private var showInvisibleConfirmation = false
    @State private var apps: [LaunchableApp] = []
    @State private var filter = ""

    private var visibleApps: [LaunchableApp] {
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return apps }
        return apps.filter { app in
            app.name.localizedCaseInsensitiveContains(query) || app.searchNames.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(installation ? "Welcome to iapp" : "iapp")
                    .font(.title2.weight(.semibold))
                Spacer()
                Text("v\(version)")
                    .foregroundStyle(.secondary)
            }

            if installation {
                Text("A quiet, instant application launcher.")
                    .foregroundStyle(.secondary)
                Toggle("Open iapp at login", isOn: $startAtLogin)
                Button("Continue") { finishInstallation() }
                    .keyboardShortcut(.defaultAction)
            }

            permissionRow("Accessibility", allowed: AXIsProcessTrusted(), pane: "Privacy_Accessibility")
            permissionRow("Input Monitoring", allowed: CGPreflightListenEventAccess(), pane: "Privacy_ListenEvent")

            Toggle("Invisible search bar", isOn: Binding(
                get: { invisibleSearch },
                set: { enabled in
                    if enabled && !invisibleSearch { showInvisibleConfirmation = true }
                    else { invisibleSearch = false; InvisibleSearchMode.isEnabled = false }
                }
            ))
            .alert("Enable invisible search bar?", isPresented: $showInvisibleConfirmation) {
                Button("Enable") { invisibleSearch = true; InvisibleSearchMode.isEnabled = true }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("The search bar will not be visible when you press Command. To make the search bar visible again, open iapp from your Applications folder.")
            }

            LabeledContent("Installed", value: InstallationState.installedAt.formatted(date: .long, time: .shortened))
            LabeledContent("Contact", value: "cute.mistier5o@icloud.com")
            Divider()

            TextField("Search applications", text: $filter)
                .textFieldStyle(.roundedBorder)

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76, maximum: 96), spacing: 14)], spacing: 16) {
                    ForEach(visibleApps, id: \.url) { app in
                        Button { open(app) } label: {
                            VStack(spacing: 6) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 42, height: 42)
                                Text(app.name)
                                    .font(.caption)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                            }
                            .opacity(app.isExcludedFromSearch ? 0.35 : 1)
                        }
                        .buttonStyle(.plain)
                        .onTapGesture(count: 2) { open(app) }
                        .help(app.isExcludedFromSearch ? "Excluded from iapp search" : app.name)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .padding(22)
        .frame(minWidth: 520, minHeight: 480, alignment: .topLeading)
        .onAppear(perform: loadApps)
    }

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    @ViewBuilder
    private func permissionRow(_ title: String, allowed: Bool, pane: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(allowed ? "Allowed" : "Required")
                .foregroundStyle(allowed ? .green : .orange)
            Button("Open Settings") { openPrivacyPane(pane) }
        }
    }

    private func finishInstallation() {
        _ = InstallationState.installedAt
        if startAtLogin { try? SMAppService.mainApp.register() }
        close()
    }

    private func openPrivacyPane(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    private func loadApps() {
        DispatchQueue.global(qos: .utility).async {
            let indexed = AppCatalog().scan()
            DispatchQueue.main.async { apps = indexed }
        }
    }

    private func open(_ app: LaunchableApp) {
        NSWorkspace.shared.openApplication(at: app.url, configuration: .init()) { _, _ in }
    }
}

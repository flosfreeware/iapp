import AppKit
import OSLog
import SwiftUI

final class LauncherController {
    private let catalog = AppCatalog()
    private var panel: LauncherPanel?
    private var model: LauncherModel?
    private var escapeMonitor: Any?
    private var workspaceActivationObserver: NSObjectProtocol?
    private var launcherIsVisible = false
    private var scanGeneration = 0
    private let logger = Logger(subsystem: "com.iapp.launcher", category: "launcher")

    func toggle() {
        if launcherIsVisible {
            hide()
        } else {
            show(forceVisible: false)
        }
    }

    func showFromApplication() {
        if launcherIsVisible { hide() }
        show(forceVisible: true)
    }

    /// Returns true when an already-visible search bar was dismissed.
    func hideIfVisible() -> Bool {
        guard launcherIsVisible else { return false }
        hide()
        return true
    }

    func show(forceVisible: Bool) {
        guard !launcherIsVisible else { return }
        let model = LauncherModel(dismiss: { [weak self] in self?.hide() })
        self.model = model
        let panel: LauncherPanel
        if let existingPanel = self.panel {
            panel = existingPanel
        } else {
            panel = LauncherPanel(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 132),
                styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.level = .statusBar
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = true
            // This is a non-activating panel: hiding when iapp is inactive would
            // make it disappear immediately after the global shortcut opens it.
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.cancelHandler = { [weak self] in self?.hide() }
            panel.resignHandler = { [weak self] in self?.hide() }
            self.panel = panel
        }
        let isInvisible = InvisibleSearchMode.isEnabled && !forceVisible
        panel.alphaValue = isInvisible ? 0 : 1
        panel.ignoresMouseEvents = isInvisible
        panel.contentView = NSHostingView(rootView: LauncherView(model: model))
        panel.center()
        launcherIsVisible = true
        scanGeneration &+= 1
        let currentScanGeneration = scanGeneration
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event } // kVK_Escape
            self?.hide()
            return nil
        }
        workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.hide()
        }
        panel.makeKeyAndOrderFront(nil)
        logger.notice("Search bar opened; invisible=\(isInvisible, privacy: .public)")
        let catalog = catalog
        DispatchQueue.global(qos: .utility).async { [weak self, weak model] in
            let apps = catalog.scan()
            DispatchQueue.main.async {
                guard let self, self.launcherIsVisible, self.scanGeneration == currentScanGeneration else { return }
                model?.replaceApps(apps)
            }
        }
    }

    func hide() {
        guard launcherIsVisible else { return }
        let startedAt = Date()
        scanGeneration &+= 1
        launcherIsVisible = false
        // Window-server calls such as `orderOut` and `resignKey` can block for
        // several seconds. The panel is non-activating; clearing its responder
        // and making it invisible/non-interactive is enough to return control
        // to the foreground app without that synchronous round trip.
        panel?.alphaValue = 0
        panel?.ignoresMouseEvents = true
        panel?.makeFirstResponder(nil)
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        if let workspaceActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivationObserver)
        }
        workspaceActivationObserver = nil
        logger.notice("Search bar closed in \(Date().timeIntervalSince(startedAt), format: .fixed(precision: 3), privacy: .public)s")
    }
}

final class LauncherModel: ObservableObject {
    @Published var query = "" { didSet { refresh() } }
    @Published private(set) var match: LaunchableApp?
    private var apps: [LaunchableApp] = []
    private let dismiss: () -> Void
    private let logger = Logger(subsystem: "com.iapp.launcher", category: "launcher")

    init(dismiss: @escaping () -> Void) {
        self.dismiss = dismiss
        refresh()
    }

    func openMatch() {
        guard let match else { return }
        logger.notice("Opening selected app: \(match.name, privacy: .public)")
        dismiss()
        DispatchQueue.main.async {
            NSWorkspace.shared.openApplication(at: match.url, configuration: .init()) { _, _ in }
        }
    }

    func cancel() {
        logger.notice("Escape requested search-bar close")
        dismiss()
    }

    func replaceApps(_ apps: [LaunchableApp]) {
        self.apps = apps
        refresh()
    }

    private func refresh() { match = AppCatalog.bestMatch(for: query, in: apps) }
}

private struct LauncherView: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
                LauncherTextField(
                    text: $model.query,
                    submit: model.openMatch,
                    cancel: model.cancel
                )
                .frame(maxWidth: .infinity)
            }

            if !model.query.isEmpty {
                HStack(spacing: 11) {
                    if let match = model.match {
                        AppIcon(app: match)
                        Text(match.name)
                            .font(.system(size: 18, weight: .semibold))
                    } else {
                        Image(systemName: "return")
                        Text("No matching application")
                    }
                    Spacer()
                    Text("esc to cancel")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
        .font(.system(size: 16, weight: .medium))
                .foregroundStyle(model.match == nil ? .secondary : .primary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 17)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct AppIcon: View {
    let app: LaunchableApp
    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: 30, height: 30)
    }

    private var image: NSImage {
        let key = app.url.path as NSString
        if let cached = Self.cache.object(forKey: key) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: app.url.path)
        Self.cache.setObject(icon, forKey: key)
        return icon
    }
}

/// Borderless panels do not reliably become key windows. This subclass does.
private final class LauncherPanel: NSPanel {
    var cancelHandler: (() -> Void)?
    var resignHandler: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { cancelHandler?() }
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in self?.resignHandler?() }
    }
}

private struct LauncherTextField: NSViewRepresentable {
    @Binding var text: String
    let submit: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.placeholderString = "Search application"
        let baseFont = NSFont.systemFont(ofSize: 27, weight: .regular)
        field.font = NSFont(descriptor: baseFont.fontDescriptor.withDesign(.rounded) ?? baseFont.fontDescriptor, size: 27)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submit)
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: LauncherTextField
        private let logger = Logger(subsystem: "com.iapp.launcher", category: "input")
        init(_ parent: LauncherTextField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        @objc func submit() { parent.submit() }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.insertNewline(_:)):
                // Handle Return here instead of relying on NSTextField's
                // end-editing target/action path, which can be delayed for a
                // non-activating panel under system load.
                logger.notice("Return received; opening match immediately")
                parent.submit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                logger.notice("Escape received; closing immediately")
                parent.cancel()
                return true
            default:
                return false
            }
        }
    }
}

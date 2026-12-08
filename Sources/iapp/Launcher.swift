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

    /// Returns true when iapp consumed the key instead of the foreground app.
    func handleKey(keyCode: Int64, text: String?) -> Bool {
        guard launcherIsVisible else { return false }
        switch LauncherKeyAction.resolve(
            keyCode: keyCode,
            text: text,
            commandHeld: NSEvent.modifierFlags.contains(.command)
        ) {
        case .dismiss:
            model?.cancel()
            return true
        case .submit:
            model?.openMatch()
            return true
        case .deleteBackward:
            model?.deleteBackward()
            return true
        case .append(let text):
            model?.append(text)
            return true
        case .ignore:
            return false
        }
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
        panel.contentView = NSHostingView(
            rootView: LauncherView(model: model)
                .padding(.top, 34)
                .frame(width: 560, height: 132, alignment: .top)
        )
        panel.center()
        launcherIsVisible = true
        scanGeneration &+= 1
        let currentScanGeneration = scanGeneration
        workspaceActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.hide()
        }
        panel.orderFrontRegardless()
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
    private var input = LauncherInput()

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

    func append(_ text: String) {
        input.append(text)
        query = input.query
    }

    func deleteBackward() {
        input.deleteBackward()
        query = input.query
    }

    func replaceApps(_ apps: [LaunchableApp]) {
        self.apps = apps
        refresh()
    }

    private func refresh() { match = AppCatalog.bestMatch(for: query, in: apps) }
}

private struct LauncherView: View {
    @ObservedObject var model: LauncherModel

    private var isExpanded: Bool { !model.query.isEmpty }
    private var queryFont: Font { .system(size: 27, weight: .regular, design: .rounded) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.regularMaterial)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.secondary)
                    ZStack(alignment: .leading) {
                        Text("Search application")
                            .font(queryFont)
                            .foregroundStyle(.secondary)
                            .opacity(model.query.isEmpty ? 1 : 0)
                        HStack(spacing: 1) {
                            Text(model.query)
                                .font(queryFont)
                                .foregroundStyle(.primary)
                            TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
                                let isVisible = Int(timeline.date.timeIntervalSinceReferenceDate * 2).isMultiple(of: 2)
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(.primary)
                                    .frame(width: 2, height: 29)
                                    .opacity(isVisible ? 0.9 : 0)
                            }
                        }
                    }
                    .lineLimit(1)
                    .frame(height: 34, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if isExpanded {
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
                    .frame(height: 30)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 15)
            .padding(.bottom, isExpanded ? 13 : 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 560, height: isExpanded ? 96 : 64)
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
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { cancelHandler?() }
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in self?.resignHandler?() }
    }
}


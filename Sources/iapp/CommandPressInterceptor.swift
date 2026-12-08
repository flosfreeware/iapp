import ApplicationServices
import AppKit
import Carbon.HIToolbox
import CoreGraphics
import OSLog

/// Opens the launcher for a Command press/release that was not used as a
/// modifier. It observes events only; all normal keyboard input passes through.
final class CommandPressInterceptor {
    private let action: () -> Void
    private let commandDownAction: () -> Bool
    private let launcherKeyAction: (Int64, String?) -> Bool
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var commandIsDown = false
    private var commandWasUsed = false
    private var suppressReleaseAction = false
    private(set) var isEnabled = false
    private let logger = Logger(subsystem: "com.iapp.launcher", category: "shortcut")

    init(
        action: @escaping () -> Void,
        commandDownAction: @escaping () -> Bool = { false },
        launcherKeyAction: @escaping (Int64, String?) -> Bool = { _, _ in false }
    ) {
        self.action = action
        self.commandDownAction = commandDownAction
        self.launcherKeyAction = launcherKeyAction
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else { return }
        // Input Monitoring is a separate TCC permission on current macOS.
        // The request causes macOS to show its consent UI when it has not yet
        // been granted; restarting after approval creates the event tap.
        guard CGPreflightListenEventAccess() || CGRequestListenEventAccess() else { return }

        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
            | (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.rightMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.otherMouseDown.rawValue)
        tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: Self.handleEvent,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
        guard let tap else { return }
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isEnabled = true
    }

    deinit {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
    }

    private static let handleEvent: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let owner = Unmanaged<CommandPressInterceptor>.fromOpaque(userInfo).takeUnretainedValue()
        return owner.process(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
    }

    private func process(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }

        if (type == .keyDown || type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown),
            commandIsDown
        {
            commandWasUsed = true
            return false
        }
        if type == .keyDown {
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            let text = NSEvent(cgEvent: event)?.characters
            return launcherKeyAction(keyCode, text)
        }
        guard type == .flagsChanged else { return false }

        let key = event.getIntegerValueField(.keyboardEventKeycode)
        guard key == Int64(kVK_Command) || key == Int64(kVK_RightCommand) else { return false }
        if event.flags.contains(.maskCommand) {
            commandIsDown = true
            commandWasUsed = false
            suppressReleaseAction = commandDownAction()
            logger.notice("Command down; immediate close=\(self.suppressReleaseAction, privacy: .public)")
        } else if commandIsDown {
            commandIsDown = false
            if !commandWasUsed && !suppressReleaseAction {
                logger.notice("Command released alone; toggling search bar")
                DispatchQueue.main.async { self.action() }
            }
            suppressReleaseAction = false
        }
        return false
    }
}

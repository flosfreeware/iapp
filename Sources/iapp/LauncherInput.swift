import Foundation

/// Pure, synchronous input state used by the global event tap. Keeping this
/// independent of AppKit lets the launcher keys be regression-tested without
/// requesting macOS keyboard permissions.
struct LauncherInput {
    private(set) var query = ""

    mutating func append(_ text: String) {
        query += text
    }

    mutating func deleteBackward() {
        guard !query.isEmpty else { return }
        query.removeLast()
    }

    mutating func clear() {
        query = ""
    }
}

enum LauncherKeyAction: Equatable {
    case append(String)
    case deleteBackward
    case submit
    case dismiss
    case ignore

    static func resolve(keyCode: Int64, text: String?, commandHeld: Bool) -> Self {
        guard !commandHeld else { return .ignore }
        switch keyCode {
        case 53: return .dismiss // Escape
        case 36, 76: return .submit // Return and keypad Enter
        case 51: return .deleteBackward
        default:
            guard let text, !text.isEmpty,
                  text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
            else { return .ignore }
            return .append(text)
        }
    }
}

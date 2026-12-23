import Foundation

public enum KeyDisplay: String, CaseIterable, Sendable { case off, shortcuts, everything }

/// Decides what the on-screen key label says. Holds only what's being shown.
public struct KeyLabels: Sendable {
    public struct Press: Sendable {
        public var code: Int
        /// What the key types on its own, and with the held modifiers.
        public var plain: String, typed: String
        public var control = false, option = false, shift = false, command = false
        public init(code: Int, plain: String, typed: String) { self.code = code; self.plain = plain; self.typed = typed }
    }

    private static let names: [Int: String] = [
        36: "↩", 76: "⌅", 48: "⇥", 49: "Space", 51: "⌫", 53: "esc", 117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
    private static let longestText = 24

    public private(set) var text = ""
    private var isTyping = false
    private var lastTime = -Double.infinity

    public init() {}

    /// Returns the new label, or nil if this press shouldn't be shown.
    public mutating func press(_ key: Press, mode: KeyDisplay, at time: Double) -> String? {
        let isShortcut = key.command || key.control
        let name = Self.names[key.code]
        let continues = isTyping && time - lastTime < 1.5
        switch mode {
        case .off: return nil
        case .shortcuts where !isShortcut: return nil
        default: break
        }
        lastTime = time

        if isShortcut || (name != nil && key.code != 49 && key.code != 51) {
            isTyping = false
            text = (key.control ? "⌃" : "") + (key.option ? "⌥" : "") + (key.shift ? "⇧" : "") + (key.command ? "⌘" : "")
                + (name ?? key.plain.uppercased())
        } else if key.code == 51 {
            if continues, text.count > 1 { text.removeLast() } else { text = "⌫"; isTyping = false }
        } else {
            guard !key.typed.isEmpty else { return nil }
            text = String(((continues ? text : "") + key.typed).suffix(Self.longestText))
            isTyping = true
        }
        return text
    }
}

// Which key types a character on the keyboard layout the user has picked, so a shortcut presses the
// key that means it there: cmd+z is the key marked Z on a French or German keyboard too, not the
// key where Z sits on a US one (on French that one is W, so cmd+z closed a window). Idea from flashcua.
//
// The layout is read on the main thread (the Text Input Sources calls expect it) at start and again
// whenever the user picks another layout; the action queue only reads the finished tables. A character
// the layout doesn't have on its unshifted keys gets the US position, as before (never an added shift).

import Carbon.HIToolbox
import CoreGraphics
import Foundation

enum KeyLayout {
    struct Tables: Equatable {
        /// What each key types with no modifier held.
        var plain: [Character: CGKeyCode] = [:]
        /// What each key types with cmd held: layouts such as "Dvorak - QWERTY ⌘" or Russian give
        /// their shortcuts other letters than their typing, and apps match shortcuts on these.
        var command: [Character: CGKeyCode] = [:]
        var isEmpty: Bool { plain.isEmpty && command.isEmpty }
    }

    private static let lock = NSLock()
    private static var current = Tables()
    private static var currentID = ""

    /// Main thread, once at start: read the layout now, and again whenever the user switches.
    static func start() {
        refresh()
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { _ in
            refresh()
        }
    }

    /// Main thread only.
    static func refresh() {
        // The current keyboard LAYOUT (an input method such as Japanese carries no layout data itself;
        // this is the layout under it), else the layout the system would use for ASCII.
        let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        var t = source.flatMap(tables(of:))
        var id = source.flatMap { stringProperty($0, kTISPropertyInputSourceID) } ?? ""
        if t?.isEmpty ?? true, let ascii = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() {
            t = tables(of: ascii); id = stringProperty(ascii, kTISPropertyInputSourceID) ?? id
        }
        lock.withLock { current = t ?? Tables(); currentID = id }
        log("keyboard layout: \(id.isEmpty ? "unknown (US key positions)" : id)")
    }

    /// The key for one character in a shortcut, on the user's layout; nil: not on its unshifted keys.
    static func code(for ch: Character, command: Bool) -> CGKeyCode? {
        lookup(ch, in: lock.withLock { current }, command: command)
    }

    static func lookup(_ ch: Character, in t: Tables, command: Bool) -> CGKeyCode? {
        guard let c = String(ch).lowercased().first else { return nil }
        return command ? (t.command[c] ?? t.plain[c]) : t.plain[c]
    }

    static var layoutID: String { lock.withLock { currentID } }

    /// For tests: the tables of an installed layout picked by id ("com.apple.keylayout.French"), without
    /// selecting it (the user's layout is never changed). Main thread only.
    static func tables(forID id: String) -> Tables? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
              let source = list.first else { return nil }
        return tables(of: source)
    }

    private static func stringProperty(_ s: TISInputSource, _ key: CFString) -> String? {
        guard let p = TISGetInputSourceProperty(s, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }

    private static func tables(of source: TISInputSource) -> Tables? {
        guard let p = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        var t = Tables()
        bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            let kind = UInt32(LMGetKbdType())
            for (mods, isCommand) in [(UInt32(0), false), (UInt32((cmdKey >> 8) & 0xFF), true)] {
                // Key codes 0-50 are the letter, digit and punctuation keys (the keypad, which types
                // digits too, comes later and is left out: shortcuts mean the main keys).
                for code in CGKeyCode(0)...CGKeyCode(50) {
                    var dead: UInt32 = 0, length = 0
                    var chars = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), mods, kind,
                                                OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
                    guard status == noErr, length > 0 else { continue }
                    let s = String(utf16CodeUnits: chars, count: length).lowercased()
                    guard s.count == 1, let ch = s.first, !ch.isWhitespace,
                          ch.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else { continue }
                    if isCommand { if t.command[ch] == nil { t.command[ch] = code } }
                    else if t.plain[ch] == nil { t.plain[ch] = code }
                }
            }
        }
        return t
    }
}

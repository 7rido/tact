// Types its argument as plain keyboard input, the way a person's keyboard would (no Antdrive tag),
// so a test can stand in for "the user typing in another app". Needs Accessibility for the app that
// runs it (Terminal, during tests).
import CoreGraphics
import Foundation
let text = CommandLine.arguments.dropFirst().joined(separator: " ")
let src = CGEventSource(stateID: .hidSystemState)
for ch in text {
    let units = Array(String(ch).utf16)
    for down in [true, false] {
        guard let ev = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { continue }
        ev.flags = []
        ev.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        ev.post(tap: .cghidEventTap)
    }
    usleep(25_000)
}

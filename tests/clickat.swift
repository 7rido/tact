// Clicks at a screen point the way a person's mouse would (no Antdrive tag), so a test can stand in
// for "the user showing Antdrive something". Needs Accessibility for the app that runs it (Terminal,
// during tests). Usage: clickat X Y
import CoreGraphics
import Foundation
guard CommandLine.arguments.count >= 3, let x = Double(CommandLine.arguments[1]), let y = Double(CommandLine.arguments[2]) else { print("usage: clickat X Y"); exit(2) }
let p = CGPoint(x: x, y: y), src = CGEventSource(stateID: .hidSystemState)
func post(_ t: CGEventType) { if let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left) { e.setIntegerValueField(.mouseEventClickState, value: 1); e.post(tap: .cghidEventTap) } }
post(.mouseMoved); usleep(80_000); post(.leftMouseDown); usleep(60_000); post(.leftMouseUp); usleep(120_000)

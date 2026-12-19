// Making a covered app take pointer input (out-of-sight work).
//
// An app that isn't in front ignores mouse events sent to it: AppKit drops them unless the app
// believes it is active and the window believes it is the key window. macOS has no public call for
// "believe you are active without coming to the front", so this uses the same unofficial
// window-server call that window managers (yabai, AltTab) use: SLPSPostEventRecordTo, which hands
// one event record to one process. The real front app, the real pointer and the user's keyboard
// are not touched. If the call is missing on some macOS version, `available` is false and
// out-of-sight pointer work is refused with a plain message; nothing else in the helper depends on it.

import CoreGraphics
import Foundation

enum Sky {
    private struct PSN { var high: UInt32 = 0, low: UInt32 = 0 }
    private typealias PostRecord = @convention(c) (UnsafeRawPointer, UnsafeRawPointer) -> Int32
    private typealias GetPSN = @convention(c) (pid_t, UnsafeMutableRawPointer) -> Int32
    private static let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
    private static let postRecord: PostRecord? = {
        _ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        return dlsym(rtldDefault, "SLPSPostEventRecordTo").map { unsafeBitCast($0, to: PostRecord.self) }
    }()
    private static let getPSN: GetPSN? = dlsym(rtldDefault, "GetProcessForPID").map { unsafeBitCast($0, to: GetPSN.self) }
    static var available: Bool { postRecord != nil && getPSN != nil }

    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    private static let setWindowLocation: SetWindowLocation? =
        dlsym(rtldDefault, "CGEventSetWindowLocation").map { unsafeBitCast($0, to: SetWindowLocation.self) }
    /// Where in its window an event happened. The window server fills this in for real input; an
    /// event handed straight to an app has to carry it, or the app reads the click as its corner.
    static func stamp(_ ev: CGEvent, windowPoint p: CGPoint) { setWindowLocation?(ev, p) }
    static var canStamp: Bool { setWindowLocation != nil }

    private static func send(_ pid: pid_t, _ fill: (inout [UInt8]) -> Void) -> Bool {
        guard let postRecord, let getPSN else { return false }
        var psn = PSN()
        guard getPSN(pid, &psn) == 0 else { return false }
        var bytes = [UInt8](repeating: 0, count: 0xf8)
        bytes[0x04] = 0xf8
        fill(&bytes)
        return bytes.withUnsafeBytes { b in withUnsafePointer(to: &psn) { postRecord(UnsafeRawPointer($0), b.baseAddress!) == 0 } }
    }
    private static func put(_ id: CGWindowID, into b: inout [UInt8]) {
        withUnsafeBytes(of: id) { src in for i in 0..<4 { b[0x3c + i] = src[i] } }
    }

    /// Tells the app "you were activated" (true) or "you were deactivated" (false) for this window,
    /// without changing which app really is in front.
    @discardableResult static func believeActive(_ on: Bool, pid: pid_t, window: CGWindowID) -> Bool {
        send(pid) { b in b[0x08] = 0x0d; b[0x8a] = on ? 0x01 : 0x02; put(window, into: &b) }
    }
}

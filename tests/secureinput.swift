// Stand-in for an app that turns on macOS Secure Input (as Terminal does at a sudo prompt): turns it on,
// prints the pid macOS names as its holder, keeps it on until stdin closes (at most 20 s), turns it off.
// Types nothing and sends no input. Used by tests/input_safety.py.
import Carbon
import CoreGraphics
import Foundation
_ = EnableSecureEventInput()
usleep(150_000)
let d = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
let holder = (d["kCGSSessionSecureInputPID"] as? NSNumber)?.intValue ?? 0
print("{\"on\": \(IsSecureEventInputEnabled()), \"holder\": \(holder)}")
fflush(stdout)
let t = Thread { _ = readLine(); _ = DisableSecureEventInput(); exit(0) }
t.start()
sleep(20)
_ = DisableSecureEventInput()

// fill: put a value into one form field, whatever kind it is, and read it back.
//   text fields      AXValue write (focus first, so later keys land there); a web field that
//                    ignores it gets a real click, cmd+a and typing
//   pop-up menus     the option is pressed through accessibility (no menu on screen); if the
//                    options aren't exposed, the field is focused and the option's first letters typed
//   check boxes      pressed only when the state differs ("true"/"false", "on"/"off", "yes"/"no")
//   date fields      a real click on the first segment, then the digits in the field's order
//                    (value "2026-12-25" is turned into 12252026 for a US-ordered field)
// Output: {"kind": ..., "value": <read back>} so the planner can trust it without a screenshot.

import AppKit
import Foundation

extension Hands {
    static func fill(_ a: [String: Any], state: HelperState) throws -> [String: Any] {
        guard let id = a["element"] as? String else { throw HelperError("fill needs element") }
        let want = (a["value"] as? String) ?? (a["value"] as? NSNumber)?.stringValue ?? (a["text"] as? String) ?? ""
        let el = try AX.ref(id)
        let role = AX.role(el)
        // Before anything is done to it: the text path below would select and delete what is there.
        if AX.isSecure(el) { throw HelperError(AX.secureRefusal) }
        let center = try resolve(["element": id], state)
        if batchSpeed > 0 { try? glide(to: center, state) }
        Highlight.ripple(at: center)

        switch role {
        case "AXCheckBox", "AXSwitch", "AXToggle", "AXRadioButton":
            let on = !["false", "no", "off", "0", "unchecked", "uncheck", "unticked"].contains(want.lowercased())
            let now = AX.valueString(el).map { $0 == "1" || $0.lowercased() == "true" }
            if now != on {
                if !AX.press(el) { try click(center, .left, 1, []) }
                usleep(60_000)
            }
            return ["kind": "checkbox", "value": AX.valueString(el) == "1" ? "true" : "false"]

        case "AXPopUpButton":
            return try fillPopUp(el, want, center: center, state: state)

        case "AXDateField", "AXTimeField":
            let digits = dateDigits(want)
            // The first segment (month in a US field) sits at the left edge.
            if let f = state.elements.first(where: { $0.id == id })?.frame {
                try click(CGPoint(x: f.minX + min(16, f.width / 4), y: f.midY), .left, 1, [])
            } else { try click(center, .left, 1, []) }
            usleep(100_000)
            try typeText(digits, state)
            usleep(80_000)
            // Chrome keeps the date in its month / day / year parts.
            let parts = AX.descendants(el, roles: ["AXIncrementor"], limit: 40).compactMap(AX.valueString).filter { !$0.isEmpty }
            return ["kind": "date", "typed": digits, "value": AX.valueString(el).flatMap { $0.isEmpty ? nil : $0 } ?? parts.joined(separator: "/")]

        default: // text-like
            AX.focus(el)
            if AX.setValue(el, want) {
                // Web fields update a moment later.
                for _ in 0..<4 where (AX.valueString(el) ?? "") != want { usleep(40_000) }
                if (AX.valueString(el) ?? "") == want { return ["kind": "text", "value": want] }
            }
            // Clear, then type: click into it, select all, delete, type.
            try click(center, .left, 1, [])
            usleep(80_000)
            try keyCombo("cmd+a")
            try keyCombo("Delete")
            try typeText(want, state)
            usleep(80_000)
            return ["kind": "text", "value": AX.valueString(el) ?? ""]
        }
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func pick(_ items: [AXUIElement], _ want: String) -> AXUIElement? {
        let w = norm(want)
        // "#2": the second option, for "pick the second one".
        if w.hasPrefix("#"), let n = Int(w.dropFirst()) {
            let named = items.filter { !AX.title($0).isEmpty }
            return n >= 1 && n <= named.count ? named[n - 1] : nil
        }
        let named = items.map { ($0, norm(AX.title($0))) }.filter { !$0.1.isEmpty }
        return named.first(where: { $0.1 == w })?.0
            ?? named.first(where: { $0.1.hasPrefix(w) })?.0
            ?? named.first(where: { $0.1.contains(w) })?.0
    }

    private static func fillPopUp(_ el: AXUIElement, _ asked: String, center: CGPoint, state: HelperState) throws -> [String: Any] {
        let items = AX.descendants(el, roles: ["AXMenuItem"], limit: 300)
        // "#n": resolve to the option's name first, so every path below can use it.
        var want = asked
        if asked.hasPrefix("#"), let item = pick(items, asked) { want = AX.title(item) }
        let current = { norm(AX.valueString(el) ?? AX.title(el)) }
        let w = norm(want)
        let matches = { let c = current(); return !c.isEmpty && (c == w || c.hasPrefix(w) || w.hasPrefix(c)) }
        if current() == w { return ["kind": "popup", "value": AX.valueString(el) ?? want] }
        // 1. Options exposed while closed (Chrome, Safari): press the one wanted.
        if let item = pick(items, want), AX.press(item) {
            usleep(120_000)
            if matches() {
                return ["kind": "popup", "value": AX.valueString(el) ?? want]
            }
        }
        // 2. Focus it and type the option's first letters (type-select on a closed pop-up).
        AX.focus(el)
        usleep(60_000)
        try typeText(want, state)
        usleep(150_000)
        if matches() {
            return ["kind": "popup", "value": AX.valueString(el) ?? want]
        }
        // 3. Open it and press the item in the menu that appears.
        if AX.press(el) || ((try? click(center, .left, 1, [])) != nil) {
            usleep(300_000)
            let open = AX.descendants(el, roles: ["AXMenuItem"], limit: 300)
            if let item = pick(open, want), AX.press(item) {
                usleep(150_000)
                return ["kind": "popup", "value": AX.valueString(el) ?? want]
            }
            try keyCombo("Escape")
        }
        let names = items.map { AX.title($0) }.filter { !$0.isEmpty }.prefix(20)
        throw HelperError("no option \"\(want)\" in this menu; options: \(names.joined(separator: ", "))")
    }

    /// "2026-12-25" -> digits in the order this Mac shows dates (12252026 in the US).
    static func dateDigits(_ v: String) -> String {
        let p = v.split(separator: "-").map(String.init)
        guard p.count == 3, p[0].count == 4 else { return v.filter(\.isNumber) }
        let fmt = DateFormatter.dateFormat(fromTemplate: "MMddyyyy", options: 0, locale: .current) ?? "MM/dd/yyyy"
        var out = "", seen = Set<Character>()
        for c in fmt where "Mdy".contains(c) && !seen.contains(c) {
            seen.insert(c)
            out += c == "y" ? p[0] : c == "M" ? p[1] : p[2]
        }
        return out.count == 8 ? out : p[1] + p[2] + p[0]
    }
}

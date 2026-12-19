const RISKY_LABEL = /\b(send|post|reply|tweet|publish|delete|remove|trash|erase|empty|buy|purchase|order|pay|checkout|subscribe|submit|confirm|transfer|sign|share)\b/i;
const RISKY_STEP = (d) => (d.action === "key" && /(cmd|super)\+(w|q|backspace|delete|enter|return)|^(delete|backspace)$/i.test(d.text ?? ""));
const macros = {
  "press cmd s in textedit": { app: "TextEdit", steps: [{ do: { action: "key", text: "cmd+s" } }], say: "Saved.", task: "Press cmd+s in TextEdit" },
  "click archive in mail": { app: "Mail", steps: [{ do: { action: "left_click", element: "e3" }, el: { role: "Button", label: "Archive" } }], say: "Archived.", task: "Click Archive in Mail" },
  "click inbox in mail": { app: "Mail", steps: [{ do: { action: "left_click", element: "e3" }, el: { role: "Button", label: "Inbox" } }], say: "There.", task: "Click Inbox in Mail" },
  "open safari and wait": { app: "Finder", steps: [{ do: { action: "open_app", name: "Safari" } }], say: "Open.", task: "Open Safari and wait" },
  "set the level field to 70 now": { app: "X", steps: [{ do: { action: "set_value", element: "e2", value: 70 }, el: { role: "Slider", label: "Level" } }], say: "Set.", task: "Set the level field to 70 today" },
  "set the volume slider to 70": { app: "Safari", steps: [{ do: { action: "set_value", element: "e26", value: "70" }, el: { role: "Slider", label: "Volume slider" }, check: "Slider value: 70" }], say: "I set the volume slider to 70.", task: "Set the volume slider to 70" },
  "in finder rename notes old txt in the speed folder to notes new txt": { app: "Finder", steps: [{ do: { action: "left_click", element: "e28" }, el: { role: "TextField", label: "notes-old.txt" } }, { do: { action: "key", text: "Return" } }, { do: { action: "key", text: "cmd+a" } }, { do: { action: "type", text: "notes-new.txt" } }, { do: { action: "key", text: "Return" } }], say: "Renamed to notes-new.txt.", task: "In Finder, rename notes-old.txt in the speed folder to notes-new.txt" },
  "sort the speed folder window by size": { app: "Finder", steps: [{ do: { action: "left_click", element: "e25" }, el: { role: "Button", label: "Size" } }], say: "Sorted.", task: "Sort the speed folder window by size" },
  "press the test button": { shown: true, name: "press the test button", steps: [{ do: { action: "left_click", find: "Press me" } }], say: "Done." },
};
const FILLERS = /\b(yeah|yes|ok|okay|so|um+|uh+|er|hmm+|like|please|can you|could you|would you|for me|now|just|well|alright)\b/g;
const macroKey = (t) => t.split("\n")[0].toLowerCase().replace(/[^a-z0-9 ]/g, " ").replace(FILLERS, " ").replace(/\s+/g, " ").trim();
// Finding a remembered task again without the model, also when it is asked for a little differently:
//   1. the same words                                   "sort this folder by size"
//   2. the same words apart from little ones            "sort the folder by size"
//   3. the same sentence with other names or numbers    "set the volume slider to 55" after "... to 70":
//      every word that changed must be something the remembered steps carry (a typed text, a value,
//      the name of what was clicked), and it is swapped there. If a swapped replay doesn't check out
//      on screen, planning takes over as usual.
const LITTLE = /\b(the|a|an|my|this|that|me|it|its|of)\b/g;
const looseKey = (key) => key.replace(LITTLE, " ").replace(/\s+/g, " ").trim();
const shownName = (t) => macroKey(t.replace(/^(?:please\s+)?(?:do|run|repeat|redo|perform|start)\s+(?:the\s+)?/i, "").replace(/\s+(?:again|for me|now|please)[.!]?$/i, ""));
function recallMacro(task) {
  const k = macroKey(task);
  if (macros[k]) return { macro: macros[k], key: k };
  const sk = shownName(task);
  if (macros[sk]?.shown) return { macro: macros[sk], key: sk };
  const lk = looseKey(k);
  if (lk.split(" ").length >= 2) for (const [key, mac] of Object.entries(macros)) if (looseKey(key) === lk) return { macro: mac, key };
  const words = (t) => String(t).split("\n")[0].trim().replace(/[.!?]+$/, "").split(/\s+/);
  const tw = words(task);
  // Only what is typed or set, and the name of what is clicked or filled, may change. A shortcut
  // (cmd+s is not cmd+q), an app or an address never does: those go to the model, which judges them.
  const VALUE = (d) => ["type", "fill", "set_value", "select"].includes(d.action);
  const NAMED = (d) => VALUE(d) || /click$/.test(d.action);
  const findLabel = (d) => typeof d.find === "string" ? d.find : d.find?.label;
  for (const [key, mac] of Object.entries(macros)) {
    if (!mac.task || mac.shown) continue;
    const ow = words(mac.task);
    if (ow.length !== tw.length || ow.length < 3) continue;
    const diffs = [];
    for (let i = 0; i < ow.length; i++) if (ow[i].toLowerCase() !== tw[i].toLowerCase()) diffs.push([ow[i], tw[i]]);
    if (!diffs.length || diffs.length > 3) continue;
    const esc = (x) => x.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const has = (v, o) => (typeof v === "string" || typeof v === "number") && new RegExp(`(?<![A-Za-z0-9])${esc(o)}(?![A-Za-z0-9])`).test(String(v));
    const carried = (o) => mac.steps.some((st) => (VALUE(st.do) && (has(st.do.text, o) || has(st.do.value, o))) || (NAMED(st.do) && (has(findLabel(st.do), o) || has(st.el?.label, o))));
    if (!diffs.every(([o, n]) => (/\d/.test(o) || o.length >= 3) && n.length <= 80 && carried(o))) continue;
    const swap = (v) => typeof v === "string" ? diffs.reduce((acc, [o, n]) => acc.replace(new RegExp(`(?<![A-Za-z0-9])${esc(o)}(?![A-Za-z0-9])`, "g"), () => n), v)
      : typeof v === "number" && Number.isFinite(Number(swap(String(v)))) ? Number(swap(String(v))) : v;
    const steps = mac.steps.map((st) => {
      const d = { ...st.do }; let el = st.el, renamed = false;
      if (VALUE(d)) { if (d.text != null) d.text = swap(d.text); if (d.value != null) d.value = swap(d.value); }
      if (NAMED(d)) {
        const before = JSON.stringify([d.find, el?.label]);
        if (typeof d.find === "string") d.find = swap(d.find); else if (d.find?.label) d.find = { ...d.find, label: swap(d.find.label) };
        if (el?.label) el = { ...el, label: swap(el.label) };
        renamed = JSON.stringify([d.find, el?.label]) !== before;
      }
      // A step aimed at another name than the one the model planned: nobody has judged it (see replay).
      return { ...st, do: d, el, check: swap(st.check), ...(renamed ? { unjudged: true } : {}) };
    });
    if (steps.some((st) => RISKY_STEP(st.do) || (st.unjudged && RISKY_LABEL.test(`${st.el?.label ?? ""} ${findLabel(st.do) ?? ""}`)))) continue;
    // The model judged these steps with the old values. With new ones nobody has, so the whole replay
    // runs the careful way (replay: "shown"): a Return, a Delete or a click at a bare spot asks first.
    return { macro: { ...mac, steps, say: swap(mac.say), adapted: true }, key, adapted: diffs.map(([o, n]) => `${o} -> ${n}`) };
  }
  return null;
}

let bad = 0;
const t = (name, got, want) => { const ok = JSON.stringify(got) === JSON.stringify(want); if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", name, "->", JSON.stringify(got), ok ? "" : "(wanted " + JSON.stringify(want) + ")"); };
t("exact", recallMacro("Set the volume slider to 70.")?.key, "set the volume slider to 70");
t("little words differ", recallMacro("set volume slider to 70")?.key, "set the volume slider to 70");
let r = recallMacro("Set the volume slider to 55");
t("another number: value", r?.macro.steps[0].do.value, "55"); t("another number: check", r?.macro.steps[0].check, "Slider value: 55"); t("another number: say", r?.macro.say, "I set the volume slider to 55."); t("original untouched", macros["set the volume slider to 70"].steps[0].do.value, "70");
r = recallMacro("In Finder, rename report.txt in the speed folder to final.txt");
t("other names: clicked name", r?.macro.steps[0].el.label, "report.txt"); t("other names: typed", r?.macro.steps[3].do.text, "final.txt");
t("a changed word the steps don't carry", recallMacro("Sort the speed folder window by name"), null);
t("a different sentence", recallMacro("Set the brightness slider to 70 please now"), null);
t("too many changes", recallMacro("Drag the volume knob to 55"), null);
t("shown lesson by 'do ... again'", recallMacro("do press the test button again")?.key, "press the test button");
t("order matters", recallMacro("70 to slider volume the set"), null);
t("a shortcut is never swapped (cmd+s -> cmd+q)", recallMacro("Press cmd+q in TextEdit"), null);
t("a swap onto a risky name goes to the model (Archive -> Trash)", recallMacro("Click Trash in Mail"), null);
r = recallMacro("Click Drafts in Mail");
t("a click on another name: allowed, marked unjudged", [r?.macro.steps[0].el.label, r?.macro.steps[0].unjudged], ["Drafts", true]);
t("an app name is never swapped", recallMacro("Open Mail and wait"), null);
r = recallMacro("Set the level field to 55 today");
t("a number value stays a number", r?.macro.steps[0].do.value, 55);
t("typed values are not marked unjudged", recallMacro("Set the volume slider to 55")?.macro.steps[0].unjudged, undefined);
t("an adapted replay is marked, so every step of it asks where a shown one would", [recallMacro("Set the volume slider to 55")?.macro.adapted, recallMacro("Set the volume slider to 70")?.macro.adapted], [true, undefined]);
console.log(bad ? bad + " FAILED" : "all ok");

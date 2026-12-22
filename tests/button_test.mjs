// "Move your button to the top right" and the other plain-words commands for Tact's own button: what each
// phrase asks the helper for, read from app/index.html itself (so the test can't drift from the page).
import fs from "node:fs";
const s = fs.readFileSync(new URL("../app/index.html", import.meta.url), "utf8");
const code = s.slice(s.indexOf("const BTN_WORD"), s.indexOf("async function doButtonCommand"));
const buttonCommand = new Function("PILL_17", "prefs", `${code}; return buttonCommand;`)(true, { pillScale: 1 });
const cases = [
  ["move your button to the top right", { place: "top right" }], ["Tact, put the bubble in the middle of the other screen", { place: "middle", display: "next" }],
  ["get out of the way", { place: "away" }], ["move your bubble out of the way", { place: "away" }], ["move your button to the main screen", { place: "", display: "main" }],
  ["make your button bigger", { user_scale: 1.25 }], ["make your button a lot smaller", { user_scale: 0.75 }], ["make your button normal size", { user_scale: 1 }],
  ["hide your button", "hide"], ["show your button", "show"], ["reset your button", { reset: true }], ["put tact's button bottom left", { place: "bottom left" }],
  // Not Tact's button: another app's, a window, the text size, or a place words can't name.
  ["move the button to the left", null], ["move the window to the left", null], ["make the text bigger", null], ["move your button over here", null], ["click the blue button", null],
];
let bad = 0;
for (const [t, want] of cases) {
  const r = buttonCommand(t), got = r ? (r.hide ? "hide" : r.show ? "show" : r.args) : null, ok = JSON.stringify(got) === JSON.stringify(want);
  if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", JSON.stringify(t), "->", JSON.stringify(got));
}
console.log(bad ? `${bad} FAILED` : "all ok"); if (bad) process.exit(1);

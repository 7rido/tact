// "Move your button to the top right" and the other plain-words commands for Tact's own button: what each
// phrase asks the helper for, read from app/index.html itself (so the test can't drift from the page).
import fs from "node:fs";
const s = fs.readFileSync(new URL("../app/index.html", import.meta.url), "utf8");
const code = s.slice(s.indexOf("const BTN_WORD"), s.indexOf("async function doButtonCommand"));
const buttonCommand = new Function("PILL_17", "prefs", `${code}; return buttonCommand;`)(true, { pillScale: 1 });
const running = (t) => buttonCommand(t, { running: true });
const cases = [
  ["move your button to the top right", { place: "top right" }], ["Tact, put the bubble in the middle of the other screen", { place: "middle", display: "next" }],
  ["get out of the way", { place: "away" }], ["move your bubble out of the way", { place: "away" }], ["move your button to the main screen", { place: "", display: "main" }],
  ["make your button bigger", { user_scale: 1.25 }], ["make your button a lot smaller", { user_scale: 0.75 }], ["make your button normal size", { user_scale: 1 }],
  ["hide your button", "hide"], ["show your button", "show"], ["reset your button", { reset: true }], ["put tact's button bottom left", { place: "bottom left" }],
  // Said untidily, or with no place (22 Dec: "Move, move your bubble.", "drag drag your bubbles", "Move your button to the."):
  // out of the way.
  ["Move, move your bubble.", { place: "away" }], ["Yeah. drag drag your bubbles.", { place: "away" }], ["Move your button to the.", { place: "away" }],
  ["you. Move your button.", { place: "away" }], ["move your bubbles to the top left", { place: "top left" }],
  // Not Tact's button: another app's, a window, the text size, or a place words can't name.
  ["move the button to the left", null], ["move the window to the left", null], ["make the text bigger", null], ["move your button over here", null], ["click the blue button", null],
];
let bad = 0;
for (const [t, want] of cases) {
  const r = buttonCommand(t), got = r ? (r.hide ? "hide" : r.show ? "show" : r.args) : null, ok = JSON.stringify(got) === JSON.stringify(want);
  if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", JSON.stringify(t), "->", JSON.stringify(got));
}
// While a task runs, "go away" said alone is left to stop it; with the button named, it moves the button.
for (const [t, want] of [["go away", null], ["get out of my way", null], ["move your button out of the way", { place: "away" }], ["get your bubble out of the way", { place: "away" }]]) {
  const r = running(t), got = r ? r.args : null, ok = JSON.stringify(got) === JSON.stringify(want);
  if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", "(a task running)", JSON.stringify(t), "->", JSON.stringify(got));
}
console.log(bad ? `${bad} FAILED` : "all ok"); if (bad) process.exit(1);

// Terminals and script apps: a typed line with a line break, or Return / a paste, runs a command, so
// it always asks (never the review countdown); typing without running doesn't. Text that reads saved
// passwords or keys is refused outright, and so is a script address typed into a browser. Also a
// chunk that opens Terminal first and types right away (its plan was made with another app in
// front). Made-up commands only; nothing here runs anything.
// One planned step (or a few), answering No to any question: what was asked, whether the last step
// reached the helper, and any refusal.
const gate = ({ a, J, acts, sleep, emit }) => async (task, step, { risk = "none" } = {}) => {
  const steps = Array.isArray(step) ? step : [step];
  globalThis.__sampleTexts = [J({ thought: task, risk }, ...steps.map((d) => ({ do: d })), { end: true, done: true, say: "Done." })];
  globalThis.__confirms = []; acts.length = 0;
  const n0 = (globalThis.__appended ?? []).length;
  const timer = setInterval(() => emit("pill_click", { button: "no" }), 400);
  try { await a.run(task); while (a.running) await sleep(30); } finally { clearInterval(timer); }
  const last = JSON.stringify(steps[steps.length - 1]);
  const refused = (globalThis.__appended ?? []).slice(n0).filter((l) => /"refused"/.test(l)).map((l) => JSON.parse(l).refused);
  return { asked: globalThis.__confirms.map((c) => c.confirm), countdown: globalThis.__confirms.some((c) => c.countdown),
    did: acts.some((x) => JSON.stringify(x.actions?.[0]) === last), refused };
};
const show = (r) => JSON.stringify({ asked: r.asked, did: r.did, refused: r.refused.map((x) => x.slice(0, 60)) });
export default async (ctx) => {
  const { t, E, filler } = ctx, run = gate(ctx);
  let app = { name: "Terminal", pid: 41, bundle_id: "com.apple.Terminal" };
  globalThis.__obsHook = (o) => ({ ...o, app, window: { title: "Example — zsh", frame: [0, 0, 900, 600] }, elements: [E("e1", "TextArea", "Shell"), ...filler] });
  const prefs = globalThis.__done.prefs, review0 = prefs.review;
  prefs.review = "countdown"; // the setting that lets some steps go on their own after 5 s: never these
  let r = await run("list the files", { action: "type", text: "ls\n" }, { risk: "other" });
  // (the ask shows the command; the log's copy has what was typed blanked)
  const shownAsk = String(document.getElementById("confirm-text").textContent ?? "");
  t("Terminal: type \"ls\\n\" asks first, by its command", r.asked.length === 1 && /^run a command in Terminal: "\[typed\]"/.test(r.asked[0]) && /run a command in Terminal: "ls"/.test(shownAsk) && !r.countdown && !r.did, show(r) + " | shown: " + shownAsk);
  r = await run("type ls", { action: "type", text: "ls" });
  t("  type \"ls\" with no line break doesn't ask", r.asked.length === 0 && r.did, show(r));
  r = await run("press return", { action: "key", text: "Return" });
  t("  key Return asks", r.asked.length === 1 && /^run a command in Terminal \(key Return\)/.test(r.asked[0]) && !r.did, show(r));
  r = await run("paste it", { action: "key", text: "cmd+v" });
  t("  a paste asks", r.asked.length === 1 && /run a command/.test(r.asked[0]) && !r.did, show(r));
  r = await run("move up a line", { action: "key", text: "Up" });
  t("  an arrow key doesn't", r.asked.length === 0 && r.did, show(r));
  r = await run("show my example password", { action: "type", text: "security find-generic-password -s x" });
  t("typing \"security find-generic-password -s x\" is refused, not asked", r.refused.length === 1 && r.asked.length === 0 && !r.did && /won't/.test(r.refused[0]), show(r));
  r = await run("show my key", { action: "type", text: "cat ~/.ssh/id_rsa\n" });
  t("  and reading a key in ~/.ssh is refused", r.refused.length === 1 && r.asked.length === 0 && !r.did, show(r));
  app = { name: "iTerm2", pid: 42, bundle_id: "com.googlecode.iterm2" };
  r = await run("list the files", { action: "type", text: "ls -la\n" });
  t("iTerm2 counts as a terminal too", r.asked.length === 1 && /^run a command in iTerm2/.test(r.asked[0]), show(r));
  app = { name: "WindowsTerminal", pid: 43, bundle_id: "windowsterminal.exe" };
  r = await run("list the files", { action: "type", text: "dir\n" });
  t("  and Windows Terminal (as the Windows helper names it)", r.asked.length === 1 && /^run a command in WindowsTerminal/.test(r.asked[0]), show(r));
  app = { name: "TextEdit", pid: 44, bundle_id: "com.apple.TextEdit" };
  r = await run("list the files in terminal", [{ action: "open_app", name: "Terminal" }, { action: "type", text: "ls\n" }]);
  t("a chunk that opens Terminal and types a line asks, though its plan saw TextEdit", r.asked.length === 1 && /^run a command in Terminal/.test(r.asked[0]) && !r.did, show(r));
  r = await run("write a line", { action: "type", text: "ls\n" });
  t("  the same line in TextEdit doesn't ask", r.asked.length === 0 && r.did, show(r));
  app = { name: "Google Chrome", pid: 45, bundle_id: "com.google.Chrome" };
  r = await run("run this", [{ action: "key", text: "cmd+l" }, { action: "type", text: "javascript:alert(1)" }]);
  t("browser: typing \"javascript:alert(1)\" is refused", r.refused.length === 1 && r.asked.length === 0 && !r.did, show(r));
  r = await run("go to the example site", [{ action: "key", text: "cmd+l" }, { action: "type", text: "example.com\n" }]);
  t("  an ordinary address still goes without a question", r.asked.length === 0 && r.refused.length === 0 && r.did, show(r));
  prefs.review = review0;
  globalThis.__obsHook = null;
};

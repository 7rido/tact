// Learned menus: each app's menu bar is read once (helper "menus", no menu opens), kept per app and version
// in ~/.antdrive/menus with an expiry, and offered to the planner as paths, so "File > Export as PDF…" is one
// step. A menu step still asks first when its item (or a menu on the way) is risky. Private apps are never
// read; menus with the user's own things (history, recent files) are left out. All names are made up.
// (Idea from TerpPilot, Apache 2.0: Window.learn / Window.known.)
export default async ({ a, t, sleep, J, E, filler, acts, prompts }) => {
  await sleep(300);
  const DAY = 864e5, HOME = "/Users/test";
  const file = (b) => `${HOME}/.antdrive/menus/${b}.json`;
  const books = {
    "com.example.editor": { app: "Example Editor", version: "2.0 200", items: [["File", "New Document"], ["File", "Export as PDF…"], ["File", "Move to Trash"], ["File", "Open Recent", "example-notes.txt"],
      ["Format", "Font", "Bold"], ["History", "Example page"], ["Share", "Mail"], ["Edit", "Find…"]] },
    "com.example.viewer": { app: "Example Viewer", version: "3.1 31", items: [["View", "Actual Size"], ["View", "Zoom to Fit"]] },
    "com.example.old": { app: "Example Old", version: "1.0 1", items: [["File", "Print…"]] },
    "com.example.same": { app: "Example Same", version: "5.0 5", items: [["Tools", "Never offered"]] },
  };
  let front = "com.example.editor";
  globalThis.__menusHook = (args) => {
    const bk = books[front];
    if (args.known_version && args.known_version === bk.version) return { same: true, app: bk.app, bundle_id: front, version: bk.version };
    return { app: bk.app, bundle_id: front, version: bk.version, items: bk.items.map((path) => ({ path, enabled: true })) };
  };
  const calls = () => (globalThis.__menusCalls ?? []).length;
  const appObs = (bundle, priv = false) => (o) => ({ ...o, app: priv ? { name: "(private: not shared)", bundle_id: "", pid: 0, private: true } : { name: books[bundle].app, bundle_id: bundle, pid: 9 },
    elements: [E("e1", "Button", "Toolbar"), ...filler] });
  const DONE = J({ thought: "nothing to do", risk: "none" }, { end: true, done: true, say: "Done." });
  const run = async (task, plan = DONE) => {
    globalThis.__sampleTexts = [plan, DONE]; globalThis.__confirms = []; acts.length = 0; const p0 = prompts.length;
    const no = setInterval(() => __emit("pill_click", { button: "no" }), 250); // (ignored while nothing asks)
    await a.run(task); clearInterval(no); await sleep(200);
    return { plan0: prompts.slice(p0).find((p) => !/A Mac agent says/.test(p)) ?? "", asked: globalThis.__confirms.map((c) => c.confirm), moves: acts.map((x) => x.actions?.[0]).filter(Boolean) };
  };

  // 1. First task in the editor: read once, in the background, and saved without history or recent files.
  globalThis.__obsHook = appObs("com.example.editor");
  let r = await run("look at the example document");
  t("the first task in an app reads its menus once", calls() === 1, `${calls()} calls`);
  const saved = JSON.parse(globalThis.__files?.get(file("com.example.editor")) ?? "null");
  t("  kept in ~/.antdrive/menus with the app's version", saved?.version === "2.0 200" && saved.items.length > 0, JSON.stringify(saved));
  t("  without the History menu or recent files", saved && !saved.items.some((p) => p[0] === "History" || p.some((x) => /recent|example-notes/i.test(x))), JSON.stringify(saved?.items));

  // 2. The next task offers them as paths and reads nothing again.
  r = await run("export the example document as a PDF", J({ thought: "menu", risk: "none" }, { do: { action: "menu", path: "File > Export as PDF…" } }, { end: true, done: true, say: "Exported." }));
  t("the planner is offered the menu commands as paths", /Menu commands of Example Editor/.test(r.plan0) && /File: New Document · Export as PDF…/.test(r.plan0) && /Format: Font > Bold/.test(r.plan0), r.plan0.split("\n").filter((l) => /Menu|File:|Format:/.test(l)).join(" | "));
  t("  and no second read of the same app", calls() === 1, `${calls()} calls`);
  t("a harmless menu command runs as one step, no question", r.moves.length === 1 && r.moves[0].action === "menu" && r.asked.length === 0, JSON.stringify(r));

  // 3. Risky menu items ask first, like a click on them.
  r = await run("throw the example document away", J({ thought: "menu", risk: "none" }, { do: { action: "menu", path: "File > Move to Trash" } }, { end: true, done: true, say: "Done." }));
  t("File > Move to Trash asks first (and nothing is done on no)", r.asked.some((q) => /Move to Trash/.test(q)) && r.moves.length === 0, JSON.stringify(r));
  r = await run("mail the example document", J({ thought: "menu", risk: "none" }, { do: { action: "menu", path: ["Share", "Mail"] } }, { end: true, done: true, say: "Done." }));
  t("a risky menu on the way (Share > Mail) asks first", r.asked.some((q) => /Share > Mail/.test(q)) && r.moves.length === 0, JSON.stringify(r));
  r = await run("make the example text bold", J({ thought: "menu", risk: "other" }, { do: { action: "menu", path: "Format > Font > Bold" } }, { end: true, done: true, say: "Done." }));
  t("in a plan marked risky every menu step asks", r.asked.some((q) => /Font > Bold/.test(q)) && r.moves.length === 0, JSON.stringify(r));

  // A security item behind a long path gets a real question, never the review countdown.
  const prefs = globalThis.__done?.prefs, review0 = prefs?.review;
  if (prefs) prefs.review = "countdown";
  r = await run("remove the example editor", J({ thought: "menu", risk: "other" }, { do: { action: "menu", path: "Example Editor > Uninstall Example Editor…" } }, { end: true, done: true, say: "Done." }));
  if (prefs) prefs.review = review0;
  t("an Uninstall menu item asks with a real question, even with the review countdown on", !!prefs && r.asked.some((q) => /Uninstall/.test(q)) && !globalThis.__confirms.some((c) => c.countdown) && r.moves.length === 0, JSON.stringify({ asked: r.asked, confirms: globalThis.__confirms, moves: r.moves }));
  // In a terminal, Edit > Paste runs a pasted line, as cmd+v does: every menu step there asks.
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Terminal", bundle_id: "com.example.terminal", pid: 11 }, elements: [E("e1", "TextArea", "shell"), ...filler] });
  books["com.example.terminal"] = { app: "Terminal", version: "1", items: [["Edit", "Paste"]] };
  front = "com.example.terminal";
  r = await run("paste the example line", J({ thought: "menu", risk: "none" }, { do: { action: "menu", path: "Edit > Paste" } }, { end: true, done: true, say: "Done." }));
  t("Edit > Paste in a terminal asks first", r.asked.some((q) => /run a command in Terminal/.test(q)) && r.moves.length === 0, JSON.stringify(r.asked));

  // 4. Saved books: a newer version is read again, an expired one too, the same version is not.
  const helper = process.env.HELPER_VERSION, keys = {}; // (a list records the helper that read it: one from another helper is read again; and its shortcuts: one without is read again)
  globalThis.__files.set(file("com.example.viewer"), JSON.stringify({ helper, app: "Example Viewer", version: "3.0 30", items: [["View", "Old Item"]], keys, savedAt: Date.now() - DAY }));
  globalThis.__files.set(file("com.example.old"), JSON.stringify({ helper, app: "Example Old", version: "1.0 1", items: [["File", "Stale Item"]], keys, savedAt: Date.now() - 30 * DAY }));
  globalThis.__files.set(file("com.example.same"), JSON.stringify({ helper, app: "Example Same", version: "5.0 5", items: [["Tools", "Kept Item"]], keys, savedAt: Date.now() - DAY }));
  const visit = async (bundle) => { front = bundle; globalThis.__obsHook = appObs(bundle); const n = calls(); await run(`look at the ${bundle.split(".").pop()} example`); return (globalThis.__menusCalls ?? []).slice(n); };
  let c = await visit("com.example.viewer");
  const viewer = JSON.parse(globalThis.__files.get(file("com.example.viewer")));
  t("a saved book of an older version: checked by version, then read again", c.length === 1 && c[0].known_version === "3.0 30" && viewer.version === "3.1 31" && viewer.items.some((p) => p[1] === "Zoom to Fit"), JSON.stringify({ c, viewer }));
  c = await visit("com.example.old");
  const old = JSON.parse(globalThis.__files.get(file("com.example.old")));
  t("an expired book: read again in full", c.length === 1 && !c[0].known_version && old.items.some((p) => p[1] === "Print…"), JSON.stringify({ c, old }));
  c = await visit("com.example.same");
  r = await run("use the same example tools");
  t("the same version: only checked, and the saved items are offered", c.length === 1 && c[0].known_version === "5.0 5" && /Tools: Kept Item/.test(r.plan0) && !/Never offered/.test(r.plan0), JSON.stringify(c));

  // 5. A private app is never read.
  globalThis.__obsHook = appObs(null, true);
  const n = calls(); r = await run("look at the private example");
  t("a private app's menus are never read nor offered", calls() === n && !/Menu commands/.test(r.plan0), `${calls() - n} calls`);
};

// Apps known in advance (2/3): while Tact is idle (no task, not listening, nothing asked) for a while, it
// reads the menus and shortcuts of ONE app that is already running and not yet known at its version, through
// the helper's accessibility read (no menu opens, nothing is clicked). Never while a task runs, never in
// private mode or for an app the helper calls private, nothing personal kept; the planner may switch it off,
// never on; "Forget what Tact learned" clears what was learned this way. Every app and item is made up.
export default async ({ a, t, sleep, J, E, filler, acts, el }) => {
  await sleep(300);
  const D = globalThis.__done, IL = D.idleLearn, P = D.prefs;
  if (!IL) { t("idle menu learning exists", false, "no idleLearn on this page"); return; }
  const DIR = "/Users/test/.antdrive/menus/";
  const file = (b) => globalThis.__files?.get(DIR + b + ".json");
  const rec = (b) => { try { return JSON.parse(file(b) ?? "null"); } catch { return null; } };
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Example Other", bundle_id: "com.example.other", pid: 60 }, window: { title: "Example Other", frame: [0, 0, 900, 700] }, elements: [E("e1", "Button", "Refresh"), ...filler] });
  let editorVersion = "2.0 200";
  globalThis.__runningHook = () => ({ apps: [
    { name: "Example Editor", bundle_id: "com.example.editor", pid: 51, version: editorVersion, front: false },
    { name: "Example Vault", bundle_id: "com.example.vault", pid: 53, version: "1.0", front: false },
    { name: "Example Mail", bundle_id: "com.example.mail", pid: 52, version: "4.0 40", front: false }] });
  globalThis.__menusHook = (x) => {
    if (x.target_pid === 51) return { app: "Example Editor", bundle_id: "com.example.editor", version: editorVersion, items: [
      { path: ["File", "New Document"], enabled: true, keys: "cmd+n" }, { path: ["Format", "Show Ruler"], enabled: true, keys: "cmd+r" },
      { path: ["File", "Open Recent", "report-zq.txt"], enabled: true }, { path: ["Edit", "Send to zelda@example.com"], enabled: true },
      { path: ["Window", "Example window title"], enabled: true }, { path: ["File", "Share with", "Zelda Quartz"], enabled: true },
      { path: ["Insert", "Call 555-123-4567"], enabled: true }, { path: ["Format", "Bigger"], enabled: true, keys: "cmd+=" }] };
    if (x.target_pid === 53) return { private: true, items: [] };
    if (x.target_pid === 52) return { app: "Example Mail", bundle_id: "com.example.mail", version: "4.0 40", items: [{ path: ["Message", "Send Again"], enabled: true, keys: "cmd+shift+d" }] };
    return { same: true }; // (the app in front, read while it is used: nothing new)
  };
  const runs = () => (globalThis.__runningCalls ?? []).length;
  const reads = () => (globalThis.__menusCalls ?? []).filter((c) => c.target_pid);
  const DONE = J({ thought: "nothing more", risk: "none" }, { end: true, done: true, say: "Done." });

  // 1. Not idle long enough: nothing is read.
  IL.ms = 1e9; await sleep(1200);
  t("nothing is learned before Tact has been idle for a while", runs() === 0 && reads().length === 0, `${runs()} running-app lists, ${reads().length} menu reads`);

  // 2. While a task runs (the model takes 1.2 s here), still nothing, however short the idle time.
  IL.ms = 400; IL.every = 50;
  globalThis.__sampleDelayMs = 1200; globalThis.__sampleTexts = [DONE, DONE];
  await a.run("tidy up the example list");
  globalThis.__sampleDelayMs = 0;
  t("nothing is read while a task runs", reads().length === 0, `${reads().length} menu reads`);
  await sleep(150);
  t("  nor right after it ends (the idle time starts again then)", reads().length === 0, `${reads().length} menu reads`);

  // 3. Idle: one running app per idle stretch, by accessibility (the helper's menus read of that app).
  await sleep(400);
  const r1 = reads();
  t("once idle, one running app's menus are read, by its process (an accessibility read; nothing is opened)", r1.length === 1 && r1[0].target_pid === 51, JSON.stringify(r1));
  const ed = rec("com.example.editor");
  t("  kept in the menus cache, marked as learned ahead of time, with each item's shortcut", ed?.idle === true && ed.keys?.["Format > Show Ruler"] === "cmd+r" && ed.keys?.["File > New Document"] === "cmd+n" && ed.version === "2.0 200", JSON.stringify(ed));
  const text = [...(globalThis.__files ?? new Map()).entries()].filter(([k]) => k.startsWith(DIR)).map(([, v]) => String(v)).join("\n");
  t("  nothing personal is kept (a recent file, an address, a person, a phone number, the window list)", !/zq|zelda|quartz|555|Example window title/i.test(text) && (ed?.items ?? []).length === 3, text.slice(0, 300));
  t("  no menu was pressed or opened on screen (no step was sent)", !acts.some((x) => x.actions?.some((s) => s.action === "menu")), "");

  // 4. Next stretches: the app the helper calls private is not kept; then the next app.
  await sleep(1000);
  t("an app the helper calls private keeps nothing", file("com.example.vault") == null, String(file("com.example.vault")));
  t("  the next idle stretch reads the next app", rec("com.example.mail")?.keys?.["Message > Send Again"] === "cmd+shift+d", JSON.stringify(reads().map((c) => c.target_pid)));
  const n0 = reads().length; await sleep(700);
  t("apps already known at their version and helper version are not read again", reads().length === n0, JSON.stringify(reads().map((c) => c.target_pid)));
  editorVersion = "2.1 210"; await sleep(700);
  t("  an app updated since is read again", reads().length === n0 + 1 && rec("com.example.editor")?.version === "2.1 210", JSON.stringify(reads().map((c) => c.target_pid)));

  // 5. Private mode, and the switch off: nothing at all.
  editorVersion = "2.2 220"; IL.tried.clear();
  P.privateOn = true; let c0 = runs(); await sleep(700);
  t("in private mode nothing is read (not even the list of running apps)", runs() === c0 && reads().length === n0 + 1, `${runs() - c0} lists`);
  P.privateOn = false;
  globalThis.__sampleTexts = [J({ thought: "switch it off", risk: "none" }, { do: { action: "tact_setting", name: "learn installed apps", on: false } }, { end: true, done: true, say: "Switched off." }), DONE];
  await a.run("stop learning my installed apps in the background");
  t("the planner may switch background learning off", P.learnApps === false, a.lastSay);
  globalThis.__sampleTexts = [J({ thought: "switch it on", risk: "none" }, { do: { action: "tact_setting", name: "learn installed apps", on: true } }, { end: true, done: true, say: "Switched on." }), DONE];
  await a.run("learn my installed apps in the background again");
  t("  but never on (that is the user's own switch)", P.learnApps === false, a.lastSay);
  c0 = runs(); await sleep(700);
  t("  and switched off, nothing is read", runs() === c0, `${runs() - c0} lists`);
  P.learnApps = true;

  // 6. "Forget what Tact learned" clears the menus learned while idle.
  await el("learnforget").onclick?.();
  t("\"Forget what Tact learned\" clears the menus learned in the background", file("com.example.editor") === "{}" && file("com.example.mail") === "{}", `${file("com.example.editor")} / ${file("com.example.mail")}`);
  IL.ms = 1e9; globalThis.__runningHook = null; globalThis.__menusHook = null; globalThis.__obsHook = null;
};

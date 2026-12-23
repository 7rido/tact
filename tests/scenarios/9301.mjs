// What works in each app (1/3): after every step and task Tact notes, per app, what the request was for,
// how it was done (a click on a control by its role and plain name, a shortcut …), whether it worked and
// how long it took, in ~/.antdrive/learned.json. Never typed text, never a name that looks like a person's,
// nothing in private mode, from an always-hidden app or from a task the user asked not to remember. The
// file it starts with is malformed (run_smoke.sh's setup): it is read through the same rules and the bad
// parts dropped. Every name, text and app is made up.
export default async ({ a, t, sleep, J, E, filler, acts }) => {
  await sleep(300);
  const FILE = "/Users/test/.antdrive/learned.json";
  const read = () => { try { return JSON.parse(globalThis.__files?.get(FILE) ?? "null"); } catch { return "unreadable"; } };
  const P = globalThis.__done.prefs;
  let st = { updated: false }, hidden = false;
  globalThis.__obsHook = (o) => ({ ...o,
    app: hidden ? { name: "(private: not shared)", bundle_id: "", pid: 0, private: true } : { name: "Example Chat", bundle_id: "com.example.chat", pid: 41 },
    window: { title: "Example Chat", frame: [0, 0, 900, 700] },
    elements: hidden ? [] : [E("e1", "Button", "Refresh"), E("e2", "Row", "Zelda Quartz"), E("e3", "TextArea", "Message"), ...(st.updated ? [E("e4", "StaticText", "Updated")] : []), ...filler] });
  globalThis.__actResult = (x) => {
    if (x.action === "left_click" && x.element === "e1") { st.updated = true; return { index: 0, ok: true, ms: 1, via: x.prefer_click ? "click" : "ax", settle_ms: 180 }; }
    return { index: 0, ok: true, ms: 1 };
  };
  const DONE = J({ thought: "nothing more", risk: "none" }, { end: true, done: true, say: "Done." });
  const run = async (task, ...plans) => { st = { updated: false }; globalThis.__sampleTexts = [...plans, DONE, DONE]; acts.length = 0; await a.run(task); await sleep(150); };
  const refresh = J({ thought: "press refresh", risk: "none" }, { do: { action: "left_click", element: "e1" }, check: "Updated" }, { end: true, done: true, say: "Refreshed." });

  // 0. The malformed file it started with did no harm, and the first task works.
  await run("refresh list", refresh);
  let f = read();
  const app = f?.apps?.["com.example.chat"];
  const meth = app?.intents?.["refresh list"]?.methods ?? {};
  const m1 = Object.values(meth)[0];
  t("a malformed learned file is read through the rules (its bad parts dropped) and the task runs", /Refreshed|Done/.test(a.lastSay ?? "") && !!app && typeof app.intents === "object", a.lastSay);
  const kept = f?.apps?.["com.example.kept"]?.intents?.sidebar?.methods ?? {};
  t("  its good entry is kept as it was, the bad ones are gone (a typing step, a path for a name, junk)", JSON.stringify(Object.values(kept)) === JSON.stringify([{ steps: [{ action: "key", text: "cmd+alt+s", check: "Sidebar" }], risk: "other", ok: 2, fail: 0, last: "11", ms: 0, at: 0 }])
    && !("../elsewhere" in (f?.apps ?? {})) && !("bad key" in (app?.clicks ?? {})) && Object.keys(app?.pre ?? {}).length === 0, JSON.stringify(f).slice(0, 400));
  t("a task's outcome is recorded per app (bundle id), by its intent", !!m1, JSON.stringify(app));
  t("  with the way it was done (a click on a control by role and plain name) and its check", m1 && JSON.stringify(m1.steps) === JSON.stringify([{ action: "left_click", el: { role: "Button", label: "Refresh" }, check: "Updated" }]), JSON.stringify(m1?.steps));
  t("  whether it worked (1 of 1, no miss) and how long acting took", m1?.ok === 1 && m1?.fail === 0 && m1?.last === "1" && Number.isFinite(m1?.ms), JSON.stringify(m1));
  const ck = app?.clicks?.['Button "Refresh"'];
  t("  and, per role, that AXPress did it and the screen settled in 180 ms", ck?.ax?.[0] === 1 && ck?.click?.[0] === 0 && ck?.settle === 180 && app?.clicks?.Button?.ax?.[0] === 1, JSON.stringify(app?.clicks));

  // 1. A way that didn't work is counted too: a shortcut missed, then the click worked.
  await run("reload list", J({ thought: "the key", risk: "none" }, { do: { action: "key", text: "cmd+r" }, check: "Updated" }), refresh);
  f = read();
  const rl = f?.apps?.["com.example.chat"]?.intents?.["reload list"]?.methods ?? {};
  t("a miss is recorded against its way (cmd+r 0/1), the way that then worked for (the click 1/1)", rl["key cmd+r"]?.fail === 1 && rl["key cmd+r"]?.ok === 0 && rl['left click Button "Refresh"']?.ok === 1, JSON.stringify(rl));

  // 2. Nothing personal: a made-up contact and typed text.
  const before = JSON.stringify(read());
  await run("Open the chat with Zelda Quartz and type hello from the example zq-77",
    J({ thought: "open the chat, type", risk: "none" }, { do: { action: "left_click", element: "e2" } }, { do: { action: "left_click", element: "e3" } }, { do: { action: "type", text: "hello from the example zq-77" } }, { end: true, done: true, say: "Typed it." }));
  await run("message zelda quartz", J({ thought: "open the chat", risk: "none" }, { do: { action: "left_click", element: "e2" } }, { end: true, done: true, say: "Opened it." }));
  await run("open the thread with the example contact", J({ thought: "open it", risk: "none" }, { do: { action: "left_click", element: "e2" } }, { end: true, done: true, say: "Opened it." }));
  const text = globalThis.__files?.get(FILE) ?? "";
  t("a made-up contact name (spoken capitalised, or in lowercase) is never stored", !/zelda|quartz|contact|thread/i.test(text), text.slice(0, 300));
  t("  nor the typed text, nor the field it went into", !/hello from|zq-77|example zq|Message/.test(text), text.slice(0, 300));
  t("  (those tasks added nothing: no intent of theirs, no click on a row)", JSON.stringify(read()) === before, text.slice(0, 300));

  // 3. Private mode, an always-hidden app, "don't remember this": nothing at all.
  P.privateOn = true; await run("refresh list", refresh); P.privateOn = false;
  t("in private mode nothing is recorded", JSON.stringify(read()) === before, JSON.stringify(read()?.apps?.["com.example.chat"]?.intents?.["refresh list"]));
  hidden = true; await run("refresh list", J({ thought: "press it", risk: "none" }, { do: { action: "key", text: "cmd+r" } }, { end: true, done: true, say: "Done." })); hidden = false;
  t("an always-hidden app (shown as private, no bundle id) records nothing", JSON.stringify(read()) === before && !("" in (read()?.apps ?? {})), Object.keys(read()?.apps ?? {}).join(","));
  await run("refresh list and don't remember this", refresh);
  t("a task the user asked not to remember records nothing", JSON.stringify(read()) === before, "");
  globalThis.__actResult = null;
};

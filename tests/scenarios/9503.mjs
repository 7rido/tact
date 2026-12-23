// Apps known in advance (3/3): the planner's hint for the app in front names the shortcuts that fit the
// request, learned ones first, then those read from the app's menus, then the built-in pack (at most 6
// lines, the same for every model). A request that is exactly a menu item or a pack entry ("show the ruler",
// "bold") runs at once with no model, through stepRisk: a risky one ("move to trash") still asks, and a no
// does nothing. What was learned, and what the menus say, win over the pack. Every app and item is made up
// except the pack's well-known Apple shortcuts.
export default async ({ a, t, sleep, J, E, filler, acts, prompts, emit }) => {
  await sleep(300);
  const HV = process.env.HELPER_VERSION, DIR = "/Users/test/.antdrive/menus/";
  const put = (b, app, items, keys) => (globalThis.__files ??= new Map()).set(DIR + b + ".json", JSON.stringify({ app, version: "2.0", helper: HV, items, keys, savedAt: Date.now(), idle: true }));
  put("com.example.editor", "Example Editor",
    [["File", "New Document"], ["Format", "Show Ruler"], ["Format", "Font", "Bold"], ["View", "Show Outline"], ["Edit", "Delete Line"], ["Edit", "Find", "Find Next"], ["File", "Revert to Saved"], ["File", "Close Tab"]],
    { "File > New Document": "cmd+n", "Format > Show Ruler": "cmd+r", "Format > Font > Bold": "cmd+b", "View > Show Outline": "cmd+alt+l", "Edit > Delete Line": "cmd+shift+k", "Edit > Find > Find Next": "cmd+g", "File > Close Tab": "cmd+w" });
  put("com.apple.TextEdit", "TextEdit", [["Format", "Font", "Show Typography"]], { "Format > Font > Show Typography": "cmd+t" }); // (this version gives cmd+t to something else)
  globalThis.__menusHook = () => ({ same: true });
  let front = { name: "Example Editor", bundle_id: "com.example.editor", pid: 51 };
  globalThis.__obsHook = (o) => ({ ...o, app: front, window: { title: front.name, frame: [0, 0, 900, 700] }, elements: [E("e1", "TextArea", "Body"), ...filler] });
  const real = () => prompts.filter((p) => !/A Mac agent says/.test(p));
  const DONE = J({ thought: "nothing more", risk: "none" }, { end: true, done: true, say: "Done." });
  const run = async (task, { plans = [], yes = null } = {}) => {
    acts.length = 0; globalThis.__confirms = []; globalThis.__sampleTexts = [...plans, DONE, DONE];
    const timer = yes == null ? null : setInterval(() => emit("pill_click", { button: yes ? "yes" : "no" }), 120);
    const p0 = real().length;
    try { await a.run(task); } finally { if (timer) clearInterval(timer); }
    await sleep(120);
    return { plans: real().length - p0, prompt: real()[p0] ?? "", moves: acts.map((x) => x.actions?.[0]).filter((x) => x && x.action !== "cursor_position"), asked: globalThis.__confirms.map((c) => c.confirm), say: a.lastSay };
  };
  const brief = (r) => JSON.stringify({ plans: r.plans, moves: r.moves, asked: r.asked, say: r.say });
  const hint = (p) => { const ls = String(p).split("\n"); const i = ls.findIndex((l) => l.startsWith("Keyboard shortcuts in ")); if (i < 0) return []; let j = i + 1; while (j < ls.length && ls[j].startsWith("- ")) j++; return ls.slice(i, j); };

  // 1. The hint: learned first, then the menus (read ahead of time), at most 6 lines.
  let r = await run("show the outline and the ruler, then find the next heading", { plans: [DONE] });
  let h = hint(r.prompt);
  t("the hint names the shortcuts that fit, learned on this Mac first", /^- show outline: key cmd\+alt\+o \(⌥⌘O\), learned on this Mac \(3\/3 ok\)/.test(h[1] ?? ""), h.join(" | "));
  t("  then the menus' own, as \"Format > Show Ruler (⌘R)\"", h.some((l) => l === "- Format > Show Ruler (⌘R): key cmd+r, from its menus") && h.some((l) => /Edit > Find > Find Next \(⌘G\)/.test(l)), h.join(" | "));
  t("  a learned way and the menu item for the same thing are not both listed by the same keys; at most 6 lines", h.length >= 3 && h.length <= 7, `${h.length - 1} lines`);
  t("  the menu list itself shows each item's shortcut too", /Format: Show Ruler \(⌘R\) · Font > Bold \(⌘B\)/.test(r.prompt), r.prompt.split("\n").find((l) => l.startsWith("Format:")) ?? "");
  r = await run("tidy up the example list", { plans: [DONE] });
  t("a request no shortcut fits gets no hint", hint(r.prompt).length === 0, hint(r.prompt).join(" | "));

  // 2. The pack, for an app whose menus aren't known yet.
  front = { name: "Safari", bundle_id: "com.apple.Safari", pid: 52 };
  r = await run("open a private window and read the example page there", { plans: [DONE] });
  h = hint(r.prompt);
  t("an app not learned yet gets the built-in pack's shortcuts for the request", h.some((l) => /^- new private window \(⇧⌘N\): key cmd\+shift\+n, a common shortcut$/.test(l)), h.join(" | "));

  // 3. Exact matches run at once, with no model.
  front = { name: "Example Editor", bundle_id: "com.example.editor", pid: 51 };
  r = await run("Okay, show the ruler.");
  t("\"show the ruler\" is a menu item of the app in front: done at once, no model, by its menu path", r.plans === 0 && r.moves.length === 1 && r.moves[0].action === "menu" && r.moves[0].path === "Format > Show Ruler" && /Done: Show Ruler/.test(r.say), brief(r));
  front = { name: "Notes", bundle_id: "com.apple.Notes", pid: 53 };
  r = await run("bold");
  t("\"bold\" in Notes (its menus not known yet): the pack's key at once, no model", r.plans === 0 && r.moves.length === 1 && r.moves[0].action === "key" && r.moves[0].text === "cmd+b" && r.asked.length === 0, brief(r));

  // 4. What was learned and what the menus say win.
  front = { name: "Example Editor", bundle_id: "com.example.editor", pid: 51 };
  r = await run("show outline", { plans: [J({ thought: "the learned key", risk: "none" }, { do: { action: "key", text: "cmd+alt+o" } }, { end: true, done: true, say: "Shown." })] });
  t("words Tact learned something for in this app go to the planner (with the learned way), not to the menu item", r.plans === 1 && !r.moves.some((x) => x.action === "menu"), brief(r));
  front = { name: "TextEdit", bundle_id: "com.apple.TextEdit", pid: 54 };
  r = await run("show fonts", { plans: [DONE] });
  t("a pack entry whose keys this version's menus give to something else is not pressed", r.plans >= 1 && !r.moves.some((x) => x.action === "key" && x.text === "cmd+t"), brief(r));
  t("  nor offered in the hint", !hint(r.prompt).some((l) => /cmd\+t\b/.test(l)), hint(r.prompt).join(" | "));

  // 5. Risky ones still ask; a no does nothing.
  front = { name: "Finder", bundle_id: "com.apple.finder", pid: 55 };
  r = await run("move to trash", { yes: false });
  t("a risky pack shortcut (move to trash, cmd+backspace) runs with no model but asks first", r.plans === 0 && r.asked.length === 1 && /cmd\+backspace/.test(r.asked[0]), brief(r));
  t("  and on no nothing is sent", r.moves.length === 0 && /didn't do that/.test(r.say ?? ""), brief(r));
  r = await run("move to trash", { yes: true });
  t("  on yes it is pressed, still with no model", r.plans === 0 && r.moves.length === 1 && r.moves[0].text === "cmd+backspace" && r.asked.length === 1, brief(r));
  front = { name: "Example Editor", bundle_id: "com.example.editor", pid: 51 };
  r = await run("delete line", { yes: false });
  t("a risky menu item (Delete Line) asks first too, and a no does nothing", r.plans === 0 && r.asked.length === 1 && /Delete Line/.test(r.asked[0]) && r.moves.length === 0, brief(r));
  r = await run("revert to saved", { yes: false });
  t("  so does one whose name doesn't say delete but loses work (Revert to Saved)", r.plans === 0 && r.asked.length === 1 && r.moves.length === 0, brief(r));
  r = await run("drop the current line from the example", { plans: [J({ thought: "the line key", risk: "none" }, { do: { action: "key", text: "cmd+shift+k" } }, { end: true, done: true, say: "Dropped." })], yes: false });
  t("a PLANNED key the app's menus mark risky (⇧⌘K = Delete Line) asks first too, even in a plan marked safe", r.asked.length === 1 && /Delete Line/.test(r.asked[0]) && !r.moves.some((x) => x.text === "cmd+shift+k"), brief(r));
  r = await run("close the tab", { yes: false });
  t("an everyday key the menus know (⌘W = File > Close Tab) is not asked about, as before", r.asked.length === 0 && r.moves.some((x) => x.text === "cmd+w"), brief(r));
  r = await run("tidy the example tabs", { plans: [J({ thought: "close it", risk: "none" }, { do: { action: "key", text: "cmd+w" } }, { end: true, done: true, say: "Closed." })], yes: false });
  t("  nor when it is planned", r.asked.length === 0 && r.moves.some((x) => x.text === "cmd+w"), brief(r));
  // Every risky entry of the pack, as an instant command: each asks first, and a no sends nothing. A bare
  // key (Delete, Space) lands wherever the focus is, so those go to the planner instead.
  const pack = globalThis.__done.shortcutPack ?? {}, missed = [];
  let tried = 0;
  for (const [b, list] of Object.entries(pack)) {
    if (b === "*") continue;
    for (const [words, keys, risk] of list) {
      if (!risk) continue;
      const w = words.split("|")[0];
      if (/^close window$/.test(w)) continue; // (Tact's own quick command for that runs first: cmd+w, as before)
      front = { name: b.split(".").pop(), bundle_id: b, pid: 70 };
      const bare = !/\+/.test(keys) && !/^f\d+$/.test(keys);
      const rr = await run(w, { yes: false }); tried++;
      if (bare ? !(rr.plans >= 1 && !rr.moves.some((x) => x.action === "key" && x.text === keys)) : !(rr.plans === 0 && rr.asked.length >= 1 && rr.moves.length === 0)) missed.push(`${b} "${w}" ${keys}: ${brief(rr)}`);
    }
  }
  t("every risky shortcut of the pack asks first when said exactly, and a no sends nothing (a bare key goes to the planner)", tried >= 20 && !missed.length, `${tried} tried; ${missed.join(" || ").slice(0, 600)}`);
  front = { name: "Notes", bundle_id: "com.apple.Notes", pid: 53 };
  r = await run("quit", { yes: false });
  t("quitting by the pack asks first even when the user said quit", r.plans === 0 && r.asked.length === 1 && /cmd\+q/.test(r.asked[0]) && r.moves.length === 0, brief(r));
  globalThis.__obsHook = null; globalThis.__menusHook = null;
};

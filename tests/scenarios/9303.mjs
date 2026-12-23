// What works in each app (3/3): a step that only worked once another was done first (here: cmd+f only
// once the note's text area has the keys) gets that step added by itself next time, unless it is so
// already. A control where AXPress did nothing but a real click worked is clicked for real from then on
// (prefer_click), at once. The planner may turn learning off, never on; "Forget what Tact learned"
// clears it all. Every app and name is made up.
export default async ({ a, t, sleep, J, E, filler, acts, prompts, el }) => {
  await sleep(300);
  const FILE = "/Users/test/.antdrive/learned.json";
  const read = () => { try { return JSON.parse(globalThis.__files?.get(FILE) ?? "null"); } catch { return null; } };
  const P = globalThis.__done.prefs;
  let st = {};
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Example Notes", bundle_id: "com.example.notes", pid: 43 }, window: { title: "Example Notes", frame: [0, 0, 900, 700] },
    elements: [{ ...E("e1", "TextArea", "Note body"), ...(st.focused ? { focused: true } : {}) }, E("e2", "Button", "Refresh"),
      ...(st.find ? [E("e20", "StaticText", "Find bar")] : []), ...(st.updated ? [E("e21", "StaticText", "Updated")] : []), ...filler] });
  globalThis.__actResult = (x) => {
    if (x.action === "left_click" && x.element === "e1") st.focused = true;
    if (x.action === "key" && x.text === "cmd+f" && st.focused) st.find = true;
    if (x.action === "left_click" && x.element === "e2") { if (x.prefer_click) st.updated = true; return { index: 0, ok: true, ms: 1, via: x.prefer_click ? "click" : "ax", settle_ms: 90 }; }
    return { index: 0, ok: true, ms: 1 };
  };
  const real = () => prompts.filter((p) => !/A Mac agent says/.test(p));
  const DONE = J({ thought: "nothing more", risk: "none" }, { end: true, done: true, say: "Done." });
  const run = async (task, plans, start = {}) => {
    st = { ...start }; acts.length = 0; globalThis.__sampleTexts = [...plans, DONE, DONE];
    const p0 = real().length;
    await a.run(task); await sleep(150);
    return { plans: real().length - p0, prompt: real()[p0] ?? "", moves: acts.map((x) => x.actions?.[0]).filter((x) => x && x.action !== "cursor_position"), say: a.lastSay };
  };
  const brief = (r) => JSON.stringify({ plans: r.plans, moves: r.moves, say: r.say });
  const FIND = J({ thought: "the find key", risk: "none" }, { do: { action: "key", text: "cmd+f" }, check: "Find bar" }, { end: true, done: true, say: "The find bar shows." });
  const REFRESH = J({ thought: "press refresh", risk: "none" }, { do: { action: "left_click", element: "e2" }, check: "Updated" }, { end: true, done: true, say: "Refreshed." });

  // 1. A prerequisite is learned: cmd+f missed, then the text area was clicked and cmd+f worked.
  let r = await run("show the find bar", [FIND, J({ thought: "focus the note first", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "key", text: "cmd+f" }, check: "Find bar" }, { end: true, done: true, say: "The find bar shows." })]);
  const pre = read()?.apps?.["com.example.notes"]?.pre?.["key cmd+f"];
  t("a prerequisite is learned (cmd+f works only after the note's text area is clicked)", JSON.stringify(pre?.step) === JSON.stringify({ action: "left_click", el: { role: "TextArea", label: "Note body" } }) && pre.n === 1, `${brief(r)} | ${JSON.stringify(read()?.apps?.["com.example.notes"]?.pre)}`);
  // 2. … and applied: a plan of cmd+f alone gets the click first, by itself, and works in one plan.
  r = await run("open the find bar", [FIND]);
  t("it is applied: the click is added before cmd+f, and one plan does it", r.plans === 1 && r.moves.length === 2 && r.moves[0].action === "left_click" && r.moves[0].element === "e1" && r.moves[1].text === "cmd+f" && st.find, brief(r));
  t("  the planner is told about it too", /- key cmd\+f worked only after left click TextArea "Note body"/.test(r.prompt), r.prompt.split("\n").filter((l) => /worked/.test(l)).join(" | "));
  r = await run("bring up the find bar", [FIND], { focused: true });
  t("  not when it is so already (the text area has the keys)", r.moves.length === 1 && r.moves[0].text === "cmd+f", brief(r));

  // 3. AXPress against a real click: AXPress did nothing, the real click worked, so the next task clicks for real at once.
  r = await run("refresh notes", [REFRESH, REFRESH]);
  const ck = read()?.apps?.["com.example.notes"]?.clicks?.['Button "Refresh"'];
  t("AXPress that did nothing, then a real click in the same task (prefer_click), are both learned", r.moves.length === 2 && !r.moves[0].prefer_click && r.moves[1].prefer_click === true && ck?.ax?.[1] === 1 && ck?.click?.[0] === 1, `${brief(r)} | ${JSON.stringify(ck)}`);
  r = await run("refresh the list", [REFRESH]);
  t("the next task clicks it for real at once: one step, one plan", r.plans === 1 && r.moves.length === 1 && r.moves[0].prefer_click === true && st.updated, brief(r));
  t("  and the planner is told", /- Button "Refresh": AXPress did nothing \(1x\), a real click works \(1x\)/.test(r.prompt), r.prompt.split("\n").filter((l) => /AXPress/.test(l)).join(" | "));

  // 4. The planner may turn learning off, never on.
  r = await run("start learning what works", [J({ thought: "switch it", risk: "none" }, { do: { action: "tact_setting", name: "learning", on: true } }, { end: true, done: true, say: "On." })]);
  t("the planner can't turn learning on", P.learnWhat !== false && r.moves.length === 0, `${P.learnWhat} ${brief(r)}`);
  r = await run("stop learning what works", [J({ thought: "switch it", risk: "none" }, { do: { action: "tact_setting", name: "learning", on: false } }, { end: true, done: true, say: "Off." })]);
  t("  but it can turn it off", P.learnWhat === false && el("learnon").checked === false, `${P.learnWhat}`);
  const off0 = globalThis.__files.get(FILE);
  r = await run("refresh list", [REFRESH]);
  t("  then nothing is learned nor offered, and no real click is forced", globalThis.__files.get(FILE) === off0 && !/What worked before/.test(r.prompt) && !r.moves[0]?.prefer_click, brief(r));
  el("learnon").checked = true; await el("learnon").onchange({ target: el("learnon") }); await sleep(50);
  t("the user's setting turns it back on (and is saved)", P.learnWhat === true && JSON.parse([...globalThis.__files.entries()].find(([k]) => k.endsWith("prefs.json"))?.[1] ?? "{}").learnWhat === true);

  // 5. "Forget what Tact learned" clears everything.
  await el("learnforget").onclick();
  await sleep(50);
  t("Forget empties the learned file", JSON.stringify(read()) === JSON.stringify({ v: 1, apps: {} }), globalThis.__files.get(FILE));
  r = await run("find bar", [FIND, DONE]);
  t("  no step is added first any more", r.moves.length === 1 && r.moves[0].text === "cmd+f" && !st.find, brief(r));
  r = await run("list refresh", [REFRESH, DONE]);
  t("  no real click is forced, and the planner is told nothing of either", !r.moves[0]?.prefer_click && !/AXPress did nothing|worked only after/.test(r.prompt), brief(r));
  globalThis.__actResult = null;
};

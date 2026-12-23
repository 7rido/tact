// What works in each app (2/3), whatever model plans: every plan's prompt gets the same short "What worked
// before in <App>" section, whether Claude in the app or a model of the user's own through the helper plans
// it. A way that won clearly (5 of 5 here) runs at once as a learned skill, with no model call, and still
// asks first for a risky step. Each model answer takes 700 ms here, to measure what a skill saves.
// Every app, name and key is made up.
export default async ({ a, t, sleep, J, E, filler, acts, prompts, emit }) => {
  await sleep(300);
  const MODEL_MS = 700;
  let st = {};
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Example Editor", bundle_id: "com.example.editor", pid: 42 }, window: { title: "Example Editor", frame: [0, 0, 900, 700] },
    elements: [E("e1", "Button", "Format"), E("e2", "Button", "Delete"), ...(st.outline ? [E("e20", "StaticText", "Outline")] : []), ...(st.gone ? [E("e21", "StaticText", "Deleted")] : []), ...filler] });
  globalThis.__actResult = (x) => {
    if (x.action === "key" && x.text === "cmd+alt+o") st.outline = true;
    if (x.action === "left_click" && x.element === "e2") st.gone = true;
    return { index: 0, ok: true, ms: 1 };
  };
  const plans = () => prompts.filter((p) => !/A Mac agent says/.test(p)).length;
  const llm = () => (globalThis.__llm ?? []).filter((x) => !/A Mac agent says/.test(x.prompt ?? "")).length;
  const note = (p) => { const ls = String(p ?? "").split("\n"); const i = ls.findIndex((l) => l.startsWith("What worked before in")); if (i < 0) return ""; let j = i + 1; while (j < ls.length && ls[j].startsWith("- ")) j++; return ls.slice(i, j).join("\n"); };
  const OUTLINE = J({ thought: "the outline key", risk: "none" }, { do: { action: "key", text: "cmd+alt+o" }, check: "Outline" }, { end: true, done: true, say: "The outline shows." });
  const run = async (task, plan, { yes = null } = {}) => {
    st = {}; acts.length = 0; globalThis.__confirms = [];
    if (plan) globalThis.__sampleTexts = [plan, J({ thought: "done", risk: "none" }, { end: true, done: true, say: "Done." })];
    const timer = yes == null ? null : setInterval(() => emit("pill_click", { button: yes ? "yes" : "no" }), 150);
    const p0 = plans(), l0 = llm(), t0 = performance.now();
    try { await a.run(task); } finally { if (timer) clearInterval(timer); }
    const ms = performance.now() - t0;
    await sleep(150);
    return { ms, plans: plans() - p0, llm: llm() - l0, moves: acts.map((x) => x.actions?.[0]).filter((x) => x && x.action !== "cursor_position"), asked: globalThis.__confirms.map((c) => c.confirm), say: a.lastSay };
  };

  // 1. Four times by planning; the fifth plan's prompt carries what worked.
  for (let i = 0; i < 4; i++) await run("show outline", OUTLINE);
  globalThis.__sampleDelayMs = MODEL_MS;
  const planned = await run("show outline", OUTLINE);
  globalThis.__sampleDelayMs = 0;
  const p5 = prompts.filter((p) => !/A Mac agent says/.test(p)).at(-1);
  t("planned 5 times, one model call each", planned.plans === 1 && planned.moves.length === 1, JSON.stringify(planned));
  t("the planner is told what worked before in this app", /What worked before in Example Editor/.test(note(p5)) && /- show outline: key cmd\+alt\+o \(4\/4 ok\)/.test(note(p5)), note(p5));

  // 2. The same section, word for word, for Claude in the app and for a model of the user's own (DeepSeek, through the helper).
  globalThis.__sampleTexts = [J({ thought: "just a question", risk: "none" }, { end: true, done: true, say: "It's the outline." })];
  await a.run("outline status");
  const viaClaude = note(prompts.filter((p) => !/A Mac agent says/.test(p)).at(-1));
  const tier = globalThis.document.getElementById("tier"), tier0 = tier.value;
  tier.value = "ext:deepseek:deepseek-flash";
  globalThis.__llmTexts = [J({ thought: "just a question", risk: "none" }, { end: true, done: true, say: "It's the outline." })];
  const l0 = llm();
  await a.run("outline status");
  const viaOwn = note((globalThis.__llm ?? []).filter((x) => !/A Mac agent says/.test(x.prompt ?? "")).at(-1)?.prompt);
  tier.value = tier0;
  t("the provider of the user's own was the one asked", llm() === l0 + 1, `${llm() - l0} call(s)`);
  t("the section is the same for both providers", !!viaClaude && viaClaude === viaOwn && /show outline: key cmd\+alt\+o \(5\/5 ok\)/.test(viaOwn), JSON.stringify({ viaClaude, viaOwn }));

  // 3. A clear winner (5 of 5): runs at once, with no model call.
  const skill = await run("show outline");
  t("a clear winner runs as a learned skill: no model call", skill.plans === 0 && skill.llm === 0 && skill.moves.length === 1 && skill.moves[0].action === "key" && skill.moves[0].text === "cmd+alt+o", JSON.stringify(skill));
  t("  it said so, and its stats say so", /Done: show outline/.test(skill.say) && /learned in this app, no model/.test(a.lastStats ?? ""), `${skill.say} | ${a.lastStats}`);
  t(`  time: planned ${Math.round(planned.ms)} ms (model ${MODEL_MS} ms) against learned ${Math.round(skill.ms)} ms`, skill.ms < planned.ms - MODEL_MS / 2, `saved ${Math.round(planned.ms - skill.ms)} ms`);
  const other = await run("please show the outline");
  t("  the same intent in other words runs it too", other.plans === 0 && other.moves.length === 1, JSON.stringify(other));

  // 4. A risky way that won: no model call, but it still asks first, and a no does nothing.
  const DEL = J({ thought: "delete it", risk: "delete" }, { do: { action: "left_click", element: "e2" }, check: "Deleted" }, { end: true, done: true, say: "Deleted." });
  for (let i = 0; i < 5; i++) { const r = await run("delete note", DEL, { yes: true }); if (i === 0) t("the risky way asks first while it is planned", r.asked.length === 1 && r.moves.length === 1, JSON.stringify(r)); }
  const risky = await run("delete note", null, { yes: false });
  t("a risky learned skill runs with no model call, yet asks first", risky.plans === 0 && risky.llm === 0 && risky.asked.some((q) => /Delete/.test(q)), JSON.stringify(risky));
  t("  and on no nothing is done", risky.moves.length === 0 && /didn't do that/.test(risky.say), JSON.stringify(risky));
  const again = await run("delete note", null, { yes: true });
  t("  on yes it is done, still with no model call", again.plans === 0 && again.moves.length === 1 && again.asked.length === 1, JSON.stringify(again));
  globalThis.__actResult = null;
};

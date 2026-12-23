// A request in two parts whose first part is a plain, harmless command ("scroll down and click the second
// result"): that part runs at once with no model, and the planner is told it was done and plans only the
// rest. A risky or unclear first part waits for the plan as before. Everything here is made up.
// (Idea from TerpPilot, Apache 2.0: reflex.parts / run.quickly.)
const MODEL_MS = 700;
export default async ({ a, t, sleep, J, E, filler, acts, prompts }) => {
  await sleep(300);
  const moves = () => acts.map((x) => x.actions?.[0]).filter((x) => x && !["cursor_position", "files"].includes(x.action));
  const run = async (task, els, plan, answer = null) => {
    globalThis.__obsHook = (o) => ({ ...o, app: { ...(o.app ?? {}), name: "Safari" }, elements: [...els, ...filler] });
    globalThis.__sampleDelayMs = MODEL_MS;
    globalThis.__sampleTexts = [plan, J({ thought: "done", risk: "none" }, { end: true, done: true, say: "Done." })];
    globalThis.__confirms = []; acts.length = 0; const p0 = prompts.length;
    let firstAt = null; const t0 = Date.now();
    const watch = setInterval(() => { if (firstAt == null && moves().length) firstAt = Date.now() - t0; }, 2);
    const no = answer ? setInterval(() => __emit("pill_click", { button: answer }), 250) : null; // (ignored while nothing asks)
    await a.run(task); clearInterval(watch); clearInterval(no); await sleep(150);
    const plan0 = prompts.slice(p0).find((p) => !/A Mac agent says/.test(p)) ?? "";
    return { firstAt, moves: moves(), asked: globalThis.__confirms.map((c) => c.confirm), told: /already done, with no model/.test(plan0), plan0 };
  };
  const CLICK1 = J({ thought: "click it", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Clicked." });
  const result = [E("e1", "Link", "Example result two"), E("e2", "Link", "Example result one")];

  // 1. Scroll first, then the plan: the scroll moves before the model answers.
  let r = await run("scroll down and click the second result", result, CLICK1);
  const splitMs = [r.firstAt];
  t("scroll down and click the second result: the scroll runs before the model answers", r.firstAt != null && r.firstAt < MODEL_MS && r.moves[0]?.action === "scroll", JSON.stringify({ first: r.firstAt, moves: r.moves }));
  t("  and the planner is told it was done and to do only the rest", r.told && /do only the rest: "click the second result"/.test(r.plan0));
  t("  one scroll, then the click (nothing done twice)", r.moves.filter((x) => x.action === "scroll").length === 1 && r.moves[1]?.action === "left_click", JSON.stringify(r.moves));

  // 2. A navigation key first ("press escape, then …").
  r = await run("press escape, then click the second result", result, CLICK1);
  splitMs.push(r.firstAt);
  t("press escape, then …: the key runs before the model answers", r.firstAt != null && r.firstAt < MODEL_MS && r.moves[0]?.action === "key" && /escape/i.test(r.moves[0]?.text), JSON.stringify({ first: r.firstAt, moves: r.moves }));

  // 3. The rest is risky: the scroll still runs early, the click on Delete still asks.
  r = await run("scroll down and click the delete button", [E("e1", "Button", "Delete"), E("e2", "Link", "Example result one")],
    J({ thought: "delete it", risk: "delete" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Deleted." }), "no");
  t("scroll down and click delete: one scroll, then it asks before the click", r.moves.length === 1 && r.moves[0].action === "scroll" && r.asked.some((q) => /delete/i.test(q)), JSON.stringify({ moves: r.moves, asked: r.asked }));

  // 4. First parts that never run early.
  const late = async (task, els = result) => { const x = await run(task, els, CLICK1); return x.firstAt == null || x.firstAt >= MODEL_MS ? null : x; };
  const notEarly = [];
  for (const task of ["click the second result and scroll down", "search for salt and pepper", "scroll down until you see the example heading and click it",
    "keep scrolling and tell me when you see the example picture", "type hello and scroll down", "scroll down and then a bit more please",
    "open the example settings and click the second result", "go back and click the second result", "scroll down and click this"]) {
    const x = await late(task);
    if (x) notEarly.push({ task, moves: x.moves, first: x.firstAt });
  }
  t("no early step for a click, a search, a scroll that only goes with the rest, typing, an unknown app, a key that isn't harmless or words about the pointer", !notEarly.length, JSON.stringify(notEarly));
  const clickFirst = await run("click the delete button and scroll down", [E("e1", "Button", "Delete")], CLICK1, "no");
  t("a risky first part (click Delete, then scroll) is never done early: it asks first", clickFirst.moves.length === 0 && clickFirst.asked.some((q) => /delete/i.test(q)), JSON.stringify(clickFirst));

  // 5. A plain one-part request is unchanged.
  r = await run("click the second result", result, CLICK1);
  t("one part: the plan alone, no note", !r.told && r.moves.length === 1, JSON.stringify(r.moves));
  console.log(`MEASURE task start -> first move, two-part requests: ${JSON.stringify(splitMs)} ms (model takes ${MODEL_MS} ms)`);
};

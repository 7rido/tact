// Tact's own cursor buds out of the button while a task runs (Mac helper). While the task acts on the
// screen, the page keeps a `cursor` field in its pill messages. The field names the targets of the steps
// to come as soon as their plan lines arrive, so the cursor can set off while the step before is still
// under way, and a ring goes before every click. The field is gone once the task ends or is stopped. It
// is never sent with the setting off, and a task takes no longer with it on. Everything shown is made up.
export default async ({ a, t, sleep, J, E, filler, el }) => {
  await sleep(300);
  const N = [1, 2, 3, 4, 5];
  const els = N.map((i) => E("e" + i, "Button", "Example " + i, { frame: [100 * i, 200, 80, 30] }));
  globalThis.__obsHook = (o) => ({ ...o, elements: [...els, ...filler.filter((f) => Number(f.id.slice(1)) > 5)] });
  const P = (i) => [100 * i + 40, 215]; // the middle of Example i, in screen points
  const PLAN = J({ thought: "five example clicks", risk: "none" }, ...N.map((i) => ({ do: { action: "left_click", element: "e" + i } })), { end: true, done: true, say: "Clicked them." });
  const pills = () => globalThis.__pills ?? [];
  let snaps = [];
  globalThis.__actResult = (x) => { snaps.push({ el: x.element, last: pills().at(-1), hl: (globalThis.__highlights ?? []).length }); return { index: 0, ok: true, ms: 1 }; };
  const run = async (task, mid) => {
    globalThis.__sampleTexts = [PLAN, J({ thought: "done", risk: "none" }, { end: true, done: true, say: "Done." })];
    snaps = []; const p0 = pills().length;
    const t0 = performance.now(), r = a.run(task);
    if (mid) await mid();
    await r;
    const ms = performance.now() - t0;
    await sleep(300); // (the button is told the state at least every 250 ms)
    return { ms, sent: pills().slice(p0) };
  };
  const same = (p, q) => Array.isArray(p) && Array.isArray(q) && Math.abs(p[0] - q[0]) <= 1 && Math.abs(p[1] - q[1]) <= 1;

  t("the setting starts on", el("budcursor").checked === true);
  let r = await run("click the five example buttons");
  t("five clicks were made", snaps.length === 5, snaps.map((s) => s.el).join(","));
  t("while the task runs, the button is told to keep Tact's cursor out", snaps.every((s) => Array.isArray(s.last?.cursor)), JSON.stringify(snaps.map((s) => s.last?.cursor)));
  t("  each click's own target leads the list", snaps.every((s, k) => same(s.last?.cursor?.[0], P(k + 1))), JSON.stringify(snaps.map((s) => s.last?.cursor?.[0])));
  t("  the next step's target is known before the step before it is done (the cursor sets off early)",
    snaps.slice(0, 4).every((s, k) => same(s.last?.cursor?.[1], P(k + 2))), JSON.stringify(snaps.map((s) => s.last?.cursor?.[1])));
  t("  a ring goes before every click (the step's target, for sure)", snaps.every((s, k) => s.hl >= k + 1), snaps.map((s) => s.hl).join(","));
  const end = r.sent.at(-1);
  t("once the task is done, the cursor goes home (no cursor field)", end && !("cursor" in end) && end.state !== "working", JSON.stringify(end));

  // Stopped half way: it goes home too.
  globalThis.__actDelayMs = 250;
  r = await run("click the five example buttons again", async () => { await sleep(600); a.stop("Stopped: you pressed Stop."); });
  globalThis.__actDelayMs = 0;
  t("stopped half way: the cursor was out, then goes home", r.sent.some((p) => Array.isArray(p.cursor)) && !("cursor" in (r.sent.at(-1) ?? {})) && snaps.length < 5,
    `${snaps.length} clicks, last ${JSON.stringify(r.sent.at(-1))}`);

  // The setting off: never sent, and remembered.
  el("budcursor").checked = false; await el("budcursor").onchange({ target: el("budcursor") });
  r = await run("click the five example buttons once more");
  t("with the setting off, the button is never told to bring the cursor out", snaps.length === 5 && r.sent.every((p) => !("cursor" in p)), r.sent.length);
  const saved = [...(globalThis.__files ?? new Map()).entries()].find(([k]) => k.endsWith("prefs.json"))?.[1];
  t("  and that is remembered", saved && JSON.parse(saved).budCursor === false, saved);

  // A five-step task takes no longer with the cursor than without (steps and plans take a made-up while).
  globalThis.__actDelayMs = 40; globalThis.__sampleDelayMs = 60;
  const on = [], off = [];
  for (let i = 0; i < 6; i++) for (const want of [true, false]) {
    el("budcursor").checked = want; await el("budcursor").onchange({ target: el("budcursor") });
    (want ? on : off).push((await run(`click example buttons, round ${i} ${want ? "with" : "without"} the cursor`)).ms);
  }
  globalThis.__actDelayMs = 0; globalThis.__sampleDelayMs = 0;
  const med = (xs) => [...xs].sort((x, y) => x - y)[xs.length >> 1];
  const mOn = med(on), mOff = med(off);
  t("a five-step task takes no longer with the cursor on (median, within noise)", mOn <= mOff * 1.1 + 40,
    `on ${Math.round(mOn)} ms, off ${Math.round(mOff)} ms (on ${on.map(Math.round).join("/")}, off ${off.map(Math.round).join("/")})`);
  el("budcursor").checked = true; await el("budcursor").onchange({ target: el("budcursor") });
  globalThis.__actResult = null;
};

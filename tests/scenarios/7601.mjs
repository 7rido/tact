// Talking over a running task: real words pause Tact's hands at once, and a correction is followed as soon
// as it ends. Speech arrives as the Mac helper sends it (as in 7101): a live transcript a set time after
// each word, then the sentence once the quiet is long enough for the helper's pause setting (which the page
// may change with stt_config). Every step takes 150 ms. Everything said and shown is made up.
//
// Timing assumptions (stand-ins, as 7101): a word every 280 ms; the live text 150 ms after a word ends;
// finishing a sentence takes the recognizer 60 ms; the model answers in 700 ms.
const WORD_MS = 280, LAT_MS = 150, FINALIZE_MS = 60, MODEL_MS = 700, STEP_MS = 150;

export default async ({ a, t, sleep, J, E, acts, prompts, emit }) => {
  globalThis.__actDelayMs = STEP_MS;
  const rows = Array.from({ length: 30 }, (_, i) => E(`e${i + 3}`, "Button", `Filler ${i}`));
  const screen = (texts = []) => (o) => ({ ...o, elements: [E("e1", "Button", "The other one"), E("e2", "Button", "Example start"), ...rows], texts });
  globalThis.__obsHook = screen();
  const log = []; // { at, el, action }
  let seen = 0;
  const watch = setInterval(() => { while (seen < acts.length) { const x = acts[seen++].actions?.[0]; if (x && !["cursor_position", "files"].includes(x.action)) log.push({ at: Date.now(), el: x.element, action: x.action }); } }, 2);
  const endpoint = () => (globalThis.__sttConfigs ?? []).slice(-1)[0]?.endpoint_ms ?? 900;
  const cap = (s) => s.charAt(0).toUpperCase() + s.slice(1);
  const settle = async () => { const t0 = Date.now(); while ((a.running || Date.now() - t0 < 300) && Date.now() - t0 < 20000) await sleep(40); };
  const wake = async () => { if (!globalThis.awake()) { emit("stt_utterance", { text: "Hey Tact" }); await sleep(300); } };
  const med = (xs) => { const v = xs.filter((x) => x != null).sort((p, q) => p - q); return v.length ? v[Math.floor(v.length / 2)] : null; };

  // Says the words as the helper would report them. -> { heard: when the first words were shown, end: when the last word ended }
  async function say(words) {
    let lastEnd = 0, piece = "", heard = 0;
    for (const w of words.split(" ")) {
      await sleep(WORD_MS);
      lastEnd = Date.now(); piece = piece ? `${piece} ${w}` : w;
      const text = piece; setTimeout(() => { heard ||= Date.now(); emit("stt_partial", { text }); }, LAT_MS);
    }
    const end = lastEnd;
    (async () => { // the helper's pause: finalize, then the sentence
      while (Date.now() - lastEnd < endpoint() + FINALIZE_MS) await sleep(5);
      emit("stt_utterance", { text: `${cap(piece)}.`, silence_ms: Date.now() - lastEnd });
    })();
    await sleep(LAT_MS + 5);
    return { heard, end };
  }
  const OLD = Array.from({ length: 30 }, (_, i) => `e${i + 3}`); // the old plan clicks these, one after another
  const oldPlan = (thought) => J({ thought, risk: "none" }, ...OLD.map((id) => ({ do: { action: "left_click", element: id } })), { end: true, done: true, say: "Done." });
  const NEW = J({ thought: "the other one", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Used the other one." });
  const finish = async () => { const t0 = Date.now(); while (a.running && Date.now() - t0 < 15000) await sleep(20); };

  // One correction said over a running task. start() starts it; the words begin with its first step.
  async function correction(start, words) {
    await settle(); await wake();
    const from = log.length, p0 = prompts.length;
    const run = start();
    const t0 = Date.now(); while (log.length === from && Date.now() - t0 < 5000) await sleep(2);
    const { heard, end } = await say(words);
    await finish(); await run;
    await sleep(1500); await settle(); // (anything the words started after the task: counted too)
    const mine = log.slice(from);
    const fixed = mine.find((x) => x.el === "e1");
    const lateOld = mine.filter((x) => x.el !== "e1" && x.at > heard + 500).length;
    const oldRun = mine.filter((x) => OLD.includes(x.el)).length;
    const repeats = mine.length - new Set(mine.map((x) => x.el)).size;
    const replan = prompts.slice(p0).filter((p) => !/A Mac agent says/.test(p)).find((p) => /The user added while you were working/.test(p)) ?? "";
    return { fixedMs: fixed ? fixed.at - end : null, lateOld, oldRun, repeats, replan };
  }

  // 1. A planned task.
  const planned = [];
  for (const [task, words] of [["sort the example list", "no use the other one"], ["tidy the example folder", "no not that one the other one"],
    ["click through the example form", "wait use the other one"], ["go through the example rows", "actually the other one please"], ["fill in the example sheet", "no no the other one"]]) {
    globalThis.__sampleDelayMs = MODEL_MS; globalThis.__sampleTexts = [oldPlan("click them all"), NEW, NEW];
    planned.push(await correction(() => a.run(task), words));
  }
  const pf = planned.map((r) => r.fixedMs), pLate = planned.map((r) => r.lateOld), pOld = planned.map((r) => r.oldRun);
  console.log(`MEASURE planned task: corrected step after the last word ${JSON.stringify(pf)} ms (median ${med(pf)}); old steps started later than 0.5 s after the first words were heard ${JSON.stringify(pLate)}; old steps run in all ${JSON.stringify(pOld)}`);
  t("planned: no old step starts later than 0.5 s after the correction is first heard", pLate.every((n) => n === 0), JSON.stringify(pLate));
  t("planned: the corrected step comes within 1.5 s of the last word (median)", med(pf) != null && med(pf) <= 1500 && pf.every((x) => x != null), JSON.stringify(pf));
  t("planned: no step is done twice", planned.every((r) => r.repeats === 0), JSON.stringify(planned.map((r) => r.repeats)));
  t("planned: the new plan gets the words", planned.every((r) => /the other one/.test(r.replan)));

  // 2. A remembered task (replayed with no model): the correction stops it, and the plan made with it
  // hears what was done already.
  const replays = [];
  for (const words of ["no use the other one", "wait not that the other one"]) {
    globalThis.__sampleDelayMs = MODEL_MS; globalThis.__sampleTexts = [NEW, NEW];
    replays.push(await correction(() => a.run("do the example routine"), words));
  }
  const rf = replays.map((r) => r.fixedMs);
  console.log(`MEASURE remembered task: corrected step after the last word ${JSON.stringify(rf)} ms; old steps late ${JSON.stringify(replays.map((r) => r.lateOld))}; old steps run ${JSON.stringify(replays.map((r) => r.oldRun))}`);
  t("replay: a correction stops it and is planned", replays.every((r) => r.fixedMs != null && r.replan), JSON.stringify(rf));
  t("  no remembered step starts later than 0.5 s after the correction is first heard", replays.every((r) => r.lateOld === 0), JSON.stringify(replays.map((r) => r.lateOld)));
  t("  the plan is told what was done already", replays.every((r) => /Already done \(don't repeat\): click "Filler 0"/.test(r.replan) && /cut short because the user spoke/.test(r.replan)), replays.map((r) => r.replan.match(/- the remembered task[^\n]*/)?.[0] ?? "(none)").join(" | ").slice(0, 300));
  t("  no step is done twice", replays.every((r) => r.repeats === 0));
  const mem = [...(globalThis.__files ?? new Map()).entries()].filter(([k]) => /macros\.json$/.test(k)).map(([, v]) => String(v)).pop() ?? process.env.MACROS;
  t("  and the remembered task is still remembered, not marked as not fitting", /"do the example routine":\s*\{(?![^]*?"stale":\s*[1-9])/.test(mem), mem.slice(0, 160));

  // 3. A long wait_for: the correction ends it at once, and the next plan isn't told it timed out.
  {
    await settle(); await wake();
    globalThis.__sampleDelayMs = MODEL_MS;
    globalThis.__sampleTexts = [J({ thought: "start, then wait", risk: "none" }, { do: { action: "left_click", element: "e2" } }, { do: { action: "wait_for", text: "Example export finished", timeout: 60 } }, { do: { action: "left_click", element: "e3" } }, { end: true, done: true, say: "Done." }), NEW, NEW];
    const p0 = prompts.length, from = log.length;
    const run = a.run("export the example report");
    const t0 = Date.now(); while (log.length === from && Date.now() - t0 < 5000) await sleep(2);
    await sleep(600);
    const { end } = await say("no use the other one");
    await finish(); await run; await sleep(1500); await settle();
    const fixed = log.slice(from).find((x) => x.el === "e1");
    const replan = prompts.slice(p0).find((p) => /The user added while you were working/.test(p)) ?? "";
    console.log(`MEASURE long wait_for: corrected step ${fixed ? fixed.at - end : null} ms after the last word`);
    t("wait_for: the correction ends a 60 s wait and is followed within 1.5 s", fixed && fixed.at - end <= 1500, fixed ? `${fixed.at - end} ms` : "never");
    t("  the next plan isn't told the wait failed", replan && !/wait_for FAILED|did not show/.test(replan), (replan.match(/- wait_for[^\n]*/) ?? ["(no replan)"])[0]);
    t("  the step after the wait never ran", !log.slice(from).some((x) => x.el === "e3"));
  }

  // 4. Time the hands are held doesn't count toward a wait's time: a 2 s wait_for whose text shows at
  // 2.6 s, while the user says the task again for about 1.5 s of it (the same task: it carries on).
  {
    await settle(); await wake();
    globalThis.__sampleDelayMs = 0;
    let showAt = Infinity;
    globalThis.__obsHook = (o) => screen(Date.now() >= showAt ? ["Example import finished"] : [])(o);
    globalThis.__sampleTexts = [J({ thought: "start, then wait", risk: "none" }, { do: { action: "left_click", element: "e2" } }, { do: { action: "wait_for", text: "Example import finished", timeout: 2 } }, { do: { action: "left_click", element: "e4" } }, { end: true, done: true, say: "Imported." })];
    const p0 = prompts.length, from = log.length;
    const run = a.run("import the example report");
    const t0 = Date.now(); while (log.length === from && Date.now() - t0 < 5000) await sleep(2);
    showAt = Date.now() + 2600;
    await say("import the example report");
    await finish(); await run;
    const real = prompts.slice(p0).filter((p) => !/A Mac agent says/.test(p));
    t("held time doesn't count toward a wait: the wait went through and the task carried on", log.slice(from).some((x) => x.el === "e4") && real.length === 1, `plans ${real.length}, said: ${a.lastSay}`);
    globalThis.__obsHook = screen();
  }

  // 4b. The hold lets go after 10 s for good, even while words keep coming (talk in the room while awake):
  // the steps then go on, not one every 10 s.
  {
    await settle(); await wake();
    globalThis.__sampleDelayMs = MODEL_MS; globalThis.__sampleTexts = [oldPlan("click them all")];
    const from = log.length;
    const run = a.run("go through the example tiles");
    const t0 = Date.now(); while (log.length === from && Date.now() - t0 < 5000) await sleep(2);
    const h0 = Date.now(); let piece = "";
    while (Date.now() - h0 < 12500) { await sleep(300); piece = `${piece} example words`.trim(); emit("stt_partial", { text: piece.split(" ").slice(-12).join(" ") }); }
    await finish(); await run;
    const mine = log.slice(from).filter((x) => OLD.includes(x.el));
    const lastAt = mine.length ? mine[mine.length - 1].at - h0 : null;
    t("words that go on past 10 s: the hold lets go, and the rest of the steps run", mine.length === OLD.length && lastAt != null && lastAt < 16000, `${mine.length} steps, last at ${lastAt} ms`);
    await sleep(1200);
  }

  // 5. A cough (sound, no words) and "after that, …" change nothing: the steps go on without a pause and
  // without a new plan; "after that" lines the task up behind this one.
  for (const [what, fn] of [["a cough", async () => { emit("stt_speech_start", {}); await sleep(1500); }],
    ["\"after that, …\"", async () => { await say("after that open the example notes"); await sleep(900); }]]) {
    await settle(); await wake();
    globalThis.__actDelayMs = 300; // (slower steps: the task is still going when the sentence has been taken)
    globalThis.__sampleDelayMs = MODEL_MS; globalThis.__sampleTexts = [oldPlan("click them all")];
    const p0 = prompts.length, from = log.length, q0 = (globalThis.__appended ?? []).length;
    const run = a.run(`go through the example ${what === "a cough" ? "boxes" : "cards"}`);
    const t0 = Date.now(); while (log.length === from && Date.now() - t0 < 5000) await sleep(2);
    await fn();
    await finish(); await run;
    const mine = log.slice(from);
    const gaps = mine.slice(1).map((x, i) => x.at - mine[i].at), gap = Math.max(...gaps);
    const real = prompts.slice(p0).filter((p) => !/A Mac agent says/.test(p));
    // (A hold lasts up to 4 s: a gap under 1.5 s means none, even on a loaded machine running the suite in parallel.)
    t(`${what}: every old step ran, once, with no pause (longest gap ${gap} ms) and no new plan`, mine.filter((x) => OLD.includes(x.el)).length === OLD.length && new Set(mine.map((x) => x.el)).size === mine.length && gap < 1500 && real.length === 1, `steps ${mine.length}, plans ${real.length}`);
    if (what !== "a cough") {
      const queued = (globalThis.__appended ?? []).slice(q0).some((l) => /"queued":"open the example notes/i.test(l));
      t("  and the added task is lined up", queued);
      await sleep(1500); await settle();
    }
  }
  globalThis.__actDelayMs = STEP_MS;
  clearInterval(watch);
};

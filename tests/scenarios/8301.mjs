// Talk in the room (a programme playing) while a task runs: it neither holds the steps nor changes the task;
// "no, …" still does. Built on 7601's stand-ins.
// (7601's header follows.)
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
  const OLD = Array.from({ length: 12 }, (_, i) => `e${i + 3}`);
  const PLAN = J({ thought: "click them in turn", risk: "none" }, ...OLD.map((e) => ({ do: { action: "left_click", element: e } })), { end: true, done: true, say: "Done." });
  globalThis.__sampleDelayMs = MODEL_MS;
  // The room is talking: words heard while waiting for "Hey Tact".
  await sleep(300);
  emit("stt_utterance", { text: "and the example chef adds a pinch of salt before the next round begins." }); await sleep(300);
  await wake();
  globalThis.__sampleTexts = [PLAN, PLAN, PLAN];
  const planned = () => prompts.filter((p) => !/A Mac agent says/.test(p)).length;
  const n0 = log.length, p0 = prompts.length, t0 = Date.now();
  const run = a.run("click the example buttons in turn");
  await sleep(1300);
  await say("the example host turns to the audience and smiles at them"); // the programme, mid-task
  await run; await settle();
  const mine = log.slice(n0), span = mine.length ? mine[mine.length - 1].at - t0 : null;
  t("talk in the room mid-task: no step held, the task isn't replanned", mine.length === OLD.length && !prompts.slice(p0).some((p) => /The user added while you were working/.test(p)) && span != null && span < 4500, `${mine.length} steps, ${span} ms`);
  // "No, use the other one" still holds the hands and changes the task.
  globalThis.__sampleTexts = [PLAN, J({ thought: "the other one", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Clicked the other one." })];
  const n1 = log.length;
  const run2 = a.run("click the example buttons in turn again");
  await sleep(1300);
  await say("no use the other one");
  await run2; await settle();
  const mine2 = log.slice(n1);
  t('  "no, use the other one" still stops the old steps and follows it', mine2.length < OLD.length && mine2.some((x) => x.el === "e1"), JSON.stringify(mine2.map((x) => x.el)));
  clearInterval(watch);
};

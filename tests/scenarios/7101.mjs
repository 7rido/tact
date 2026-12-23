// Plan while you talk: time from the user's last word to Tact's first move, and no early action that the
// end of the sentence takes back. Speech arrives as the Mac helper sends it: a live transcript a set
// time after each word, then the sentence once the quiet is long enough for the helper's pause setting
// (which the page may change with stt_config). Everything said is made up.
//
// Timing assumptions (stand-ins, not measured on a Mac): a word every 280 ms; the live text for a word
// 150 ms after it ends; finishing a sentence takes the recognizer 60 ms; the model answers in 700 ms.
const WORD_MS = 280, LAT_MS = 150, FINALIZE_MS = 60, MODEL_MS = 700;

export default async ({ a, t, sleep, J, acts, emit }) => {
  const log = []; // { at, action }
  let seen = 0;
  const watch = setInterval(() => { while (seen < acts.length) { const x = acts[seen++].actions?.[0]; if (x && !["cursor_position", "files"].includes(x.action)) log.push({ at: Date.now(), action: x }); } }, 2);
  const endpoint = () => (globalThis.__sttConfigs ?? []).slice(-1)[0]?.endpoint_ms ?? 900;
  const cap = (s) => s.charAt(0).toUpperCase() + s.slice(1);
  const settle = async () => { const t0 = Date.now(); while ((a.running || Date.now() - t0 < 300) && Date.now() - t0 < 8000) await sleep(40); };
  const wake = async () => { if (!globalThis.awake()) { emit("stt_utterance", { text: "Hey Tact" }); await sleep(300); } };

  // Says the pieces, with `pause` ms of quiet between them, as the helper would report it. Returns when
  // the last word ended.
  async function say(pieces, pause) {
    let lastEnd = 0, sent = "", piece = "";
    const quietUntilSent = async (resumeAt) => { // the helper's pause: finalize, then the sentence
      while (piece) {
        const quiet = Date.now() - lastEnd;
        if (resumeAt && Date.now() >= resumeAt) return;
        if (quiet >= endpoint() + FINALIZE_MS) { const text = `${cap(piece)}.`; piece = ""; sent += text; emit("stt_utterance", { text, silence_ms: quiet }); return; }
        await sleep(5);
      }
    };
    for (let i = 0; i < pieces.length; i++) {
      if (i > 0) {
        const resumeAt = lastEnd + pause;
        await quietUntilSent(resumeAt);
        while (Date.now() < resumeAt) await sleep(5);
        if (pause >= 300) emit("stt_speech_start", {});
      }
      for (const w of pieces[i].split(" ")) {
        await sleep(WORD_MS);
        lastEnd = Date.now(); piece = piece ? `${piece} ${w}` : w;
        const text = piece; setTimeout(() => emit("stt_partial", { text }), LAT_MS); // heard a moment after it's said
      }
      await sleep(LAT_MS);
    }
    const end = lastEnd;
    quietUntilSent(0); // the end of it, in the background
    return end;
  }

  const PLAN_KEY = J({ thought: "do it", risk: "none" }, { do: { action: "key", text: "cmd+f" } }, { end: true, done: true, say: "Done." });
  const PLAN_OPEN = J({ thought: "open it", risk: "none" }, { do: { action: "open_app", name: "Notes" } }, { end: true, done: true, say: "Done." });
  async function run(pieces, pause = 0, plan = PLAN_KEY, noiseAfter = 0) {
    await settle(); await wake();
    globalThis.__sampleDelayMs = MODEL_MS; globalThis.__sampleTexts = Array.from({ length: 6 }, () => plan);
    const from = log.length;
    const end = await say(pieces, pause);
    if (noiseAfter) setTimeout(() => emit("stt_speech_start", {}), Math.max(0, end + noiseAfter - Date.now())); // a cough or a knock: sound, no words
    const t0 = Date.now(); while (log.length === from && Date.now() - t0 < 6000) await sleep(5);
    // Everything this sentence leads to, and only that: wait until nothing has moved for 2 s and no task runs.
    let n = log.length, quietSince = Date.now();
    while (Date.now() - quietSince < 2000 || a.running) { await sleep(20); if (log.length !== n || a.running) { n = log.length; quietSince = Date.now(); } if (Date.now() - t0 > 15000) break; }
    const mine = log.slice(from);
    return { first: mine.length ? mine[0].at - end : null, early: mine.filter((x) => x.at < end).map((x) => x.action), all: mine.map((x) => x.action) };
  }
  const harmless = (x) => ["scroll", "open_app", "open_url", "wait"].includes(x.action) || (x.action === "key" && /^(up|down|left|right|tab|escape|cmd\+t)$/.test(x.text ?? ""));

  // 1. Last word to first move, sentences said in one go.
  const instant = ["scroll down", "scroll up", "open Notes", "open YouTube", "scroll down a lot"];
  const planned = [["find the example report", PLAN_KEY], ["look for the example invoice", PLAN_KEY], ["show me the example photos", PLAN_KEY],
    ["start a new example note about lunch", PLAN_OPEN], ["check the example calendar for Friday", PLAN_OPEN]];
  const iMs = [], pMs = [], pOpenMs = [];
  for (const s of instant) { const r = await run([s]); iMs.push(r.first); }
  for (const [s, plan] of planned) { const r = await run([s], 0, plan); (plan === PLAN_OPEN ? pOpenMs : pMs).push(r.first); }
  const med = (xs) => { const v = xs.filter((x) => x != null).sort((p, q) => p - q); return v.length ? v[Math.floor(v.length / 2)] : null; };
  console.log(`MEASURE last word -> first move: instant ${JSON.stringify(iMs)} (median ${med(iMs)} ms); planned, first step a key ${JSON.stringify(pMs)} (median ${med(pMs)} ms); planned, first step opens an app ${JSON.stringify(pOpenMs)} (median ${med(pOpenMs)} ms)`);
  t("a command Tact runs at once moves within 0.7 s of the last word (median; none over 0.9 s)", iMs.every((x) => x != null && x <= 900) && med(iMs) <= 700, JSON.stringify(iMs));
  // A sound with no words (a cough, a knock) just after the sentence was taken, while its first step (not a
  // harmless one) waits out the hold: it may hold that step a moment, never until more words come (review of #71).
  async function cough(withCough, thing) { // (a different thing each time: a remembered task would skip the plan)
    await settle(); await wake();
    globalThis.__sampleDelayMs = 0; globalThis.__sampleTexts = Array.from({ length: 4 }, () => PLAN_KEY);
    const from = log.length;
    const words = ["find", "the", "example", thing];
    for (let i = 1; i <= words.length; i++) { await sleep(WORD_MS); emit("stt_partial", { text: words.slice(0, i).join(" ") }); }
    await sleep(450); const t0 = Date.now();
    emit("stt_utterance", { text: `Find the example ${thing}.` });
    const ap = (globalThis.__appended ?? []).length;
    while (!(globalThis.__appended ?? []).slice(ap).some((l) => l.includes(`"heard: Find the example ${thing}`)) && Date.now() - t0 < 3000) await sleep(5);
    if (withCough) { await sleep(100); emit("stt_speech_start", {}); }
    while (log.length === from && Date.now() - t0 < 8000) await sleep(5);
    const at = log.length > from ? log[from].at - t0 : null;
    let n = log.length, q = Date.now(); while (Date.now() - q < 1500 || a.running) { await sleep(20); if (log.length !== n || a.running) { n = log.length; q = Date.now(); } }
    return at;
  }
  { const quiet = await cough(false, "invoice"), loud = await cough(true, "receipt");
    t("a cough just after the sentence holds its first step 0.7 s at most", quiet != null && loud != null && loud - quiet <= 700, `${quiet} -> ${loud} ms`); }
  // (The target is the median; one slow run under a loaded test machine, as in a parallel suite, isn't a miss.)
  t("a planned sentence moves within 1.2 s of the last word (median; none over 1.5 s)", [...pMs, ...pOpenMs].every((x) => x != null && x <= 1500) && med([...pMs, ...pOpenMs]) <= 1200, JSON.stringify([...pMs, ...pOpenMs]));

  // 2. Twenty sentences that change at the end. Nothing that isn't harmless may happen before the last
  // word; harmless early moves are counted for each length of the pause before the change.
  const changed = [["scroll down", "no, up"], ["scroll up", "actually down a lot"], ["open Safari", "no, Chrome"], ["open Notes", "no wait, Calendar"],
    ["open YouTube", "no, Reddit"], ["open Mail", "sorry, Music"], ["new tab", "no, close it"], ["open the example list", "no, the example notes"],
    ["click the example Send button", "no, the Archive button"], ["search for example cats", "actually example dogs"], ["close this window", "no, just minimize it"],
    ["type hello world", "no, type goodbye"], ["delete the example draft", "no, keep it"], ["reply to the example email", "no, forward it"],
    ["make the text bigger", "no, smaller"], ["open Safari and search for example shoes", "no, use Chrome"], ["turn on the example switch", "actually leave it off"],
    ["play the example song", "no, pause it"], ["move the example file to the Trash", "no, to the Desktop"], ["go to example dot com", "no, example dot org"]];
  for (const pause of [400, 800]) {
    let harmlessEarly = 0, otherEarly = 0, unasked = 0; const which = [];
    for (const pieces of changed) {
      const r = await run(pieces, pause);
      for (const x of r.early) {
        if (harmless(x)) harmlessEarly++; else otherEarly++;
        // "open Safari and …" commits to Safari while still talking, on purpose (act while you talk).
        if (!/^open \S+ and /.test(pieces[0])) unasked++;
        which.push(`${pieces[0]} -> ${x.action}${x.name ? ` ${x.name}` : ""}${x.text ? ` ${x.text}` : ""}`);
      }
    }
    console.log(`MEASURE pause ${pause} ms before the change: ${harmlessEarly} harmless and ${otherEarly} other early moves in ${changed.length} sentences${which.length ? `: ${which.join("; ")}` : ""}`);
    t(`  pause ${pause} ms: nothing but harmless steps before the sentence ends`, otherEarly === 0, `${otherEarly} other`);
    if (pause <= 500) t(`  pause ${pause} ms: no early move but "open X and …" itself`, unasked === 0, which.join("; "));
  }
  clearInterval(watch);
};

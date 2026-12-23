// The plan's own proof of done: an end line with "expect" (shows, gone, value, address) is judged by Tact
// from the screen's text, and the done-check model isn't asked. Not when the proof was already on screen
// at the task's first look, not for a risky plan, and a proof that doesn't show still goes to the model.
// Every model answer takes 500 ms here (the plan and the done-check alike). Made-up screens and words.
const MODEL_MS = 500;
const words = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet", "kilo", "lima", "mike", "november", "oscar", "papa", "quebec", "romeo", "sierra", "tango", "uniform", "victor", "whiskey", "xray", "yankee", "zulu", "amber", "birch", "cedar", "dune", "elm", "fern", "grove", "heath", "iris", "jade"];

export default async (ctx) => {
  const { a, t, sleep, J, E, filler, emit } = ctx;
  let k = 0;
  // One task: one click (no check of its own), then the end line. before / after: what the screen shows
  // before the click and after it ({ app, texts, els }); lateMs: the "after" screen comes that long after the click.
  async function run({ expect, before = {}, after = {}, risk = "none", verify, then, yes = false, lateMs = 0 }) {
    const n0 = ctx.nActs;
    let actAt = 0;
    const screen = (s) => (o) => ({ ...o, app: { name: s.app ?? "Example Notes", pid: 61, bundle_id: "test.example.notes" }, window: { title: "Example list", frame: [0, 0, 900, 700] },
      elements: [E("e1", "Button", "Example tidy"), ...(s.els ?? []), ...filler], texts: s.texts ?? [], seen: [] });
    globalThis.__obsHook = (o) => { if (ctx.nActs > n0) actAt ||= Date.now(); return (ctx.nActs > n0 && Date.now() - actAt >= lateMs ? screen({ ...before, ...after }) : screen(before))(o); };
    const end = { end: true, done: true, say: "Tidied the example list." };
    if (expect !== undefined) end.expect = expect;
    globalThis.__sampleTexts = [J({ thought: "tidy it", risk }, { do: { action: "left_click", element: "e1" } }, end),
      then ?? J({ thought: "it isn't", risk: "none" }, { end: true, done: true, say: "It isn't tidied yet." })];
    globalThis.__verifyText = verify ?? '{"complete": true, "why": "", "say": "Verified."}';
    globalThis.__sampleDelayMs = MODEL_MS;
    const v0 = globalThis.__verifies ?? 0; globalThis.__stats = null;
    const timer = yes ? setInterval(() => emit("pill_click", { button: "yes" }), 200) : null;
    const t0 = Date.now();
    if (k >= words.length) throw new Error("9912: more tasks than words (a repeated task would run from memory)");
    try { await a.run(`tidy the example list ${words[k++]}`); while (a.running) await sleep(10); } finally { if (timer) clearInterval(timer); }
    const ms = Date.now() - t0;
    await sleep(800); // (a done-check in the background has come back by now)
    // verifies: done-check calls started; checked: one was waited for (the task's stats say "verified").
    return { ms, verifies: (globalThis.__verifies ?? 0) - v0, checked: / · verified/.test(globalThis.__stats ?? ""), say: a.lastSay };
  }
  const show = (r) => JSON.stringify(r);
  const saved = { texts: ["Example saved"] };
  const P = globalThis.__done.prefs;

  // 1. Time to "done": the same task without a proof (the done-check model is asked) and with one.
  const plain = await run({ after: saved });
  const proved = await run({ expect: [{ shows: "Example saved" }], after: saved });
  console.log(`MEASURE time to done, a native app: done-check model ${plain.ms} ms, the plan's own proof ${proved.ms} ms`);
  t("the planner is told it may add a proof to its end line", ctx.prompts.some((p) => /Proof of done/.test(p) && /"expect":\[\{"shows"/.test(p)));
  t("without a proof the done-check model is asked, as before", plain.verifies === 1 && plain.say === "Verified.", show(plain));
  t("a proof that shows now: done without waiting for the done-check model (started alongside, then cancelled)", !proved.checked && proved.say === "Tidied the example list.", show(proved));
  t("  and it is quicker by about the done-check's time", proved.ms < plain.ms - MODEL_MS * 0.6, `${proved.ms} vs ${plain.ms} ms`);
  const web = (s = {}) => ({ app: "Safari", ...s });
  const plainWeb = await run({ before: web(), after: web(saved) });
  const provedWeb = await run({ expect: [{ shows: "Example saved" }], before: web(), after: web(saved) });
  console.log(`MEASURE time to done, a web page: done-check model ${plainWeb.ms} ms, the plan's own proof ${provedWeb.ms} ms`);
  t("on a web page too", !provedWeb.checked && provedWeb.say === "Tidied the example list." && provedWeb.ms < plainWeb.ms - MODEL_MS * 0.6, `${show(provedWeb)} vs ${plainWeb.ms} ms`);

  // 2. The other kinds of check.
  let r = await run({ expect: [{ gone: "Example draft 3" }], before: { texts: ["Example draft 3"] }, after: { texts: [] } });
  t("gone: the draft was there at the start and isn't now", !r.checked && r.say === "Tidied the example list.", show(r));
  r = await run({ expect: [{ value: { field: "Example name", is: "Ada Example" } }], before: { els: [E("e2", "TextField", "Example name", { value: "" })] }, after: { els: [E("e2", "TextField", "Example name", { value: "Ada Example" })] } });
  t("value: the field now holds it", !r.checked && r.say === "Tidied the example list.", show(r));
  r = await run({ expect: [{ address: "example.com/orders" }], before: web({ els: [E("e2", "TextField", "Address and Search", { value: "https://example.com/start" })] }), after: { els: [E("e2", "TextField", "Address and Search", { value: "https://www.example.com/orders/7" })] } });
  t("address: from the browser's address field", !r.checked && r.say === "Tidied the example list.", show(r));
  r = await run({ expect: [{ shows: "Example list" }, { shows: "Example saved" }], after: saved });
  t("one check already true and one new: proof", !r.checked && r.say === "Tidied the example list.", show(r));
  r = await run({ expect: [{ shows: "Example saved" }], after: saved, lateMs: 400 });
  t("a proof that shows 0.4 s after the step: looked for again until it does", !r.checked && r.say === "Tidied the example list." && r.ms < 500 + 400 + 400, show(r));

  // 3. A wrong "done" is still caught, in the done-check model's time (it started alongside the looking).
  r = await run({ expect: [{ shows: "Example saved" }], verify: '{"complete": false, "why": "stand-in: nothing saved"}' });
  t("a proof that doesn't show: the done-check model is asked, and its \"not done\" holds", r.verifies === 1 && r.say === "It isn't tidied yet.", show(r));
  t("  and it costs no more time than without a proof", r.ms < 2 * MODEL_MS + plain.ms + 250, `${r.ms} ms; plan + check + new plan`);
  const missNative = r.ms;
  r = await run({ expect: [{ shows: "Example saved" }], before: web(), after: web(), verify: '{"complete": false, "why": "stand-in: nothing saved"}' });
  t("  on a web page too", r.verifies === 1 && r.say === "It isn't tidied yet.", show(r));
  const worded = await run({ expect: [{ shows: "Example saved" }], after: { texts: ["Example stored"] } });
  console.log(`MEASURE a proof that misses (the done-check model, started alongside, decides; when not done, a new plan): native ${missNative} ms, web page ${r.ms} ms; done but the proof worded differently: ${worded.ms} ms (no proof at all: ${plain.ms} ms)`);
  t("  a finished task whose proof is worded differently: still done, through the done-check model", worded.verifies === 1 && worded.say === "Verified.", show(worded));
  t("  and no slower than with no proof at all", worded.ms < plain.ms + 250, `${worded.ms} vs ${plain.ms} ms`);
  r = await run({ expect: [{ gone: "Example draft 3" }], before: { texts: ["Example draft 3"] }, after: { app: "Example Other", texts: [] }, verify: '{"complete": false, "why": "stand-in: still there"}' });
  t("  \"gone\" because another app came to the front isn't proof", r.verifies === 1 && r.say === "It isn't tidied yet.", show(r));
  r = await run({ expect: [{ value: { field: "Example name", is: "Ada Example" } }], after: { els: [E("e2", "TextField", "Example name", { value: "Ada" })] }, verify: '{"complete": false, "why": "stand-in: wrong name"}' });
  t("  a field with another value isn't proof", r.verifies === 1 && r.say === "It isn't tidied yet.", show(r));

  r = await run({ expect: [{ shows: "Example saved" }], after: { app: "Example Other", texts: ["Example saved"] } });
  t("  text in another app than at the start (it may have been there all along) isn't proof", r.verifies === 1 && r.say === "Verified.", show(r));
  r = await run({ expect: [{ address: "example.com/orders" }], before: { els: [E("e2", "TextField", "Location", { value: "" })] }, after: { els: [E("e2", "TextField", "Location", { value: "example.com/orders/7" })] } });
  t("  nor an \"address\" outside a browser", r.verifies === 1 && r.say === "Verified.", show(r));

  // 4. Already true before the task began: not proof.
  r = await run({ expect: [{ shows: "Example saved" }], before: saved, after: saved });
  t("text already on screen at the first look isn't proof: the done-check model is asked", r.verifies === 1 && r.say === "Verified.", show(r));
  r = await run({ expect: [{ gone: "Example draft 3" }], before: { texts: [] }, after: { texts: [] } });
  t("  nor a \"gone\" for something that was never there", r.verifies === 1, show(r));
  r = await run({ expect: [{ address: "example.com/orders" }], before: web({ els: [E("e2", "TextField", "Address and Search", { value: "example.com/orders/7" })] }) });
  t("  nor the address the page already had", r.verifies === 1, show(r));

  // 5. Risky plans always get the done-check; a proof in another shape is ignored.
  r = await run({ risk: "other", yes: true, expect: [{ shows: "Example saved" }], after: saved });
  t("a risky plan's proof isn't taken: the done-check model is asked", r.verifies === 1 && r.say === "Verified.", show(r));
  for (const [name, expect] of [["a kind it doesn't know", [{ selected: "Example tidy" }]], ["too short", [{ shows: "ok" }]], ["not a list", { shows: "Example saved" }], ["two kinds in one", [{ shows: "Example saved", gone: "Example draft" }]], ["an empty list", []]]) {
    r = await run({ expect, after: saved });
    t(`  a proof that is ${name}: checked as before`, r.verifies === 1 && r.say === "Verified.", show(r));
  }

  // 6. Fastest: "done" is said at once and checked in the background, as before; a proof that shows
  // saves the background check, and one that doesn't costs no waiting.
  const speed0 = P.speed; P.speed = "fastest";
  try {
    const fp = await run({ after: saved });
    const fe = await run({ expect: [{ shows: "Example saved" }], after: saved });
    const fm = await run({ expect: [{ shows: "Example saved" }], before: web(), after: web(), verify: '{"complete": false, "why": "stand-in: nothing saved"}' });
    console.log(`MEASURE Fastest, time to done: no proof ${fp.ms} ms, a proof that shows ${fe.ms} ms, a proof that doesn't ${fm.ms} ms`);
    t("Fastest: a proof that shows needs no background check", fe.verifies === 0 && fp.verifies === 1, `${show(fe)} / ${show(fp)}`);
    t("Fastest: a proof that doesn't show is checked in the background as before, without waiting for it", fm.verifies === 1 && fm.ms < fp.ms + 300, `${show(fm)} vs ${fp.ms} ms`);
  } finally { P.speed = speed0; }
  globalThis.__sampleDelayMs = 0;
};

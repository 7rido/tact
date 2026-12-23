// The person's own pointer goes into Tact's button while Tact hears a command or acts, and comes back
// out once Tact is idle (Mac helper: pill {pointer: "bubble"}). The page asks for it while words come
// in, while the task runs, and not once it is done. It never asks with the setting off, or when the
// person keeps their pointer. Everything said and shown is made up.
export default async ({ a, t, sleep, J, E, filler, el, emit }) => {
  await sleep(300);
  globalThis.__obsHook = (o) => ({ ...o, elements: [E("e1", "Button", "Example One"), ...filler] });
  const PLAN = J({ thought: "one click", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Clicked it." });
  const pills = () => globalThis.__pills ?? [];
  const asked = (p) => p?.pointer === "bubble";
  let during = [];
  globalThis.__actResult = () => { during.push(pills().at(-1)); return { index: 0, ok: true, ms: 1 }; };
  const said = async (words) => {
    globalThis.__sampleTexts = [PLAN];
    during = []; const p0 = pills().length;
    emit("stt_utterance", { text: "Hey Tact" }); await sleep(300); // (awake: listening for a command)
    emit("stt_partial", { text: words.split(" ").slice(0, 2).join(" ") }); await sleep(300);
    const hearing = pills().at(-1);
    emit("stt_utterance", { text: words });
    const t0 = Date.now(); while (!a.running && Date.now() - t0 < 3000) await sleep(20);
    while (a.running && Date.now() - t0 < 8000) await sleep(20);
    await sleep(3200); // (done, then idle)
    return { hearing, sent: pills().slice(p0) };
  };
  let r = await said("Click the example button.");
  t("while words come in, the page asks for the person's pointer in the button", asked(r.hearing), JSON.stringify(r.hearing));
  t("  and while the task acts", during.length > 0 && during.every(asked), JSON.stringify(during.map((p) => p?.pointer)));
  t("  and not once Tact is done (it comes back out)", !asked(r.sent.at(-1)), JSON.stringify(r.sent.at(-1)));
  // Stopped half way: given back too.
  globalThis.__actDelayMs = 400;
  globalThis.__sampleTexts = [PLAN];
  const run = a.run("click the example button again"); await sleep(250);
  const mid = pills().at(-1);
  a.stop("Stopped: you pressed Stop."); await run; await sleep(400); globalThis.__actDelayMs = 0;
  t("stopped: it was in the button, then given back", asked(mid) && !asked(pills().at(-1)), `${mid?.pointer} -> ${pills().at(-1)?.pointer}`);
  // The person keeps their pointer: never asked.
  el("keepptr").checked = true; await el("keepptr").onchange({ target: el("keepptr") });
  r = await said("Click the example button once more.");
  t("when the person keeps their pointer, it is never asked for", r.sent.every((p) => !asked(p)) && !asked(r.hearing), r.sent.length);
  el("keepptr").checked = false; await el("keepptr").onchange({ target: el("keepptr") });
  // The setting off: never asked.
  el("budcursor").checked = false; await el("budcursor").onchange({ target: el("budcursor") });
  r = await said("Click the example button one last time.");
  t("with the setting off, it is never asked for", r.sent.every((p) => !asked(p)) && !asked(r.hearing), r.sent.length);
  el("budcursor").checked = true; await el("budcursor").onchange({ target: el("budcursor") });
  globalThis.__actResult = null;
};

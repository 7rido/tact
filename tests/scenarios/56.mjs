// When to act on what was heard: a command Tact runs at once goes in about 0.25 s; words that carry on
// ("… from") wait so the rest joins them; a sound after a sentence keeps the plan made while talking.
export default async ({ a, t, sleep, J, acts, prompts, emit }) => {
  const started = () => (globalThis.__started ?? []).length, last = () => (globalThis.__started ?? []).slice(-1)[0] ?? "";
  const settle = async () => { while (a.running) await sleep(50); await sleep(150); };
  await sleep(300);
  emit("stt_utterance", { text: "Hey Tact" }); await sleep(200);
  let a0 = acts.length; const t0 = Date.now();
  emit("stt_utterance", { text: "Scroll down." });
  while (acts.length === a0 && Date.now() - t0 < 3000) await sleep(20);
  const ms = Date.now() - t0;
  t("a command Tact runs at once ('Scroll down.') goes in well under a second", acts.length > a0 && ms < 700, `${ms} ms`);
  await settle();
  let n0 = started();
  globalThis.__sampleTexts = [J({ thought: "open it", risk: "none" }, { end: true, done: true, say: "Opened it." }), J({ thought: "open it", risk: "none" }, { end: true, done: true, say: "Opened it." })];
  emit("stt_utterance", { text: "open the example email from" }); await sleep(1900);
  t("words that carry on ('… from') wait for the rest", started() === n0, `${started() - n0} started`);
  emit("stt_utterance", { text: "the example shop." }); await sleep(1300); await settle();
  t("  and the rest joins them as one task", started() === n0 + 1 && /open the example email from the example shop\./.test(last()), JSON.stringify(last()));
  const p0 = prompts.filter((p) => !/A Mac agent says/.test(p)).length;
  globalThis.__sampleTexts = [J({ thought: "open the list", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Opened the example list." })];
  emit("stt_utterance", { text: "Open the example list." }); await sleep(200);
  emit("stt_speech_start", {}); await sleep(2200); await settle();
  const plans = prompts.filter((p) => !/A Mac agent says/.test(p)).length - p0;
  t("a sound after the sentence keeps the plan made while talking: one plan, and it's used", plans === 1 && (globalThis.__appended ?? []).some((l) => /using the plan made while you talked/.test(l)), `${plans} plan(s)`);
};

// A bare "Yes." answering Tact's yes/no question is the answer, not a filler to drop ("No." always got through).
export default async ({ a, t, sleep, J, prompts, emit }) => {
  await sleep(300);
  const ask = J({ thought: "ask first", risk: "none" }, { end: true, done: true, say: "Shall I open the example list in a new window?" });
  globalThis.__sampleTexts = [ask, ask]; // (the quick start's fast model passes a plan with no steps on to the picked one)
  await a.run("open the example list"); await sleep(200);
  const p0 = prompts.length, n0 = (globalThis.__started ?? []).length;
  const opened = J({ thought: "they said yes", risk: "none" }, { end: true, done: true, say: "Opened it in a new window." });
  globalThis.__sampleTexts = [opened, opened, opened];
  emit("stt_partial", { text: "yes" }); emit("stt_utterance", { text: "Yes." });
  await sleep(2300); while (a.running) await sleep(50); await sleep(100);
  const started = (globalThis.__started ?? []).slice(n0), last = started.slice(-1)[0] ?? "";
  t("'Yes.' after a yes/no question starts the answer as a task", started.length === 1 && /^open the example list\n\(You asked: "Shall I open the example list in a new window\?"\. The user answered: "Yes\."\)/.test(last), JSON.stringify(last).slice(0, 120));
  t("  and the plan's prompt has the answer", prompts.slice(p0).some((p) => p.includes('The user answered: "Yes."')));
  // With no question open, a bare "Okay." is still a filler: nothing starts.
  const n1 = (globalThis.__started ?? []).length;
  emit("stt_utterance", { text: "Okay." });
  await sleep(2300); while (a.running) await sleep(50);
  t("with no question open, 'Okay.' alone is still dropped", (globalThis.__started ?? []).length === n1);
};

// "Click the stop button." said while a task runs is a correction, not a stop.
export default async ({ a, t, sleep, J, prompts, emit }) => {
  await sleep(300);
  const slow = J({ thought: "click then wait", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "wait_for", text: "Something that never shows", timeout: 3 } }, { end: true, done: true, say: "Done." });
  const after = J({ thought: "they want the stop button", risk: "none" }, { end: true, done: true, say: "Clicked the example stop button." });
  globalThis.__sampleTexts = [slow, after, after];
  const p0 = prompts.length;
  const run = a.run("fill in the example form"); await sleep(700);
  for (const text of ["hey tact", "hey tact click", "hey tact click the stop", "hey tact click the stop button"]) emit("stt_partial", { text });
  emit("stt_utterance", { text: "Hey Tact, click the stop button." });
  await sleep(300);
  t("words heard so far with 'stop' in the middle don't stop it", a.running && !/you said stop/.test(a.stopReason ?? ""));
  await run; await sleep(200); while (a.running) await sleep(50);
  t("'Click the stop button.' mid-task is a correction, not a stop", !/you said stop/.test(a.stopReason ?? "") && prompts.slice(p0).some((p) => /The user added while you were working[^\n]*click the stop button/i.test(p)), a.lastSay);
};

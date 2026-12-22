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
  // (not "still running": while the user talks over a task the correction now ends fast, and this one ends the task)
  t("words heard so far with 'stop' in the middle don't stop it", !/you said stop/.test(a.stopReason ?? ""), a.stopReason);
  await run; await sleep(200); while (a.running) await sleep(50);
  t("'Click the stop button.' mid-task is a correction, not a stop", !/you said stop/.test(a.stopReason ?? "") && prompts.slice(p0).some((p) => /The user added while you were working[^\n]*click the stop button/i.test(p)), a.lastSay);
  // "Wait, the blue one." mid-task: "wait" with more words begins a correction, not a stop.
  const p1 = prompts.length;
  globalThis.__sampleTexts = [slow, J({ thought: "the blue one", risk: "none" }, { end: true, done: true, say: "Picked the blue one." })];
  const run2 = a.run("sort the example files"); await sleep(700);
  for (const text of ["hey tact wait", "hey tact wait the", "hey tact wait the blue one"]) { emit("stt_partial", { text }); await sleep(150); }
  emit("stt_utterance", { text: "Hey Tact, wait, the blue one." });
  await sleep(800);
  t("'wait, the blue one' mid-task doesn't stop it", !/you said stop/.test(a.stopReason ?? ""), a.stopReason);
  await run2; await sleep(200); while (a.running) await sleep(50);
  t("  it is a correction", !/you said stop/.test(a.stopReason ?? "") && prompts.slice(p1).some((p) => /The user added while you were working[^\n]*wait, the blue one/i.test(p)), a.lastSay);
};

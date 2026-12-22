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
  // "Stop the music." mid-task: "stop", heard first, waits a moment for more words; with them it is a correction too.
  const p1 = prompts.length;
  globalThis.__sampleTexts = [slow, J({ thought: "pause the player", risk: "none" }, { end: true, done: true, say: "Paused the example player." })];
  const run2 = a.run("sort the example files"); await sleep(700);
  for (const text of ["hey tact stop", "hey tact stop the", "hey tact stop the music"]) { emit("stt_partial", { text }); await sleep(150); }
  emit("stt_utterance", { text: "Hey Tact, stop the music." });
  await sleep(800);
  t("'stop the music' heard word by word mid-task doesn't stop it", a.running && !/you said stop/.test(a.stopReason ?? ""));
  await run2; await sleep(200); while (a.running) await sleep(50);
  t("  it is a correction", !/you said stop/.test(a.stopReason ?? "") && prompts.slice(p1).some((p) => /The user added while you were working[^\n]*stop the music/i.test(p)), a.lastSay);
};

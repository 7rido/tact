// While a task runs, a sentence that starts with "stop" stops it: "stop typing", "stop, that's the wrong window".
export default async ({ a, t, sleep, J, emit }) => {
  await sleep(300);
  const slow = () => J({ thought: "click then wait", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "wait_for", text: "Something that never shows", timeout: 4 } }, { end: true, done: true, say: "Done." });
  const started = () => (globalThis.__started ?? []).length;
  // Heard word by word: "stop" arms the stop, "stop typing" keeps it armed.
  globalThis.__sampleTexts = [slow()];
  let run = a.run("type the example note"); await sleep(700);
  const t0 = Date.now();
  emit("stt_partial", { text: "hey tact stop" }); await sleep(150); emit("stt_partial", { text: "hey tact stop typing" });
  await Promise.race([run, sleep(2500)]); const ms = Date.now() - t0;
  t("'stop typing' heard so far mid-task stops it", !a.running && ms < 2000 && /you said stop/.test(a.stopReason ?? ""), `${ms} ms, ${a.stopReason}`);
  const n0 = started();
  emit("stt_utterance", { text: "Hey Tact, stop typing." }); await sleep(2000);
  t("  the sentence's end then starts nothing (not a new task 'stop typing')", started() === n0 && !a.running);
  // The whole sentence at once, with no words heard before it.
  globalThis.__sampleTexts = [slow()];
  run = a.run("type the example note"); await sleep(700);
  emit("stt_utterance", { text: "Hey Tact, stop, that's the wrong window." });
  await Promise.race([run, sleep(2500)]);
  t("'Stop, that's the wrong window.' mid-task stops it", !a.running && /you said stop/.test(a.stopReason ?? ""), a.stopReason);
  // "Stop button" is what to click: it doesn't stop the task.
  globalThis.__sampleTexts = [slow(), J({ thought: "click it", risk: "none" }, { end: true, done: true, say: "Clicked it." })];
  run = a.run("type the example note"); await sleep(700);
  emit("stt_partial", { text: "hey tact stop" }); await sleep(100); emit("stt_partial", { text: "hey tact stop button" });
  await sleep(700);
  t("'stop button' heard so far doesn't stop it", a.running && !/you said stop/.test(a.stopReason ?? ""));
  await run; while (a.running) await sleep(50);
};

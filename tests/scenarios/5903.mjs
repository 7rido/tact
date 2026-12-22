// While a task runs, "okay stop" stops it as soon as it is heard, before the sentence ends.
export default async ({ a, t, sleep, J, emit }) => {
  await sleep(300);
  const slow = () => J({ thought: "click then wait", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "wait_for", text: "Something that never shows", timeout: 4 } }, { end: true, done: true, say: "Done." });
  globalThis.__sampleTexts = [slow()];
  const run = a.run("fill in the example form"); await sleep(700);
  // "Wait for …" and "pause the …" begin with words that stop only when said alone: heard so far, they don't stop it.
  for (const text of ["wait", "wait for the", "pause", "hold on"]) emit("stt_partial", { text });
  await sleep(300);
  t("'wait …' heard so far doesn't stop a running task", a.running);
  const t0 = Date.now();
  emit("stt_partial", { text: "okay" }); emit("stt_partial", { text: "okay stop" });
  await Promise.race([run, sleep(2500)]); const ms = Date.now() - t0;
  t("'okay stop' heard so far stops the task at once (0.4 s for more words, not the wait for the sentence's end)", !a.running && ms < 2000 && /you said stop/.test(a.stopReason ?? ""), `${ms} ms, ${a.stopReason}`);
  const n0 = (globalThis.__started ?? []).length;
  emit("stt_utterance", { text: "Okay, stop." }); await sleep(2000);
  t("  the sentence's end then starts nothing", (globalThis.__started ?? []).length === n0 && !a.running);
};

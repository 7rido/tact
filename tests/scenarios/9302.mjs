// "Stop the music." when nothing runs is a task, not a stop (before, any sentence starting with "stop" was a stop, and lost).
export default async ({ a, t, sleep, J, prompts, emit }) => {
  await sleep(300);
  const p0 = prompts.length, n0 = (globalThis.__started ?? []).length;
  const done = J({ thought: "pause the player", risk: "none" }, { end: true, done: true, say: "Paused the example player." });
  globalThis.__sampleTexts = [done, done, done];
  emit("stt_utterance", { text: "Hey Tact, stop the music." });
  await sleep(2300); while (a.running) await sleep(50); await sleep(100);
  const last = (globalThis.__started ?? []).slice(n0).slice(-1)[0] ?? "";
  t("idle 'Stop the music.' goes on as a task", last === "stop the music.", JSON.stringify(last));
  t("  and a plan prompt with it is sent", prompts.slice(p0).some((p) => /stop the music/i.test(p)), `${prompts.length - p0} prompt(s)`);
  t("  it was not taken as a stop", !/you said stop/.test(a.lastSay ?? "") && !/you said stop/.test(a.stopReason ?? ""), a.lastSay);
  // "Okay, stop." and "Please stop." are stops: nothing starts.
  const n1 = (globalThis.__started ?? []).length;
  emit("stt_utterance", { text: "Hey Tact, okay, stop." }); await sleep(300);
  emit("stt_utterance", { text: "Please stop." }); await sleep(2000);
  t("'Okay, stop.' and 'Please stop.' start nothing", (globalThis.__started ?? []).length === n1);
};

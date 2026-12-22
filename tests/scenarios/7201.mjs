// Waking up after "Tact, go to sleep": by "Tact, wake up", by "Hey Tact", and by "hey Tact" said in the
// middle of other talk in the room (a video playing) with no sentence end before it. Made-up words only.
export default async ({ a, t, sleep, J, emit }) => {
  const logged = () => [...(globalThis.__appended ?? [])].join("\n");
  const settle = async () => { while (a.running) await sleep(50); await sleep(200); };
  await sleep(300);
  emit("stt_utterance", { text: "Hey Tact" }); await sleep(200);
  t("awake after Hey Tact", globalThis.awake() === true);
  emit("stt_utterance", { text: "Tact go to sleep." }); await sleep(200);
  t('"Tact go to sleep" mutes (not a task)', globalThis.awake() === false && /voice: you said mute/.test(logged()) && !a.running);
  emit("stt_utterance", { text: "Tact, wake up." }); await sleep(200);
  t('"Tact, wake up" wakes it', globalThis.awake() === true);
  emit("stt_utterance", { text: "Go to sleep." }); await sleep(200);
  t("asleep again", globalThis.awake() === false);
  emit("stt_utterance", { text: "Hey Tact." }); await sleep(200);
  t('"Hey Tact" wakes it after sleep', globalThis.awake() === true);
  emit("stt_utterance", { text: "Go to sleep." }); await sleep(200); await settle();
  const n0 = (globalThis.__started ?? []).length;
  globalThis.__sampleTexts = [J({ thought: "open it", risk: "none" }, { do: { action: "open_app", name: "Notes" } }, { end: true, done: true, say: "Opened Notes." })];
  emit("stt_utterance", { text: "and the markets fell again today as the example reporter said okay so hey tact open notes" }); await sleep(1900); await settle();
  const started = (globalThis.__started ?? []).slice(n0);
  t('"hey Tact" in the middle of other talk wakes it, and only the words after it are the task', started.length === 1 && /^open notes$/i.test(String(started[0]).trim()), JSON.stringify(started));
};

// Half-heard fragments in the middle of talk not meant for Tact (the user talking to someone else): after a
// turn the planner judged overheard, a fragment it could only half catch counts as that talk too, so two in a
// row send it back to waiting for "Hey Tact". A fragment on its own, with no such talk, still keeps it
// listening, as before (the user's own words, misheard). Made-up words only.
export default async ({ a, t, sleep, J, emit }) => {
  const settle = async () => { const t0 = Date.now(); while ((a.running || Date.now() - t0 < 300) && Date.now() - t0 < 6000) await sleep(40); };
  const OVERHEARD = J({ thought: "someone talking to another person, not to me", risk: "none" }, { end: true, done: true, overheard: true, say: "" });
  const FRAGMENT = (w) => J({ thought: "a fragment with no request", risk: "none" }, { end: true, done: true, say: `I only caught "${w}". What would you like me to do?` });
  await sleep(300);
  // 1. A fragment on its own keeps it listening.
  emit("stt_utterance", { text: "Hey Tact" }); await sleep(250);
  globalThis.__sampleTexts = [FRAGMENT("the blue")];
  emit("stt_utterance", { text: "the blue" }); await sleep(1900); await settle();
  t("a fragment on its own: still listening (the user's own words, misheard)", globalThis.awake() === true);
  // 2. Talk not meant for Tact, then a fragment: back to waiting.
  globalThis.__sampleTexts = [OVERHEARD];
  emit("stt_utterance", { text: "and then the example neighbour said the bus was late again." }); await sleep(1900); await settle();
  t("  one overheard turn: still listening for a moment", globalThis.awake() === true);
  globalThis.__sampleTexts = [FRAGMENT("the orange one")];
  emit("stt_utterance", { text: "the orange one." }); await sleep(1900); await settle();
  t("a half-heard fragment right after talk not for Tact: back to waiting for Hey Tact", globalThis.awake() === false);
  emit("stt_utterance", { text: "Hey Tact" }); await sleep(250);
  t('"Hey Tact" still wakes it', globalThis.awake() === true);
};

// Talk nearby (a programme playing) that the planner judges not meant for Tact: nothing is said back, nothing
// is kept, and after two such turns in a row Tact goes back to waiting for "Hey Tact". Made-up words only.
export default async ({ a, t, sleep, J, emit, sent }) => {
  const settle = async () => { const t0 = Date.now(); while ((a.running || Date.now() - t0 < 300) && Date.now() - t0 < 6000) await sleep(40); };
  const spoken = () => sent.filter((c) => c === "speak").length;
  const OVERHEARD = J({ thought: "someone on a programme talking, not to me", risk: "none" }, { end: true, done: true, overheard: true, say: "" });
  await sleep(300);
  emit("stt_utterance", { text: "Hey Tact" }); await sleep(250);
  t("awake after Hey Tact", globalThis.awake() === true);
  const s0 = spoken();
  globalThis.__sampleTexts = [OVERHEARD];
  emit("stt_utterance", { text: "and the example chef adds a pinch of salt before we begin." }); await sleep(1900); await settle();
  t("talk not meant for Tact: nothing is said back", spoken() === s0, `${spoken() - s0} spoken`);
  t("  and it is still listening for a moment (one such turn)", globalThis.awake() === true);
  globalThis.__sampleTexts = [OVERHEARD];
  emit("stt_utterance", { text: "now the example host turns to the audience and smiles." }); await sleep(1900); await settle();
  t("two such turns in a row: back to waiting for Hey Tact", globalThis.awake() === false);
  emit("stt_utterance", { text: "Hey Tact" }); await sleep(250);
  t('"Hey Tact" still wakes it', globalThis.awake() === true);
};

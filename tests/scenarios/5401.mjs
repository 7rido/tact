// A model of the user's own (through the helper) that thinks a long time before its first word is NOT
// cut off by the page's silence limit: the helper doesn't pass thinking on, so its own time limits apply.
export default async ({ a, t, sleep, J, acts }) => {
  await sleep(300);
  __done.setStall?.(300, 300);                 // a page silence limit far shorter than the model's pause
  globalThis.__llmDelayMs = 1200;               // silent for 1.2 s, then the answer
  const a0 = acts.length, l0 = (globalThis.__llm ?? []).length;
  globalThis.__llmTexts = [J({ thought: "one click", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Clicked the example button." })];
  await a.run("press the example button");
  const calls = (globalThis.__llm ?? []).slice(l0).filter((x) => !/A Mac agent says/.test(x.prompt ?? "")).length;
  t("a slow own-key model isn't cut off: one call, and its step ran", calls === 1 && acts.length === a0 + 1 && !/^Something went wrong/.test(a.lastSay ?? ""), `${calls} call(s), ${acts.length - a0} action(s), ${a.lastSay}`);
  globalThis.__llmDelayMs = 0; __done.setStall?.(30000, 15000);
};

// The scenario-file loader itself: a file here runs with the same stand-ins as smoke.mjs.
export default async ({ a, t, sleep, J, acts, prompts, nActs }) => {
  await sleep(200);
  const p0 = prompts.length;
  globalThis.__sampleTexts = [J({ thought: "one click", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Clicked the example button." })];
  await a.run("press the example button in the scenario file");
  t("a scenario file runs a task against the stand-ins", prompts.length > p0 && acts.length > 0, `${prompts.length - p0} plan(s), ${acts.length} action(s)`);
  t("  and reads nActs through ctx", typeof nActs === "number");
};

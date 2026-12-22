// Tact's own button by plain words: "move your button to the top right" and the rest go straight to the
// helper (no model); "move the button to the left" (another app's button) still goes to the planner.
export default async ({ a, t, sleep, J, prompts }) => {
  await sleep(300);
  const planned = () => prompts.filter((p) => !/A Mac agent says/.test(p)).length;
  const asked = async (task) => { const p0 = planned(), n0 = (globalThis.__pills ?? []).length; await a.run(task); await sleep(100); return { planned: planned() - p0, pills: (globalThis.__pills ?? []).slice(n0) }; };
  let r = await asked("move your button to the top right");
  t('"move your button to the top right": placed there, no model', r.planned === 0 && r.pills.some((x) => x.place === "top right"), JSON.stringify(r));
  r = await asked("put the bubble in the middle of the other screen");
  t('"… the middle of the other screen": the next display', r.planned === 0 && r.pills.some((x) => x.place === "middle" && x.display === "next"), JSON.stringify(r));
  r = await asked("make your button bigger");
  t('"make your button bigger": a size, no model', r.planned === 0 && r.pills.some((x) => x.user_scale === 1.25), JSON.stringify(r));
  r = await asked("reset your button");
  t('"reset your button"', r.planned === 0 && r.pills.some((x) => x.reset === true), JSON.stringify(r));
  globalThis.__sampleTexts = [J({ thought: "the app's button", risk: "none" }, { end: true, done: true, say: "Done." })];
  r = await asked("move the button to the left");
  t('"move the button to the left" (some app\'s button) goes to the planner', r.planned === 1 && !r.pills.some((x) => x.place != null), JSON.stringify(r));
};

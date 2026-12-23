// A display added, removed or resized while a task runs: a step aimed at a spot (a point or a picture
// coordinate) planned on the old layout isn't done; it's planned again on a fresh look. Steps aimed at a
// named element go on. (Idea from flashcua, written anew.) Everything shown is made up.
export default async ({ a, t, sleep, J, E, filler, acts, emit }) => {
  await sleep(300);
  globalThis.__obsHook = (o) => ({ ...o, elements: [E("e1", "Button", "Example One"), ...filler] });
  const run = async (plan, mid) => {
    globalThis.__sampleTexts = [plan, J({ thought: "again", risk: "none" }, { end: true, done: true, say: "Planned again." })];
    acts.length = 0; globalThis.__actDelayMs = 700;
    const r = a.run("click the example spots");
    await sleep(300); mid?.(); // (while the first click is under way)
    await r; await sleep(150); globalThis.__actDelayMs = 0;
    return acts.map((x) => x.actions?.[0]).filter((x) => x && x.action !== "cursor_position");
  };
  const SPOTS = J({ thought: "click two spots", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "left_click", point: [300, 300], label: "Example Two" } }, { end: true, done: true, say: "Done." });
  let done = await run(SPOTS, () => emit("display_changed", { displays: 1 }));
  t("after the displays change, a spot planned on the old layout isn't clicked", done.length === 1 && done[0].element === "e1", JSON.stringify(done));
  done = await run(SPOTS);
  t("  with nothing changed, both clicks happen", done.length === 2, JSON.stringify(done));
};

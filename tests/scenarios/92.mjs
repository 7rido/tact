// A task that runs out of plans says how far it got, and "continue" carries it on with what was
// done (as after a takeover, scenario 43 in smoke.mjs).
export default async ({ a, t, sleep, J }) => {
  await sleep(300);
  const last = () => (globalThis.__started ?? []).slice(-1)[0] ?? "";
  const step = (i) => J({ thought: `fill in example field ${i}`, risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: false });
  globalThis.__sampleTexts = Array.from({ length: 12 }, (_, i) => step(i + 1)); // MAX_PLANS
  await a.run("fill in the long example form"); await sleep(200); while (a.running) await sleep(50);
  t("out of plans, it says so, how far it got, and that continue goes on",
    a.lastSay === "That's taking too long. So far: fill in example field 12. Say continue to keep going.", a.lastSay);
  t("  every queued plan was used", (globalThis.__sampleTexts ?? []).length === 0, `${(globalThis.__sampleTexts ?? []).length} left`);
  globalThis.__sampleTexts = [J({ thought: "carry on", risk: "none" }, { end: true, done: true, say: "Finished the long example form." })];
  await a.run("continue"); await sleep(300); while (a.running) await sleep(50); await sleep(100);
  t("'continue' carries the same task on", /^fill in the long example form\n\(You were doing this task when it took too many plans/.test(last()), JSON.stringify(last()).slice(0, 120));
  t("  and says what was already done", /Already done, don't redo:\n- left_click/.test(last()), JSON.stringify(last()).slice(-120));
  t("  and the resumed task finished", a.lastSay === "Finished the long example form.", a.lastSay);

  // A task that ends with "Something went wrong" can be carried on the same way.
  const find0 = a.resolveFind;
  a.resolveFind = async () => { throw new Error("a made-up error"); };
  globalThis.__sampleTexts = [J({ thought: "press the example button", risk: "none" }, { do: { action: "left_click", find: "Example button" } }, { end: true, done: true, say: "Pressed it." })];
  await a.run("press the example button"); await sleep(200); while (a.running) await sleep(50);
  a.resolveFind = find0;
  t("an error ends the task as before", /^Something went wrong: a made-up error/.test(a.lastSay ?? ""), a.lastSay);
  globalThis.__sampleTexts = [J({ thought: "carry on", risk: "none" }, { end: true, done: true, say: "Pressed the example button." })];
  await a.run("continue"); await sleep(300); while (a.running) await sleep(50); await sleep(100);
  t("  and 'continue' carries it on", /^press the example button\n\(You were doing this task when something went wrong and you stopped\. Now they say "continue"/.test(last()), JSON.stringify(last()).slice(0, 140));
};

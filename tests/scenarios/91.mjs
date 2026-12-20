// The same failing step, plan after plan: the 2nd time the next plan is told to find another way,
// the 3rd time the task stops (instead of using up all MAX_PLANS plans on it).
export default async ({ a, t, sleep, J, prompts }) => {
  await sleep(300);
  const p0 = prompts.length;
  const miss = () => J({ thought: "press the made-up button", risk: "none" }, { do: { action: "left_click", find: "A made-up name that never shows", timeout: 1 } }, { end: true, done: true, say: "Pressed it." });
  globalThis.__sampleTexts = [miss(), miss(), miss(), miss()];
  await a.run("press the made-up example button"); await sleep(200); while (a.running) await sleep(50);
  const plans = prompts.slice(p0).filter((p) => !/A Mac agent says/.test(p));
  t("it stops after the 3rd identical failure, saying it keeps failing", /^I keep failing at "A made-up name that never shows"/.test(a.lastSay ?? ""), a.lastSay);
  t("  after 3 plans, with the 4th reply never asked for", plans.length === 3 && (globalThis.__sampleTexts ?? []).length === 1, `${plans.length} plan(s), ${(globalThis.__sampleTexts ?? []).length} reply(ies) left`);
  t("  the 3rd plan was told the step failed twice", /This same step has failed twice \(left_click "A made-up name that never shows"\): don't try it again/.test(plans[2] ?? ""));
  t("  and the 2nd was not", !/failed twice/.test(plans[1] ?? ""));
};

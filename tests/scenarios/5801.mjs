// A plan line that can't be read stops the plan there: the steps before it run, the ones after it
// don't, and the next plan is told why. Here a "type" line has an unescaped quote; before, the
// "key Return" after it still ran and would have submitted a half-filled field.
export default async ({ a, t, sleep, J, E, filler, acts, prompts }) => {
  await sleep(200);
  globalThis.__obsHook = (o) => ({ ...o, elements: [E("e1", "Button", "Example search"), E("e2", "TextField", "Example query"), ...filler] });
  const plan1 = [
    '{"thought":"fill the made-up search field and press Return","risk":"none"}',
    '{"do":{"action":"left_click","element":"e2"}}',
    '{"do":{"action":"type","text":"find "blue heron" notes"}}',   // broken JSON: the inner quotes aren't escaped
    '{"do":{"action":"key","text":"Return"}}',
    '{"end":true,"done":true,"say":"Searched."}'].join("\n");
  const plan2 = J({ thought: "the last plan broke off; stop here", risk: "none" }, { end: true, done: true, say: "I stopped before searching." });
  globalThis.__sampleTexts = [plan1, plan2];
  const a0 = acts.length, p0 = prompts.length;
  await a.run("search the example field for a made-up phrase");
  const done = acts.slice(a0).map((x) => x.actions[0]);
  t("the step before the unreadable line ran (the click)", done.some((x) => x.action === "left_click"), JSON.stringify(done));
  t("  no Return was sent after it", !done.some((x) => x.action === "key"), JSON.stringify(done));
  t("  and nothing was typed", !done.some((x) => x.action === "type"));
  const replan = prompts.slice(p0).filter((p) => /\nTask: /.test(p))[1] ?? "";
  t("the next plan is told the line couldn't be read and the steps after it didn't run",
    /\nA plan line couldn't be read \(\{"do":\{"action":"type".*\); the steps after it were not run\./.test(replan), replan.split("\n").filter((l) => /couldn't be read/.test(l)).join(" | ") || "(no such line)");
  t("  and the task ends on the second plan's words, not the broken plan's \"Searched.\"", /stopped before searching/.test(a.lastSay ?? ""), a.lastSay);
  // The undo journal lists what was done: the unreadable line isn't in it.
  const journal = [...(globalThis.__files ?? new Map()).entries()].filter(([p]) => /journal\.json$/.test(p)).map(([, d]) => String(d)).pop() ?? "";
  t("  and it stays out of the undo journal", journal.includes("search the example field") && !/couldn't be read|blue heron/.test(journal), journal.slice(0, 160));
  globalThis.__obsHook = null;
};

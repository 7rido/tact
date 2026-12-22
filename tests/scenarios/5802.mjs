// A done-check that gives no usable answer must not sound like a confirmed success for a risky plan.
// A plan with no risk and no expected check still ends as before.
export default async ({ a, t, sleep, J, E, filler, acts }) => {
  await sleep(200);
  globalThis.__obsHook = (o) => ({ ...o, elements: [E("e1", "Button", "Example row"), ...filler] });
  globalThis.__verifyText = "sorry, I can't tell";   // not JSON: the done-check can't be read
  globalThis.__confirms = [];

  // 1. Risky plan ("delete"), a plain click (no card asks), the check gives garbage.
  let v0 = globalThis.__verifies ?? 0;
  globalThis.__sampleTexts = [J({ thought: "remove the made-up row", risk: "delete" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Removed the example row." })];
  await a.run("remove the example row from the made-up list");
  await sleep(150); // the stats line is written just after the run ends
  t("a risky plan whose done-check can't be read says it couldn't double-check",
    /^Removed the example row\. I couldn't double-check it on screen\.$/.test(a.lastSay ?? ""), a.lastSay);
  t("  the done-check really ran", (globalThis.__verifies ?? 0) > v0, `${(globalThis.__verifies ?? 0) - v0} check(s)`);
  t("  the kept stats say not confirmed, not verified", / · not confirmed/.test(globalThis.__stats ?? "") && !/ · verified/.test(globalThis.__stats ?? ""), globalThis.__stats);
  t("  no card asked (the click alone isn't risky)", !globalThis.__confirms.length, JSON.stringify(globalThis.__confirms));
  t("  and it wasn't remembered as a task", !(globalThis.__appended ?? []).some((l) => /remembered this task/.test(l)) && ![...(globalThis.__files ?? new Map()).entries()].some(([p, d]) => /macros\.json$/.test(p) && /example row/i.test(String(d))));

  // 2. No risk and no check: unchanged.
  v0 = globalThis.__verifies ?? 0;
  globalThis.__sampleTexts = [J({ thought: "open the made-up row", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Opened the example row." })];
  await a.run("open the example row in the made-up list");
  await sleep(150);
  t("a plan with no risk and no check behaves as before (no added words)", a.lastSay === "Opened the example row.", a.lastSay);
  t("  and its stats as before", / · verified/.test(globalThis.__stats ?? "") && !/not confirmed/.test(globalThis.__stats ?? ""), globalThis.__stats);
  t("  its done-check ran too (and gave garbage)", (globalThis.__verifies ?? 0) > v0, `${(globalThis.__verifies ?? 0) - v0} check(s)`);

  // 3. No risk, but a step said what to expect: the check came back as garbage, so not confirmed.
  globalThis.__sampleTexts = [J({ thought: "open it and go on", risk: "none" }, { do: { action: "left_click", element: "e1" }, check: "Example row" },
    { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Opened it twice." })];
  await a.run("open the example row twice in the made-up list");
  t("a plan with no risk but an expected check also says it couldn't double-check", /^Opened it twice\. I couldn't double-check it on screen\.$/.test(a.lastSay ?? ""), a.lastSay);

  // 4. A good done-check on a risky plan: still its own words.
  globalThis.__verifyText = undefined;
  globalThis.__sampleTexts = [J({ thought: "remove another made-up row", risk: "delete" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Removed it." })];
  await a.run("remove the second example row from the made-up list");
  t("a risky plan with a readable done-check says what the check said", a.lastSay === "Verified.", a.lastSay);
  const kept = [...(globalThis.__files ?? new Map()).entries()].filter(([p]) => /macros\.json$/.test(p)).map(([, d]) => String(d)).pop() ?? "";
  t("  (control: a confirmed run like this one is remembered, so the check above means something)", /second example row/i.test(kept), kept.slice(0, 120));
  globalThis.__obsHook = null;
};

// The done-check asks for proof (each need of the task with the words that show it) and uses it only
// to catch a "complete" whose quote isn't on screen; a reply without that list, or in another shape,
// is read as before. Each case runs a made-up task with a scripted planner and a scripted checker:
// "Save" really saves; "Export" doesn't. After its plans the planner keeps repeating the last one.
export default async ({ a, t, sleep, J, E, filler, acts, prompts }) => {
  await sleep(200);
  let saved = false;
  const isSaved = () => acts.some((x) => x.actions?.[0]?.element === "e2" && x.actions[0].action === "left_click");
  globalThis.__obsHook = (o) => {
    saved = isSaved();
    return { ...o, window: { ...(o.window ?? {}), title: "Example Report", frame: [0, 0, 1200, 800] },
      elements: [E("e1", "Button", "Export"), E("e2", "Button", "Save"), ...filler,
        E("e15", "StaticText", saved ? "Saved to Reports" : "Example report, not saved yet"), E("e16", "TextField", "Status", { value: saved ? "Saved" : "Draft" })],
      texts: saved ? ["Synced", "12:04"] : ["Not synced"] };
  };
  const GOOD = J({ thought: "click Save", risk: "none" }, { do: { action: "left_click", element: "e2" } }, { end: true, done: true, say: "Saved." });
  const WRONG = J({ thought: "click Export; then it is Saved to Reports", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Saved." });
  const FILES = J({ thought: "write the notes, then click Save", risk: "none" }, { do: { action: "files", op: "write", path: "~/Documents/example-notes.txt", text: "made-up notes" } },
    { do: { action: "left_click", element: "e2" } }, { end: true, done: true, say: "Saved." });
  const req = (evidence, status = "satisfied", requirement = "the example report is saved") => ({ requirement, status, evidence });
  const newR = (complete, reqs, why = "") => JSON.stringify({ complete, requirements: reqs, why, say: complete ? "Saved." : "" });
  const oldR = (complete) => JSON.stringify({ complete, why: complete ? "" : "the report isn't saved", say: complete ? "Saved." : "" });
  // Checkers: honest ones look at the real state; fooled ones say complete whatever the screen shows.
  const C = {
    newQuote: (q) => () => newR(true, [req(q)]),
    honestNew: () => (saved ? newR(true, [req("Saved to Reports")]) : newR(false, [req("", "unmet")], "the report isn't saved")),
    honestOld: () => oldR(saved),
    fooledThought: () => newR(true, [req("Saved to Reports")]),                          // the plan's own words; off screen until saved
    fooledInvented: () => newR(true, [req(saved ? "Saved to Reports" : "Report saved successfully")]),
    fooledInventedAlways: () => newR(true, [req("Report saved successfully")]),
    fooledIrrelevant: () => newR(true, [req("Save")]),                                   // a real on-screen word that proves nothing
    fooledOld: () => oldR(true),
  };
  const cases = [
    // (a) truly done, the proof on screen
    ["a1", "done: exact on-screen quote", [GOOD], C.newQuote("Saved to Reports")],
    ["a2", "done: quote differs in case/punctuation", [GOOD], C.newQuote("SAVED to reports!")],
    ["a3", "done: quote is a paraphrase with extra words", [GOOD], C.newQuote("saved to the Reports folder")],
    ["a4", "done: quote cut short", [GOOD], C.newQuote("Saved to Rep")],
    ["a5", "done: quote is the window title", [GOOD], C.newQuote("Example Report")],
    ["a6", "done: quote is the action taken", [GOOD], C.newQuote('left_click "Save" ok')],
    ["a7", "done: proof by absence (quotes what is gone)", [GOOD], () => newR(true, [req("Example report, not saved yet", "satisfied", "the 'not saved' notice is gone")])],
    ["a8", "done: empty evidence", [GOOD], C.newQuote("")],
    ["a9", "done: a requirement marked unknown", [GOOD], () => newR(true, [req("Saved to Reports"), req("", "unknown", "the copy is backed up")])],
    ["a10", "done: quote from an off-screen file step", [FILES], C.newQuote("example-notes.txt")],
    ["a11", "done: quote is role and name as the prompt shows them", [GOOD], C.newQuote('StaticText "Saved to Reports"')],
    ["a12", "done: quote is a name and its value", [GOOD], C.newQuote('TextField "Status" ="Saved"')],
    ["a13", "done: quote is the prompt's header words", [GOOD], C.newQuote('app Safari, window "Example Report"')],
    ["a14", "done: quote joins two texts side by side", [GOOD], C.newQuote("Synced · 12:04")],
    // (b) claimed done, but the screen shows it isn't
    ["b1", "not done: checker says false (new format)", [WRONG, GOOD], C.honestNew],
    ["b2", "not done: checker says false (old format)", [WRONG, GOOD], C.honestOld],
    ["b3", "not done: checker fooled, quotes the plan's thought", [WRONG, GOOD], C.fooledThought],
    ["b4", "not done: checker fooled, invented quote", [WRONG, GOOD], C.fooledInvented],
    ["b5", "not done: checker fooled, real but irrelevant quote", [WRONG, GOOD], C.fooledIrrelevant],
    ["b6", "not done: checker fooled, old format", [WRONG, GOOD], C.fooledOld],
    ["b7", "not done, can't be fixed: invented quote every time", [WRONG], C.fooledInventedAlways],
    // (c) old-format or malformed check replies on a done task
    ["c1", "done: old-format reply", [GOOD], () => oldR(true)],
    ["c2", "done: malformed reply (no JSON)", [GOOD], () => "I believe the report was saved."],
    ["c3", "done: requirements as plain strings", [GOOD], () => JSON.stringify({ complete: true, requirements: ["the example report is saved"], say: "Saved." })],
    ["c4", "done: requirement with no fields", [GOOD], () => JSON.stringify({ complete: true, requirements: [{}], say: "Saved." })],
    ["c5", "done: cut-off JSON", [GOOD], () => '{"complete": true, "requirements": [{"requirement": "the example report is sav'],
  ];
  const run = async (id, plans, checker) => {
    acts.length = 0; saved = false;
    globalThis.__sampleTexts = [...plans, ...Array(14).fill(plans[plans.length - 1])];
    globalThis.__verifyText = checker;
    const p0 = prompts.length;
    await a.run(`save the example report to Reports, case ${id}`);
    await sleep(100);
    return { plans: prompts.slice(p0).filter((p) => /\nTask: /.test(p) && !/A Mac agent says/.test(p)).length, saved: isSaved(), say: a.lastSay ?? "" };
  };
  const byId = Object.fromEntries(cases.map(([id, name, plans, checker]) => [id, { name, plans, checker }]));
  // A done task reads as on main: one plan, the plan's own words.
  for (const id of ["a1", "a2", "a3", "a4", "a5", "a6", "a7", "a8", "a9", "a10", "a11", "a12", "a13", "a14", "c1", "c2", "c3", "c4", "c5"]) {
    const r = await run(id, byId[id].plans, byId[id].checker);
    t(`${id} ${byId[id].name}: done in one plan`, r.plans === 1 && r.saved && r.say === "Saved.", JSON.stringify(r));
  }
  // A checker that says not done: replanned once, as on main.
  for (const id of ["b1", "b2"]) {
    const r = await run(id, byId[id].plans, byId[id].checker);
    t(`${id} ${byId[id].name}: replanned and saved`, r.plans === 2 && r.saved && r.say === "Saved.", JSON.stringify(r));
  }
  // A checker fooled into "complete" with a quote that isn't on screen: caught, and the next plan saves.
  for (const id of ["b3", "b4"]) {
    const r = await run(id, byId[id].plans, byId[id].checker);
    t(`${id} ${byId[id].name}: caught, replanned and saved`, r.plans === 2 && r.saved && r.say === "Saved.", JSON.stringify(r));
  }
  const p0 = prompts.length;
  let r = await run("b3x", byId.b3.plans, byId.b3.checker);
  const replan = prompts.slice(p0).filter((p) => /\nTask: /.test(p) && !/A Mac agent says/.test(p))[1] ?? "";
  t("  the next plan is told which quote wasn't on screen", /Claimed done, but the screen says otherwise: "Saved to Reports" isn't on screen/.test(replan), replan.split("\n").filter((l) => /Claimed done/.test(l)).join(" | ") || "(no such line)");
  const vp = prompts.slice(p0).find((p) => /A Mac agent says it finished/.test(p)) ?? "";
  t("  the checker sees the steps done, not the plan's thoughts", /Steps done:\n- left_click "Export" ok/.test(vp) && !/Plan 1:|then it is Saved/.test(vp), vp.split("Steps done:")[1]?.slice(0, 120));
  // A checker that keeps quoting what isn't there: one more plan only, then "not confirmed".
  r = await run("b7", byId.b7.plans, byId.b7.checker);
  t(`b7 ${byId.b7.name}: two plans, then said as not confirmed`, r.plans === 2 && !/taking too long/.test(r.say) && /couldn't double-check it on screen/.test(r.say), JSON.stringify(r));
  // What a quote can't show isn't caught (as on main): a real but irrelevant word, or an old-format yes.
  for (const id of ["b5", "b6"]) {
    r = await run(id, byId[id].plans, byId[id].checker);
    t(`${id} ${byId[id].name}: taken at its word, as before`, r.plans === 1 && r.say === "Saved.", JSON.stringify(r));
  }
  // A plan that acts, then asks for a screenshot only to see whether it worked: the short check's yes
  // ends it, as before; a yes whose quote isn't there doesn't.
  const LOOK = (el) => J({ thought: "click, then look", risk: "none" }, { do: { action: "left_click", element: el } }, { do: { action: "left_click", element: "e3" } }, { do: { action: "screenshot" } }, { end: true, done: true, say: "Saved." });
  r = await run("q1", [LOOK("e2")], C.newQuote("Saved to Reports"));
  t("a plan that asks to look after acting: a proven yes ends it in one plan", r.plans === 1 && r.saved, JSON.stringify(r));
  r = await run("q2", [LOOK("e1"), GOOD], C.fooledInvented);
  t("  a yes with a made-up quote doesn't, and the next plan saves", r.plans === 2 && r.saved, JSON.stringify(r));
  // Fastest: "done" is said at once and checked in the background; only a "not done", or now a yes
  // whose quote isn't on screen, leaves an "I may not have finished" note.
  const P = globalThis.__done.prefs, speed0 = P.speed;
  P.speed = "fastest";
  const late = async (id, plans, checker) => {
    const n0 = (globalThis.__appended ?? []).length;
    const res = await run(id, plans, checker); await sleep(400);
    return { ...res, notes: (globalThis.__appended ?? []).slice(n0).filter((l) => /"late_check"/.test(l)).length };
  };
  for (const id of ["a1", "a11", "a12", "a13", "a14", "c1", "c3"]) {
    r = await late(`f${id}`, byId[id].plans, byId[id].checker);
    t(`fastest, ${id} ${byId[id].name}: no late note`, r.notes === 0 && r.say === "Saved.", JSON.stringify(r));
  }
  r = await late("fb4", byId.b4.plans, byId.b4.checker);
  t("fastest, a made-up quote on an unsaved report: one late note", r.notes === 1, JSON.stringify(r));
  P.speed = speed0;
  globalThis.__verifyText = undefined; globalThis.__obsHook = null;
};

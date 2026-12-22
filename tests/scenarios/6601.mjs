// A step planned on an older look runs after a check looked again: its control is found again by
// role and label. When it is gone, or its label now shows more than once and none is where it was,
// the step is refused and planned again, instead of clicking where the control used to be (or the
// nearest one of several). A repeated or empty label still counts for the one at the same place,
// and a new window title alone changes nothing. An unlabeled row is named by its value.
export default async ({ a, t, sleep, J, E, acts, prompts }) => {
  await sleep(200);
  const B = (id, label, frame, extra = {}) => E(id, "Button", label, { frame, ...extra });
  const pad = Array.from({ length: 10 }, (_, i) => B("e" + (i + 20), "Example filler " + i, [600, 30 * i + 20, 80, 20]));
  // before: the screen the plan was made on; after: the screen once the first click's check has looked.
  const run = async (task, before, after, second, { title = null } = {}) => {
    const a0 = acts.length, p0 = prompts.length;
    globalThis.__obsHook = (o) => {
      const done = acts.length > a0;
      return { ...o, elements: [...(done ? after : before), ...pad], texts: done ? ["Example step one done"] : [],
        window: { ...o.window, frame: [0, 0, 800, 600], title: done && title ? title : "Example window" } };
    };
    globalThis.__sampleTexts = [
      J({ thought: "two clicks", risk: "none" }, { do: { action: "left_click", element: "e1" }, check: "Example step one done" },
        { do: { action: "left_click", element: second } }, { end: true, done: true, say: "Clicked both." }),
      J({ thought: "the screen moved on", risk: "none" }, { end: true, done: true, say: "Planned again." }),
    ];
    await a.run(task); await sleep(100);
    const did = acts.slice(a0).map((x) => x.actions[0]);
    const failed = prompts.slice(p0).join("\n").split("\n").filter((l) => /FAILED/.test(l));
    return { clicks: did.length, second: did[1]?.element ?? did[1]?.coordinate ?? null, say: a.lastSay, failed };
  };

  // 1. Gone: the second step's button is no longer there (a new one sits in its place).
  let r = await run("press the example next button twice",
    [B("e1", "Example go", [100, 100, 80, 20]), B("e2", "Example next eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NSJ9", [100, 200, 80, 20])],
    [B("e1", "Example go", [100, 100, 80, 20]), B("e2", "Example finish", [100, 200, 80, 20])], "e2");
  t("a control that is gone after a check is not clicked where it used to be: the step is planned again",
    r.clicks === 1 && r.say === "Planned again.", JSON.stringify(r));
  t("  the next plan is told why, with the label masked",
    r.failed.some((l) => /is no longer on the screen/.test(l)) && !r.failed.some((l) => /eyJhbGciOiJIUzI1NiJ9/.test(l)), r.failed.join(" | "));

  // 2. Ambiguous: two "Example details" buttons, and after the check both have moved down a row.
  r = await run("open the example details",
    [B("e1", "Example go", [100, 100, 80, 20]), B("e2", "Example details", [300, 200, 80, 20]), B("e3", "Example details", [300, 240, 80, 20])],
    [B("e1", "Example go", [100, 100, 80, 20]), B("e2", "Example details", [300, 220, 80, 20]), B("e3", "Example details", [300, 260, 80, 20])], "e2");
  t("a label shown twice with neither where it was is not clicked (not the nearest one either)",
    r.clicks === 1 && r.say === "Planned again.", JSON.stringify(r));
  t("  the next plan is told it is there twice", r.failed.some((l) => /on the screen 2 times now/.test(l)), r.failed.join(" | "));

  // 3. The same label twice, one still at the same place (with a new id): that one is clicked.
  r = await run("open the first example details",
    [B("e1", "Example go", [100, 100, 80, 20]), B("e2", "Example details", [300, 200, 80, 20]), B("e3", "Example details", [300, 240, 80, 20])],
    [B("e1", "Example go", [100, 100, 80, 20]), B("e4", "Example new", [100, 150, 80, 20]), B("e5", "Example details", [300, 201, 80, 20]), B("e6", "Example details", [300, 240, 80, 20])], "e2");
  t("a repeated label still counts for the one at the same place", r.clicks === 2 && r.second === "e5" && r.say !== "Planned again.", JSON.stringify(r));

  // 4. No label: the one unlabeled button at the same place.
  r = await run("press the example icon button",
    [B("e1", "Example go", [100, 100, 80, 20]), B("e2", "", [300, 300, 24, 24]), B("e3", "", [340, 300, 24, 24])],
    [B("e1", "Example go", [100, 100, 80, 20]), B("e7", "", [300, 300, 24, 24]), B("e8", "", [340, 300, 24, 24])], "e2");
  t("an unlabeled control at the same place is clicked", r.clicks === 2 && r.second === "e7" && r.say !== "Planned again.", JSON.stringify(r));

  // 5. Only the window's title changed: the button is still there, so it is clicked.
  r = await run("press the example next button after the title changes",
    [B("e1", "Example go", [100, 100, 80, 20]), B("e2", "Example next", [100, 200, 80, 20])],
    [B("e1", "Example go", [100, 100, 80, 20]), B("e2", "Example next", [100, 200, 80, 20])], "e2", { title: "Example window, step two" });
  t("a new window title alone doesn't stop a click", r.clicks === 2 && r.second === "e2" && r.say !== "Planned again.", JSON.stringify(r));

  // 6. Unlabeled rows named by their value (as Finder's are): after the check the list is sorted the
  // other way, so the planned row is now where the other one was. The planned row is clicked, not
  // whichever row sits at its old place.
  const R = (id, value, y) => E(id, "Row", "", { frame: [100, y, 300, 20], value });
  r = await run("select the example report a row",
    [B("e1", "Example go", [100, 100, 80, 20]), R("e2", "Example report A", 300), R("e3", "Example report B", 320)],
    [B("e1", "Example go", [100, 100, 80, 20]), R("e4", "Example report B", 300), R("e5", "Example report A", 320)], "e2");
  t("an unlabeled row is found again by its value, not by its old place", r.clicks === 2 && r.second === "e5", JSON.stringify(r));
  globalThis.__obsHook = null;
};

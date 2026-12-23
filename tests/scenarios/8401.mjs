// A yes covers the screen it was asked on (an idea from TerpPilot: a delete whose window moved on
// while the user was being asked is not done). After the yes, Tact looks again: the control the
// step aims at must still be there with the same role, name and place, and for a key that acts on
// the selection (Delete, Return) the same thing must still be focused or selected. Otherwise the
// step is not done, the user is told, and it is planned again from the new screen. A screen that
// stayed the same is looked at once more and the step goes ahead.
// And just before a click on a page in a browser that wasn't asked about, a plan's look that is no
// longer fresh is checked once more (words only): a control that went away meanwhile isn't clicked.
// A fresh plan's look adds no look.
export default async ({ a, t, sleep, J, E, el, acts, observes, prompts }) => {
  await sleep(200);
  const B = (id, label, frame, extra = {}) => E(id, "Button", label, { frame, ...extra });
  const R = (id, label, y, extra = {}) => E(id, "Row", label, { frame: [100, y, 300, 20], ...extra });
  const pad = Array.from({ length: 10 }, (_, i) => B("e" + (i + 20), "Example filler " + i, [600, 30 * i + 20, 80, 20]));
  let flipped = false;
  // (seen: words read from the pixels, before and after the flip)
  const screen = (before, after, app = { name: "Safari", pid: 1, bundle_id: "com.apple.Safari" }, seen = [[], []]) => {
    flipped = false;
    globalThis.__obsHook = (o) => ({ ...o, app, elements: [...(flipped ? after : before), ...pad], texts: [], seen: flipped ? seen[1] : seen[0],
      window: { ...o.window, frame: [0, 0, 800, 600], title: "Example orders" } });
  };
  // Runs a task whose one step asks; `change` flips the screen just before the yes.
  const askRun = async (task, plan, change) => {
    const a0 = acts.length, c0 = (globalThis.__confirms ?? []).length, l0 = (globalThis.__appended ?? []).length;
    let obsAtYes = -1, obsAtAct = -1;
    globalThis.__actResult = () => { obsAtAct = observes.length; return undefined; };
    el("confirm-yes").onclick = null;
    globalThis.__sampleTexts = [plan, J({ thought: "the screen moved on", risk: "none" }, { end: true, done: true, say: "Planned again." })];
    const run = a.run(task);
    for (let i = 0; i < 100 && typeof el("confirm-yes").onclick !== "function"; i++) await sleep(30);
    const askedAt = typeof el("confirm-yes").onclick === "function";
    if (change) flipped = true;
    obsAtYes = observes.length;
    el("confirm-yes").onclick?.();
    await run; await sleep(100);
    globalThis.__actResult = undefined;
    const logs = (globalThis.__appended ?? []).slice(l0).join("\n");
    return { asked: askedAt, confirms: (globalThis.__confirms ?? []).slice(c0).map((c) => c.approved), acted: acts.length - a0,
      lookedAfterYes: obsAtAct > obsAtYes, dropped: /"yes_dropped"/.test(logs), say: a.lastSay };
  };

  // 1. The screen changes while the user is asked: the rows were sorted again, so the delete button
  // now at that place is another order's, and the planned one moved down.
  screen([B("e1", "Delete example order 12", [100, 200, 180, 24]), B("e2", "Delete example order 15", [100, 240, 180, 24])],
    [B("e3", "Delete example order 15", [100, 200, 180, 24]), B("e4", "Delete example order 12", [100, 300, 180, 24])]);
  let r = await askRun("delete the example order 12",
    J({ thought: "delete it", risk: "delete" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Deleted it." }), true);
  t("a yes given while the screen changed is dropped: nothing is clicked", r.asked && r.confirms[0] === true && r.acted === 0, JSON.stringify(r));
  t("  the step is planned again from the new screen, and the log says why", r.dropped && r.say === "Planned again.", JSON.stringify(r));

  // 2. The screen stays the same: it is looked at again after the yes, and the click goes ahead.
  screen([B("e1", "Delete example order 12", [100, 200, 180, 24]), B("e2", "Delete example order 15", [100, 240, 180, 24])], []);
  r = await askRun("delete the example order 12",
    J({ thought: "delete it", risk: "delete" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Deleted it." }), false);
  t("a yes on a screen that stayed the same works, after one more look", r.asked && r.acted === 1 && r.lookedAfterYes && !r.dropped && r.say !== "Planned again.", JSON.stringify(r));

  // 3. Another row is selected before a Delete key: the yes was for the first one, so nothing is deleted.
  screen([R("e1", "Example report A", 300, { focused: true }), R("e2", "Example report B", 320)],
    [R("e1", "Example report A", 300), R("e2", "Example report B", 320, { focused: true })], { name: "Example Files", pid: 4, bundle_id: "com.example.files" });
  r = await askRun("delete the example report a",
    J({ thought: "delete the selected row", risk: "delete" }, { do: { action: "key", text: "delete" } }, { end: true, done: true, say: "Deleted it." }), true);
  t("a selection that changed before a Delete key drops the yes: no key is pressed", r.asked && r.confirms[0] === true && r.acted === 0 && r.dropped && r.say === "Planned again.", JSON.stringify(r));

  // 4. A click on a page, not asked about, planned on a look that is no longer fresh (the model took
  // 0.6 s), whose button went away meanwhile: looked at again first, and planned again, not clicked.
  const next = [B("e1", "Example next", [100, 200, 120, 24])];
  screen(next, [B("e5", "Example finish", [100, 200, 120, 24])]);
  globalThis.__sampleTexts = [J({ thought: "press next", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Pressed next." }),
    J({ thought: "the page moved on", risk: "none" }, { end: true, done: true, say: "Planned again." })];
  globalThis.__sampleDelayMs = 600;
  let a0 = acts.length;
  const run = a.run("move on in the example form");
  await sleep(300); flipped = true; await run; await sleep(100);
  globalThis.__sampleDelayMs = 0;
  t("a page click planned on an older look whose button has gone is not clicked: planned again", acts.length === a0 && a.lastSay === "Planned again.", `${acts.length - a0} act(s) | ${a.lastSay}`);

  // 6. The same, with its button still in place but another site in the address field (another tab came up).
  const addr = (v) => E("e9", "TextField", "Address and search bar", { frame: [200, 10, 400, 22], value: v });
  screen([...next, addr("shop.example.com")], [...next, addr("mail.example.org")]);
  globalThis.__sampleTexts = [J({ thought: "press next", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Pressed next." }),
    J({ thought: "another site", risk: "none" }, { end: true, done: true, say: "Planned again." })];
  globalThis.__sampleDelayMs = 600;
  a0 = acts.length;
  const run6 = a.run("move on in the example form");
  await sleep(300); flipped = true; await run6; await sleep(100);
  globalThis.__sampleDelayMs = 0;
  t("a page click when another site now shows in the address field is not clicked: planned again", acts.length === a0 && a.lastSay === "Planned again.", `${acts.length - a0} act(s) | ${a.lastSay}`);

  // 7. A risky click on words read from the pixels: while the user is asked the list is sorted again,
  // and other words now show at that place. The words are read again after the yes, so nothing is clicked.
  const W = (text, y) => ({ id: "s1", text, frame: [100, y, 160, 20] });
  screen([], [], { name: "Example Shop", pid: 6, bundle_id: "com.example.shop" }, [[W("Remove example item 3", 400)], [W("Remove example item 4", 400), { ...W("Remove example item 3", 440), id: "s2" }]]);
  r = await askRun("remove the example item 3",
    J({ thought: "remove it", risk: "delete" }, { do: { action: "left_click", element: "s1" } }, { end: true, done: true, say: "Removed it." }), true);
  t("a yes for words read from the pixels is dropped when other words show there now", r.asked && r.confirms[0] === true && r.acted === 0 && r.dropped && r.say === "Planned again.", JSON.stringify(r));

  // 5. With a fresh plan's look, a page click adds no look: as many as the same click outside a browser.
  const looks = async (app) => {
    screen(next, [], app);
    globalThis.__sampleTexts = [J({ thought: "press next", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Pressed next." })];
    const o0 = observes.length; a0 = acts.length;
    await a.run("move on in the example form"); await sleep(100);
    return { looks: observes.length - o0, acted: acts.length - a0 };
  };
  const inBrowser = await looks({ name: "Safari", pid: 1, bundle_id: "com.apple.Safari" });
  const outside = await looks({ name: "Example Notes", pid: 5, bundle_id: "com.example.notes" });
  t("a page click on a fresh look takes no extra look", inBrowser.acted === 1 && outside.acted === 1 && inBrowser.looks === outside.looks, JSON.stringify({ inBrowser, outside }));
  globalThis.__obsHook = null;
};

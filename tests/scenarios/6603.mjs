// wait_for watches the screen until its words show (up to its timeout). When the screen clearly
// moves on instead, it stops about 1.5 s later and plans again: a dialog or sheet that asks
// something comes up, or a different app comes to the front. A progress sheet with only Cancel, a
// new button on the page, a new title, or the app that the step before opened, keep it waiting.
export default async ({ a, t, sleep, J, E, filler, prompts }) => {
  await sleep(200);
  const app = { name: "Example Editor", pid: 7, bundle_id: "com.example.editor" };
  const other = { name: "Example Other App", pid: 9, bundle_id: "com.example.other" };
  // change(ms since the plan was asked for) -> what the screen shows then, over the plain one.
  const screen = (change) => {
    const p0 = prompts.length; let t0 = 0;
    globalThis.__obsHook = (o) => {
      if (prompts.length > p0 && !t0) t0 = Date.now();
      const base = { ...o, app, window: { title: "Example document", frame: [0, 0, 800, 600] }, elements: [E("e1", "Button", "Example export"), ...filler], texts: [], elements_hash: "plain" };
      return { ...base, ...(t0 ? change(Date.now() - t0, base) : {}) };
    };
  };
  const run = async (task, steps = []) => {
    globalThis.__sampleTexts = [
      J({ thought: "wait for the export", risk: "none" }, ...steps, { do: { action: "wait_for", text: "Example export complete", timeout: 8 } }, { end: true, done: true, say: "Export finished." }),
      J({ thought: "the screen moved on", risk: "none" }, { end: true, done: true, say: "Planned again." }),
    ];
    const p0 = prompts.length, t0 = Date.now();
    await a.run(task);
    return { ms: Date.now() - t0, say: a.lastSay, lines: prompts.slice(p0).join("\n").split("\n").filter((l) => /wait_for/.test(l)) };
  };
  const done = (b) => ({ texts: ["Example export complete"], elements_hash: "done", window: { ...b.window, title: "Example export complete" } });

  // 1. A sheet that asks something comes up and stays.
  screen((ms, b) => ms < 600 ? {} : { window: { ...b.window, modal: "sheet" }, elements: [...b.elements, E("e30", "Button", "Example replace"), E("e31", "Button", "Cancel")], elements_hash: "sheet" });
  let r = await run("export the example document");
  t("a sheet that asks something ends the wait early (not after 8 s)", r.ms < 5000 && r.say === "Planned again.", JSON.stringify({ ms: r.ms, say: r.say }));
  t("  the next plan is told what came up", r.lines.some((l) => /STOPPED EARLY.*a sheet came up with "Example replace"/.test(l)), r.lines.join(" | "));

  // 2. Another app comes to the front and stays.
  screen((ms) => ms < 600 ? {} : { app: other, window: { title: "Example other window", frame: [0, 0, 800, 600] }, elements_hash: "other" });
  r = await run("export the example document again");
  t("another app in front ends the wait early", r.ms < 5000 && r.say === "Planned again." && r.lines.some((l) => /the front app is now "Example Other App"/.test(l)),
    JSON.stringify({ ms: r.ms, say: r.say, lines: r.lines }));

  // 3. A progress sheet with only Cancel, then the words: it keeps waiting.
  screen((ms, b) => ms < 600 ? {} : ms < 3600 ? { window: { ...b.window, modal: "sheet" }, elements: [...b.elements, E("e30", "Button", "Cancel")], elements_hash: "progress" } : done(b));
  r = await run("export the example document with progress");
  t("a progress sheet with only Cancel keeps it waiting", r.say !== "Planned again." && r.ms >= 3600, JSON.stringify({ ms: r.ms, say: r.say }));

  // 4. A new button on the page and a new title (no dialog): it keeps waiting.
  screen((ms, b) => ms < 600 ? {} : ms < 3600 ? { window: { ...b.window, title: "Example document, exporting" }, elements: [...b.elements, E("e30", "Button", "Example show details")], elements_hash: "busy" } : done(b));
  r = await run("export the example document and watch it");
  t("a new button and a new title alone keep it waiting", r.say !== "Planned again." && r.ms >= 3600, JSON.stringify({ ms: r.ms, say: r.say }));

  // 5. Right after open_app, the app it opened coming to the front is expected.
  screen((ms, b) => ms < 600 ? {} : ms < 3600 ? { app: other, window: { title: "Example other window", frame: [0, 0, 800, 600] }, elements_hash: "other" } : { ...done(b), app: other });
  r = await run("open the other example app and wait for it", [{ do: { action: "open_app", name: "Example Other Opener" } }]);
  t("after open_app, another app in front keeps it waiting", r.say !== "Planned again." && r.ms >= 3600, JSON.stringify({ ms: r.ms, say: r.say }));
  globalThis.__obsHook = null;
};

// After a step, its check waits for the screen to show what was expected (2.5 s, or 8 s for a page
// or an app that loads). When a different app comes to the front instead, though the step opened
// nothing, the wait ends about 0.8 s later and the plan is made again from that app, rather than
// waiting out the clock (and then asking whether the step worked). A step that opens something
// (an app, a link) is expected to bring another app to the front, and waits as before.
export default async ({ a, t, sleep, J, E, filler, acts, prompts }) => {
  await sleep(200);
  const mine = { name: "Example Browser", pid: 7, bundle_id: "com.example.browser" };
  const other = { name: "Example Other App", pid: 9, bundle_id: "com.example.other" };
  // The other app comes to the front right after the first act; `ready` (ms after it) shows the check's words.
  const screen = (button, ready = null) => {
    const a0 = acts.length; let at = 0;
    globalThis.__obsHook = (o) => {
      const done = acts.length > a0; if (done && !at) at = Date.now();
      const shown = done && ready != null && Date.now() - at >= ready;
      return { ...o, app: done ? other : mine, window: { title: done ? "Example other window" : "Example page", frame: [0, 0, 800, 600] },
        elements: [button, ...filler], texts: shown ? ["Example dashboard ready"] : [], elements_hash: done ? "other" : "mine" };
    };
    return a0;
  };
  // Were stepWorked still asked after the app changed, this wrong stand-in would say "worked" and hide it.
  globalThis.__stepWorked = '{"worked": true, "why": "stand-in"}';

  // 1. A plain button; another app takes the front and the check's words never show.
  screen(E("e1", "Button", "Example go"));
  globalThis.__sampleTexts = [
    J({ thought: "press go", risk: "none" }, { do: { action: "left_click", element: "e1" }, check: "Example dashboard ready" }, { end: true, done: true, say: "Opened the dashboard." }),
    J({ thought: "another app came up", risk: "none" }, { end: true, done: true, say: "Another app came to the front, so I stopped." }),
  ];
  let p0 = prompts.length, t0 = Date.now();
  await a.run("open the example dashboard");
  let ms = Date.now() - t0;
  t("another app taking the front ends a check's wait early (not after 2.5 s)", ms < 2200, `${ms} ms`);
  t("  the next plan is told which app is in front now", prompts.slice(p0).some((p) => /The front app changed to "Example Other App" after that step/.test(p)),
    `${prompts.length - p0} prompt(s)`);
  t("  and the task ends on that plan's words", a.lastSay === "Another app came to the front, so I stopped.", a.lastSay);

  // 2. A link: the app it opens is expected in front; the check's words show 1.2 s later.
  screen(E("e1", "Link", "Example report link"), 1200);
  globalThis.__sampleTexts = [
    J({ thought: "follow the link", risk: "none" }, { do: { action: "left_click", element: "e1" }, check: "Example dashboard ready" }, { end: true, done: true, say: "Opened the report." }),
    J({ thought: "should not be needed", risk: "none" }, { end: true, done: true, say: "Planned again." }),
  ];
  p0 = prompts.length;
  await a.run("open the example report link");
  t("a link that brings another app to the front still waits for its check", a.lastSay !== "Planned again." && !prompts.slice(p0).some((p) => /The front app changed/.test(p)),
    `${a.lastSay} | ${prompts.length - p0} prompt(s)`);

  // 3. open_app: the same, for the app it opens.
  screen(E("e1", "Button", "Example go"), 1200);
  globalThis.__sampleTexts = [
    J({ thought: "open the app", risk: "none" }, { do: { action: "open_app", name: "Example Other App" }, check: "Example dashboard ready" }, { end: true, done: true, say: "Opened it." }),
    J({ thought: "should not be needed", risk: "none" }, { end: true, done: true, say: "Planned again." }),
  ];
  p0 = prompts.length;
  await a.run("open the example other app");
  t("open_app's own app coming to the front still waits for its check", a.lastSay !== "Planned again." && !prompts.slice(p0).some((p) => /The front app changed/.test(p)),
    `${a.lastSay} | ${prompts.length - p0} prompt(s)`);

  globalThis.__stepWorked = undefined;
  globalThis.__obsHook = null;
};

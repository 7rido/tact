// The floating button stands aside from what Tact is about to click (pill_avoid before the click, back
// home when the task ends), and a resize by hand (pill_resized) moves the size setting and its slider.
export default async ({ a, t, sleep, J, E, filler, el, emit, sent, acts }) => {
  await sleep(300);
  const P = globalThis.__done.prefs;
  globalThis.__obsHook = (o) => ({ ...o, elements: [E("e1", "Button", "Save"), E("e2", "TextField", "Search"), ...filler] });
  const run = async (task, ...steps) => {
    globalThis.__sampleTexts = [J({ thought: "do it", risk: "none" }, ...steps.map((s) => ({ do: s })), { end: true, done: true, say: "Done." })];
    globalThis.__avoids = []; acts.length = 0;
    const from = sent.length;
    await a.run(task); await sleep(120);
    return { avoids: globalThis.__avoids, cmds: sent.slice(from), from };
  };
  // A click on a button: its frame goes to the helper before the click.
  let r = await run("press the example save button", { action: "left_click", element: "e1" });
  const first = r.avoids.find((x) => x.frames?.length);
  const actAt = sent.indexOf("act", first?.sent ?? Infinity);
  t("before a click, the helper is told what it will click (pill_avoid with its frame)", !!first && JSON.stringify(first.frames) === "[[10,10,80,20]]" && acts.length === 1, JSON.stringify(r.avoids));
  t("  and the click waits for it: pill_avoid comes before the act", !!first && actAt > first.sent && !sent.slice(first.sent, actAt).includes("act"), r.cmds.join(","));
  t("  when the task ends the button goes back where the user put it (pill_avoid with nothing)", r.avoids.some((x) => !x.frames && x.sent > actAt), JSON.stringify(r.avoids));
  // Typing into a field: the field's frame. A key press: no spot, nothing sent.
  r = await run("search the example page for herons", { action: "type", element: "e2", text: "herons" });
  t("before typing into a field, the field's frame is sent", r.avoids.some((x) => JSON.stringify(x.frames) === "[[10,20,80,20]]"), JSON.stringify(r.avoids));
  t("  the typed words are never in it", !JSON.stringify(r.avoids).includes("herons"));
  r = await run("press escape on the example page", { action: "key", text: "escape" });
  t("a key press (no spot on screen) sends no pill_avoid at all", r.avoids.length === 0, JSON.stringify(r.avoids));
  // A click at a picture's spot: the point (screen points).
  r = await run("click the example spot", { action: "left_click", point: [300, 200], label: "Open" });
  t("a click at a spot sends that spot", r.avoids.some((x) => JSON.stringify(x.frames) === "[[300,200]]"), JSON.stringify(r.avoids));
  // A drag: the whole way it goes, so the button isn't where it starts either.
  r = await run("drag the example slider", { action: "left_click_drag", start_point: [100, 400], point: [500, 420] });
  const way = r.avoids.find((x) => x.frames?.length)?.frames ?? [];
  t("a drag sends the whole way it goes, its start included", way.some((f) => f.length === 4 && f[0] <= 100 && f[1] <= 400 && f[0] + f[2] >= 500 && f[1] + f[3] >= 420), JSON.stringify(r.avoids));

  // Resized by hand: prefs and the Settings slider follow; nothing is sent back to the helper.
  const n = (globalThis.__settings ?? []).length;
  emit("pill_resized", { scale: 1.6 }); await sleep(100);
  t("a resize by hand sets the button's size setting", P.pillScale === 1.6, String(P.pillScale));
  t("  and the Settings slider shows it", el("pillscale").value === "160" && el("pillscalev").textContent === "160%", `${el("pillscale").value} ${el("pillscalev").textContent}`);
  t("  without sending the size back to the helper (no echo)", (globalThis.__settings ?? []).slice(n).every((s) => s.pill_scale == null), JSON.stringify((globalThis.__settings ?? []).slice(n)));
  emit("pill_resized", { scale: 9 }); await sleep(100);
  t("  kept within the slider's range", P.pillScale === 2.5, String(P.pillScale));
  const saved = [...(globalThis.__files ?? new Map())].filter(([k]) => /prefs\.json$/.test(k)).map(([, v]) => JSON.parse(v)).pop();
  t("  and saved", saved?.pillScale === 2.5, String(saved?.pillScale));
};

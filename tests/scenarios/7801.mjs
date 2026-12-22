// What Tact is doing, in words, on the button and beside the ring: "Planning…" (its own state), then
// "Clicking Save", "Typing in Search". Never the typed words, a field's value, or a key-like label.
export default async ({ a, t, sleep, J, E, filler, acts }) => {
  await sleep(300);
  const KEYLIKE = "sk-test" + "A1b2C3d4E5f6G7h8J9k0"; // a made-up key, as a control's label
  globalThis.__obsHook = (o) => ({ ...o, elements: [E("e1", "Button", "Save"), { ...E("e2", "TextField", "Search"), value: "old-value-QX19" }, E("e3", "Button", KEYLIKE), ...filler] });
  const run = async (task, ...steps) => {
    globalThis.__sampleTexts = [J({ thought: "do it", risk: "none" }, ...steps.map((s) => ({ do: s })), { end: true, done: true, say: "Done." })];
    globalThis.__pills = []; globalThis.__highlights = []; acts.length = 0;
    await a.run(task); await sleep(150);
    return { pills: globalThis.__pills, rings: globalThis.__highlights, texts: globalThis.__pills.filter((p) => p.state === "working" || p.state === "planning").map((p) => p.text) };
  };
  let r = await run("press the example save button", { action: "left_click", element: "e1" });
  const plan = r.pills.findIndex((p) => p.state === "planning" && p.text === "Planning…"), click = r.pills.findIndex((p) => p.state === "working" && p.text === "Clicking Save");
  t("while the model plans, the button says so in its own state: planning, \"Planning…\"", plan >= 0, JSON.stringify(r.texts));
  t("  then the step in words: \"Clicking Save\" (working)", click > plan, JSON.stringify(r.texts));
  t("the ring on the target carries the same words, though this window is no overlay", r.rings.some((h) => h.label === "Clicking Save" && JSON.stringify(h.frame) === "[10,10,80,20]" && h.ms >= 1000), JSON.stringify(r.rings));
  r = await run("search the example page for herons", { action: "type", element: "e2", text: "blue-heron-TYPED-5531" });
  t("typing into a field: \"Typing in Search\", the field's name", r.texts.includes("Typing in Search") && r.rings.some((h) => h.label === "Typing in Search"), JSON.stringify(r.texts));
  const all = JSON.stringify([r.pills, r.rings]);
  t("  never what is typed, nor what the field held", !/TYPED-5531|QX19/.test(all) && acts.some((x) => x.actions[0].text === "blue-heron-TYPED-5531"), all.match(/TYPED|QX19/)?.[0] ?? "");
  r = await run("press the odd example button", { action: "left_click", element: "e3" });
  t("a control named like a key: its name is masked", r.texts.some((x) => /^Clicking \[hidden key\]/.test(x)) && !JSON.stringify([r.pills, r.rings]).includes(KEYLIKE), JSON.stringify(r.texts));
  r = await run("reopen the closed example tab", { action: "key", text: "cmd+shift+t" });
  t("a key: \"Pressing ⌘⇧t\"", r.texts.includes("Pressing ⌘⇧t"), JSON.stringify(r.texts));
  r = await run("open the example page", { action: "open_url", url: "https://www.example.com/account/reset?token=abc123" });
  t("an address: only its site (\"Opening example.com\"), never its path or query", r.texts.includes("Opening example.com") && !JSON.stringify(r.pills).includes("abc123"), JSON.stringify(r.texts));
};

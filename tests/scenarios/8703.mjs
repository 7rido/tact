// The same words typed again in one task go one letter at a time (the helper's one_by_one): the first
// go may have been dropped by an app that takes typing only that way. Other typing is left as it is.
// Made-up app and texts.
export default async ({ a, t, J, E, filler, acts, sleep }) => {
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Example Notes", pid: 41, bundle_id: "test.example.notes" }, window: { title: "Example Notes", frame: [0, 0, 1000, 700] },
    elements: [E("e1", "TextField", "Title"), E("e2", "TextArea", "Body"), ...filler] });
  const type = (text, element) => ({ do: { action: "type", text, element } });
  globalThis.__sampleTexts = [J({ thought: "write the example note", risk: "none" }, type("Example title", "e1"), type("Some example words", "e2"),
    type("Example title", "e1"), { end: true, done: true, say: "Written." })];
  acts.length = 0;
  await a.run("write the example note");
  while (a.running) await sleep(30);
  const typed = acts.map((x) => x.actions?.[0]).filter((x) => x?.action === "type");
  t("three typing steps reached the helper", typed.length === 3, JSON.stringify(typed));
  t("  the first go of each text is typed as usual", typed.length === 3 && !typed[0].one_by_one && !typed[1].one_by_one, JSON.stringify(typed.slice(0, 2)));
  t("  the same text again goes one letter at a time", typed[2]?.one_by_one === true && typed[2]?.text === "Example title", JSON.stringify(typed[2]));
  globalThis.__sampleTexts = [J({ thought: "write the title", risk: "none" }, type("Example title", "e1"), { end: true, done: true, say: "Written." })];
  acts.length = 0;
  await a.run("write the example title");
  while (a.running) await sleep(30);
  const next = acts.map((x) => x.actions?.[0]).find((x) => x?.action === "type");
  t("a new task starts afresh: its first go is typed as usual", next && !next.one_by_one, JSON.stringify(next));
};

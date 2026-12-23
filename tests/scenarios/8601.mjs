// Menus that name the user's own people, profiles or addresses never reach the planner: not when the helper
// sends them, and not from a list an older helper learned before it knew to skip them. All names made up.
export default async ({ a, t, sleep, J, E, filler, prompts }) => {
  await sleep(300);
  const HOME = "/Users/test", file = (b) => `${HOME}/.antdrive/menus/${b}.json`;
  const ITEMS = [["File", "New Window"], ["File", "Export as PDF…"], ["Profiles", "Example Person"], ["Profiles", "Work Example"],
    ["Mailbox", "Move to", "Example Inbox"], ["File", "Share with", "ada@example.test"], ["Edit", "Find…"], ["People", "Example Friend"]];
  globalThis.__menusHook = () => ({ app: "Example Browser", bundle_id: "com.example.browser", version: "9.0 9", items: ITEMS.map((path) => ({ path, enabled: true })) });
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Example Browser", bundle_id: "com.example.browser", pid: 9 }, elements: [E("e1", "Button", "Toolbar"), ...filler] });
  const DONE = J({ thought: "nothing to do", risk: "none" }, { end: true, done: true, say: "Done." });
  const plan0 = async (task) => { globalThis.__sampleTexts = [DONE, DONE]; const p0 = prompts.length; await a.run(task); await sleep(250); return prompts.slice(p0).find((p) => !/A Mac agent says/.test(p)) ?? ""; };
  const PERSONAL = /Example Person|Work Example|Example Inbox|ada@example\.test|Example Friend/;
  // A list an older helper learned, profiles and all, with the same app version: not used, read again.
  globalThis.__files ??= new Map();
  globalThis.__files.set(file("com.example.browser"), JSON.stringify({ helper: "0.17.1-swift", app: "Example Browser", version: "9.0 9", items: ITEMS, savedAt: Date.now() - 864e5 }));
  await plan0("look at the example page"); // (the menus are read in the background on the first task)
  await sleep(300);
  const saved = JSON.parse(globalThis.__files?.get(file("com.example.browser")) ?? "null");
  t("a list from an older helper isn't used: read again (no known_version sent)", (globalThis.__menusCalls ?? []).some((c) => !c.known_version), JSON.stringify(globalThis.__menusCalls));
  t("menus naming people, profiles, mailboxes or addresses aren't kept", saved && saved.items.length > 0 && !PERSONAL.test(JSON.stringify(saved.items)), JSON.stringify(saved?.items));
  t("  and the list records the helper that read it", saved?.helper && saved.helper.length > 0, JSON.stringify(saved?.helper));
  let p = await plan0("export the example page as a PDF");
  t("the planner sees the ordinary menus and no personal ones", /Export as PDF/.test(p) && !PERSONAL.test(p), (p.match(/Menus[^\n]*\n[^\n]*/) ?? [""])[0].slice(0, 200));
};

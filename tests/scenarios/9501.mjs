// Apps known in advance (1/3): the helper's index of installed apps (apps_index: read from Info.plist
// files, no app launched) lets Tact open an app by a nickname or a slip of a letter with no model, name the
// apps that open a file type, and tell the planner about installed apps only when a request names an app or
// a file type. The index is made up (APPS_INDEX in run_smoke.sh's setup).
export default async ({ a, t, sleep, J, E, filler, acts, prompts }) => {
  await sleep(300);
  const D = globalThis.__done;
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Example Editor", bundle_id: "com.example.editor", pid: 51 }, window: { title: "Example Editor", frame: [0, 0, 900, 700] }, elements: [E("e1", "Button", "Refresh"), ...filler] });
  const real = () => prompts.filter((p) => !/A Mac agent says/.test(p));
  const DONE = J({ thought: "nothing more", risk: "none" }, { end: true, done: true, say: "Done." });
  const run = async (task, plans = []) => {
    acts.length = 0; globalThis.__sampleTexts = [...plans, DONE, DONE];
    const p0 = real().length;
    await a.run(task); await sleep(120);
    return { plans: real().length - p0, prompt: real()[p0] ?? "", opened: acts.map((x) => x.actions?.[0]).filter((x) => x?.action === "open_app").map((x) => x.name), say: a.lastSay };
  };
  const brief = (r) => JSON.stringify({ plans: r.plans, opened: r.opened, say: r.say });

  t("the index of installed apps is asked for at start, in the background", (globalThis.__appsIndexCalls ?? 0) >= 1, `${globalThis.__appsIndexCalls ?? 0} call(s)`);
  let r = await run("open vs code");
  t("a nickname opens the installed app with no model (\"vs code\" -> Visual Studio Code)", r.plans === 0 && r.opened.join() === "Visual Studio Code", brief(r));
  r = await run("open code");
  t("  so does another name in its Info.plist (\"code\")", r.plans === 0 && r.opened.join() === "Visual Studio Code", brief(r));
  r = await run("Okay, open calender.");
  t("one slip of a letter finds the app (\"calender\" -> Calendar)", r.plans === 0 && r.opened.join() === "Calendar", brief(r));
  r = await run("open chorme");
  t("  a swapped pair too (\"chorme\" -> Google Chrome)", r.plans === 0 && r.opened.join() === "Google Chrome", brief(r));
  r = await run("open system preferences");
  t("  and System Settings by its old name", r.plans === 0 && r.opened.join() === "System Settings", brief(r));
  r = await run("open exam", [J({ thought: "which one?", risk: "none" }, { end: true, done: true, say: "Which app do you mean?" })]);
  t("two apps that fit as well as each other: nothing is guessed, the planner asks", r.plans >= 1 && r.opened.length === 0, brief(r));
  r = await run("open zorblax", [J({ thought: "no such app", risk: "none" }, { end: true, done: true, say: "There's no app called that here." })]);
  t("  nor is a name that fits no app", r.plans >= 1 && r.opened.length === 0, brief(r));

  globalThis.__confirms = []; acts.length = 0;
  const no = setInterval(() => globalThis.__emit?.("pill_click", { button: "no" }), 120);
  await a.run("open gmail"); clearInterval(no); await sleep(100);
  const gm = { opened: acts.map((x) => x.actions?.[0]).filter((x) => x?.action === "open_app").map((x) => x.name), asked: globalThis.__confirms.map((c) => c.confirm) };
  t("\"open gmail\" is the site (asked about, as before), never one slip from the Mail app", !gm.opened.length && gm.asked.some((q) => /mail\.google\.com/.test(q)), JSON.stringify(gm));
  const g = D.resolveApp?.("gmail"), m = D.resolveApp?.("mail");
  t("a site's name is never taken for a slip of an app's (\"gmail\" is the site, not Mail, here or in a plan)", g === null && m === "Mail", `gmail -> ${g}, mail -> ${m}`);

  // A plan that names an app another way: the installed app's own name is what is opened.
  r = await run("start the code editor and make a new file", [J({ thought: "open it", risk: "none" }, { do: { action: "open_app", name: "VS Code" } }, { end: true, done: true, say: "Opened it." })]);
  t("a planned open_app by a nickname opens the installed app by its own name", r.opened.join() === "Visual Studio Code", brief(r));

  // File types.
  const pdf = D.appsForType?.("pdf") ?? [];
  t("the apps that open a file type, best first (the one that owns .pdf before one that only lists it)", pdf[0] === "Preview" && pdf.includes("Example Reader") && !pdf.includes("Example Sketch"), JSON.stringify(pdf));
  r = await run("open the example report.pdf with the right app", [DONE]);
  const line = r.prompt.split("\n").find((l) => l.startsWith("Apps on this Mac that open .pdf")) ?? "";
  t("a request naming a file type gets one line about the apps that open it", /best first: Preview, .*Example Reader/.test(line) && /"with":"<app>"/.test(line), line || r.prompt.slice(-600));
  r = await run("compare the menus of visual studio code and example reader", [DONE]);
  const inst = r.prompt.split("\n").filter((l) => l.startsWith("Installed: "));
  t("a request naming installed apps gets a short line for each", inst.length === 2 && inst.some((l) => /Visual Studio Code \(com\.microsoft\.VSCode, version 1\.99\.0, developer-tools, opens \.js \.ts/.test(l)), inst.join(" | "));
  r = await run("scroll to the bottom of this page and summarise it", [DONE]);
  t("a request naming no app and no file type gets nothing about installed apps", !/Apps on this Mac|^Installed: /m.test(r.prompt), r.prompt.split("\n").filter((l) => /Apps on|Installed/.test(l)).join(" | "));
  r = await run("which apps do I have for drawing", [DONE]);
  t("asked which apps there are, the planner gets the list (once, in that prompt)", /^Apps on this Mac \(\d+\): .*Example Sketch/m.test(r.prompt), r.prompt.split("\n").filter((l) => /Apps on/.test(l)).join(" | ").slice(0, 300));
  globalThis.__obsHook = null;
};

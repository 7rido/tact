// Security and permission buttons ask first: "Always Allow", Uninstall, Log Out ... Short names
// only, whole words only ("Allowance" is not "Allow"), and the everyday words (Allow, Reset ...) only
// on a button. Never the review countdown. Made-up labels.
// One planned step (or a few), answering No to any question: what was asked, whether the last step
// reached the helper, and any refusal.
const gate = ({ a, J, acts, sleep, emit }) => async (task, step, { risk = "none" } = {}) => {
  const steps = Array.isArray(step) ? step : [step];
  globalThis.__sampleTexts = [J({ thought: task, risk }, ...steps.map((d) => ({ do: d })), { end: true, done: true, say: "Done." })];
  globalThis.__confirms = []; acts.length = 0;
  const n0 = (globalThis.__appended ?? []).length;
  const timer = setInterval(() => emit("pill_click", { button: "no" }), 400);
  try { await a.run(task); while (a.running) await sleep(30); } finally { clearInterval(timer); }
  const last = JSON.stringify(steps[steps.length - 1]);
  const refused = (globalThis.__appended ?? []).slice(n0).filter((l) => /"refused"/.test(l)).map((l) => JSON.parse(l).refused);
  return { asked: globalThis.__confirms.map((c) => c.confirm), countdown: globalThis.__confirms.some((c) => c.countdown),
    did: acts.some((x) => JSON.stringify(x.actions?.[0]) === last), refused };
};
const show = (r) => JSON.stringify({ asked: r.asked, did: r.did, refused: r.refused.map((x) => x.slice(0, 60)) });
export default async (ctx) => {
  const { t, E, filler } = ctx, run = gate(ctx);
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Example App", pid: 51, bundle_id: "test.example.app" }, window: { title: "Example", frame: [0, 0, 1000, 700] },
    elements: [E("e1", "Button", "Always Allow"), E("e2", "Button", "Next"), E("e3", "Row", "Allowance report"), E("e4", "Button", "Allow"),
      E("e5", "Row", "Allow"), E("e6", "Button", "Uninstall"), E("e7", "Row", "How to reset the example widget when it stops responding to taps"),
      E("e8", "MenuBarItem", "Format"), E("e9", "MenuItem", "Log Out Example User…"), ...filler] });
  const prefs = globalThis.__done.prefs, review0 = prefs.review;
  prefs.review = "countdown";
  const click = (id) => run("click " + id, { action: "left_click", element: id }, { risk: "other" });
  let r = await click("e1");
  t("an \"Always Allow\" button asks first, with no countdown", r.asked.length === 1 && /Always Allow/.test(r.asked[0]) && !r.countdown && !r.did, show(r));
  prefs.review = review0;
  r = await run("next", { action: "left_click", element: "e2" });
  t("  \"Next\" doesn't ask", r.asked.length === 0 && r.did, show(r));
  r = await run("open the report", { action: "left_click", element: "e3" });
  t("  an \"Allowance report\" row doesn't ask", r.asked.length === 0 && r.did, show(r));
  r = await run("allow", { action: "left_click", element: "e4" });
  t("  an \"Allow\" button asks", r.asked.length === 1 && !r.did, show(r));
  r = await run("pick allow", { action: "left_click", element: "e5" });
  t("  a row that says \"Allow\" doesn't", r.asked.length === 0 && r.did, show(r));
  r = await run("remove it", { action: "left_click", element: "e6" });
  t("  \"Uninstall\" asks", r.asked.length === 1 && !r.did, show(r));
  r = await run("read the help row", { action: "left_click", element: "e7" });
  t("  a long row title that mentions reset doesn't", r.asked.length === 0 && r.did, show(r));
  r = await run("open the format menu", { action: "left_click", element: "e8" });
  t("  the Format menu doesn't", r.asked.length === 0 && r.did, show(r));
  r = await run("log out", { action: "left_click", element: "e9" });
  t("  \"Log Out …\" in a menu asks", r.asked.length === 1 && !r.did, show(r));
  globalThis.__obsHook = null;
};

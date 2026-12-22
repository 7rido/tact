// System Settings: a click on a switch, checkbox or pop-up changes a setting of the Mac, so it asks
// first; the same switch in another app doesn't, unless the plan is marked "account". Made-up labels.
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
  let app = { name: "System Settings", pid: 61, bundle_id: "com.apple.systempreferences" };
  globalThis.__obsHook = (o) => ({ ...o, app, window: { title: "Example Setting", frame: [0, 0, 900, 650] },
    elements: [{ ...E("e1", "CheckBox", "Example sharing"), value: "unchecked" }, E("e2", "Switch", "Example lock"), E("e3", "PopUpButton", "Example delay"), E("e4", "Button", "Done"), ...filler] });
  let r = await run("turn on example sharing", { action: "left_click", element: "e1" });
  t("a System Settings switch (a CheckBox) asks first", r.asked.length === 1 && /^account \(switch "Example sharing"\)/.test(r.asked[0]) && !r.did, show(r));
  r = await run("turn off example lock", { action: "left_click", element: "e2" });
  t("  so does one with the Switch role", r.asked.length === 1 && /Example lock/.test(r.asked[0]) && !r.did, show(r));
  r = await run("change the delay", { action: "left_click", element: "e3" });
  t("  and a pop-up", r.asked.length === 1 && !r.did, show(r));
  r = await run("done", { action: "left_click", element: "e4" });
  t("  a plain Done button doesn't", r.asked.length === 0 && r.did, show(r));
  app = { name: "Settings", pid: 62, bundle_id: "systemsettings.exe" };
  r = await run("turn on example sharing", { action: "left_click", element: "e1" });
  t("Windows Settings counts too", r.asked.length === 1 && !r.did, show(r));
  app = { name: "Example App", pid: 63, bundle_id: "test.example.app" };
  r = await run("change the example option", { action: "left_click", element: "e1" });
  t("a checkbox in another app doesn't ask", r.asked.length === 0 && r.did, show(r));
  r = await run("set up the example account option", { action: "left_click", element: "e1" }, { risk: "account" });
  t("  unless the plan is marked account", r.asked.length === 1 && !r.did, show(r));
  globalThis.__obsHook = null;
};

// A typed line break is a Return. {"action":"type","text":"see you\n"} in a message field sends, so
// it asks first like key Return does there; the same text with no line break just types. In a plan
// marked risky, a typed line break asks as Return would, and so it does in any browser page outside
// the address bar. Made-up apps and texts.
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
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Example Chat", pid: 31, bundle_id: "test.example.chat" }, window: { title: "Example Chat", frame: [0, 0, 1000, 700] },
    elements: [E("e1", "TextField", "Message"), E("e2", "TextField", "Search"), ...filler] });
  let r = await run("say hi", { action: "type", text: "hi\n", element: "e1" });
  t("type \"hi\\n\" into a field labelled Message asks first (send)", r.asked.length === 1 && /send/.test(r.asked[0]) && !r.did, show(r));
  r = await run("type hi", { action: "type", text: "hi", element: "e1" });
  t("  type \"hi\" with no line break doesn't ask", r.asked.length === 0 && r.did, show(r));
  r = await run("look up hi", { action: "type", text: "hi\n", element: "e2" });
  t("  a line break in a search field of a plan with no risk doesn't ask", r.asked.length === 0 && r.did, show(r));
  r = await run("submit the form", { action: "type", text: "Sam Example\n", element: "e2" }, { risk: "submit" });
  t("in a plan marked submit, a typed line break asks as Return would", r.asked.length === 1 && /^submit \(Return\)/.test(r.asked[0]) && !r.did, show(r));
  // In a browser a typed line break sends a web chat or submits a form, whatever the field is called;
  // the address bar (just focused with cmd+l, or named so) only loads a page.
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Safari", pid: 32, bundle_id: "com.apple.Safari" }, window: { title: "Example Help - Example Site", frame: [0, 0, 1000, 700] },
    elements: [E("e1", "TextField", "Ask a question"), E("e2", "TextField", "Search or enter website name"), ...filler] });
  r = await run("ask the example site", { action: "type", text: "where is my parcel\n", element: "e1" });
  t("browser: a typed line break in any page field asks first", r.asked.length === 1 && /^submit \(Return typed into a page in Safari\)/.test(r.asked[0]) && !r.did, show(r));
  r = await run("go to the example page", { action: "type", text: "example.com\n", element: "e2" });
  t("  the address bar doesn't ask (by its name)", r.asked.length === 0 && r.did, show(r));
  r = await run("open the example page", [{ action: "key", text: "cmd+l" }, { action: "type", text: "example.org\n" }]);
  t("  nor right after cmd+l", r.asked.length === 0 && r.did, show(r));
  r = await run("write the question", { action: "type", text: "where is my parcel", element: "e1" });
  t("  and typing with no line break doesn't", r.asked.length === 0 && r.did, show(r));
  globalThis.__obsHook = null;
};

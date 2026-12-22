// Signing up or agreeing to terms asks first, whether the plan names the button or clicks its spot; long
// email rows that merely start with such words, and Reply in a mail app, don't. Made-up labels only.
export default async ({ a, t, sleep, J, E, filler, acts }) => {
  await sleep(300);
  const click = async (label, role = "Button", how = "element", app = "Safari") => {
    globalThis.__obsHook = (o) => ({ ...o, app: { ...o.app, name: app }, elements: [E("e1", role, label), ...filler] });
    const step = how === "element" ? { action: "left_click", element: "e1" } : { action: "left_click", point: [50, 20], label: "Next" };
    globalThis.__sampleTexts = [J({ thought: "click it", risk: "none" }, { do: step }, { end: true, done: true, say: "Clicked." })];
    globalThis.__confirms = []; acts.length = 0;
    const no = setTimeout(() => __emit("pill_click", { button: "no" }), 900);
    await a.run(`click ${label.toLowerCase()} on the example page`); clearTimeout(no); await sleep(150);
    return { asked: globalThis.__confirms.map((c) => c.confirm), clicked: acts.length };
  };
  for (const [label, role] of [["Create account", "Button"], ["Register", "Button"], ["Sign up", "Link"], ["Join", "Button"], ["I agree", "CheckBox"], ["Accept", "Button"], ["Get started", "Button"], ["Agree and continue", "Button"]]) {
    const r = await click(label, role);
    t(`a click on "${label}" asks first`, r.asked.length === 1 && r.clicked === 0, JSON.stringify(r));
  }
  let r = await click("Create account", "Button", "point");
  t('  and on its spot too, though the plan called it "Next"', r.asked.length === 1 && r.clicked === 0, JSON.stringify(r));
  r = await click("Join us for lunch on Friday at the example cafe", "Row", "element", "Mail");
  t("an email row that starts with \"Join us\" doesn't ask", r.asked.length === 0 && r.clicked === 1, JSON.stringify(r));
  r = await click("Reply", "Button", "element", "Mail");
  t("Reply in a mail app doesn't ask", r.asked.length === 0 && r.clicked === 1, JSON.stringify(r));
  r = await click("Continue", "Button");
  t("a plain Continue doesn't ask", r.asked.length === 0 && r.clicked === 1, JSON.stringify(r));
};

// A click at a spot asks first when what is really there is risky ("Send"), whatever name the plan gave it.
export default async ({ a, t, sleep, J, E, filler, acts }) => {
  await sleep(300);
  const click = async (label, at, how = "point") => {
    globalThis.__obsHook = (o) => ({ ...o, elements: [E("e1", "Button", label), ...filler] });
    globalThis.__sampleTexts = [J({ thought: "click it", risk: "none" }, { do: { action: "left_click", [how]: at, label: "Open" } }, { end: true, done: true, say: "Clicked." })];
    globalThis.__confirms = []; acts.length = 0;
    const no = setTimeout(() => __emit("pill_click", { button: "no" }), 900);
    await a.run(`click the example ${label.toLowerCase()} spot`); clearTimeout(no); await sleep(150);
    return { asked: globalThis.__confirms.map((c) => c.confirm), clicked: acts.length };
  };
  let r = await click("Send", [50, 20]);
  t("a click at a spot on a Send button asks first, though the plan called it Open", r.asked.some((q) => /Send/.test(q)) && r.clicked === 0, JSON.stringify(r));
  r = await click("Send", [25, 10], "coordinate"); // picture pixels: the stand-in screen maps 2 points to a pixel, so this is (50, 20)
  t("  the same from a picture's coordinate", r.asked.some((q) => /Send/.test(q)) && r.clicked === 0, JSON.stringify(r));
  r = await click("Open", [50, 20]);
  t("a click at a spot on an Open button doesn't ask", r.asked.length === 0 && r.clicked === 1, JSON.stringify(r));
  r = await click("Send", [900, 700]);
  t("a click at a spot over nothing listed behaves as before (no ask)", r.asked.length === 0, JSON.stringify(r));
};

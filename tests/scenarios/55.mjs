// A busy model (overloaded, rate-limited) or one that goes silent is tried again, twice at most, but
// only before any plan line has come out; a usage limit or a refused key is not tried again.
export default async ({ a, t, sleep, J, acts, prompts }) => {
  await sleep(200);
  const plans = () => prompts.filter((p) => !/A Mac agent says/.test(p)).length;
  const click = J({ thought: "one click", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Clicked the example button." });
  let p0 = plans(), a0 = acts.length;
  globalThis.__sampleTexts = [new Error("529 overloaded_error: the model is overloaded"), click];
  await a.run("press the example button");
  t("busy once: tried again, and the step ran", plans() === p0 + 2 && acts.length === a0 + 1 && !/^Something went wrong/.test(a.lastSay ?? ""), `${plans() - p0} call(s), ${acts.length - a0} action(s), ${a.lastSay}`);
  p0 = plans();
  globalThis.__sampleTexts = [new Error("Claude usage limit reached — try again after it resets"), click];
  await a.run("press the example button again");
  t("a usage limit is not tried again", plans() === p0 + 1 && /usage limit/.test(a.lastSay ?? ""), `${plans() - p0} call(s), ${a.lastSay}`);
  p0 = plans();
  globalThis.__sampleTexts = [new Error("429 too many requests"), new Error("503 the provider had a problem"), new Error("529 overloaded")];
  await a.run("press the example button a third time");
  t("busy three times: gives up after two retries, and says the model is busy", plans() === p0 + 3 && /model is busy or not answering/.test(a.lastSay ?? ""), `${plans() - p0} call(s), ${a.lastSay}`);
  __done.setStall?.(400, 300);
  p0 = plans(); const a1 = acts.length;
  globalThis.__sampleTexts = [{ hang: true }, click];
  await a.run("press the example button after a silence");
  t("a reply that goes silent is cut off and tried again", plans() === p0 + 2 && acts.length === a1 + 1, `${plans() - p0} call(s), ${acts.length - a1} action(s), ${a.lastSay}`);
  __done.setStall?.(30000, 15000);
};

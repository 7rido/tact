export default async ({ a, t, sleep, J, E, filler, acts, prompts }) => {
  // Secrets on screen are masked in what the model is sent (maskSecrets): a key in a field, a token in a
  // label, the window title and words read off the pixels, a card number in the page text. The model
  // gets placeholders and the ordinary text around them; the page itself still works with the real
  // text (a check on the real card number passes locally). All values are made up, built from pieces.
  const rnd = "aB3dE5gH7jK9mN1pQ2rS4tU6vW8xY0zA";
  const key = "sk-ant-" + "x".repeat(40), gh = "ghp_" + rnd + "abcd", aws = "AKIA" + "ABCDEFGH23456789";
  const jwt = ["eyJ" + "hbGciOiJIUzI1NiJ9", "eyJ" + "zdWIiOiIxMjM0NSJ9", "c2lnbmF0dXJlLXZhbHVlLWhlcmU"].join(".");
  const card = ["4242", "4242", "4242", "4242"].join(" "), amex = ["3782", "822463", "10005"].join(" ");
  const secrets = [key, gh, aws, jwt, card, card.replace(/ /g, ""), amex, "x".repeat(40), rnd];
  globalThis.__obsHook = (o) => ({ ...o, window: { title: "Keys · " + aws, frame: [0, 0, 1200, 800] },
    elements: [E("e1", "Button", "Show card"), E("e2", "Button", "Copy key"), { ...E("e3", "TextField", "API key"), value: key }, E("e4", "Button", "Revoke " + gh), ...filler],
    texts: ["Card on file: " + card, "Backup card " + amex, "Order 1234 5678 9012 3456", "Call +1 415 555 0100"],
    seen: [{ id: "s1", text: "Bearer " + jwt, frame: [40, 400, 300, 20] }] });
  await sleep(300);
  const p0 = prompts.length, a0 = acts.length;
  globalThis.__stepWorked = '{"worked": true, "why": "stand-in: it worked"}';
  globalThis.__sampleTexts = [J({ thought: "show it, then copy", risk: "none" }, { do: { action: "left_click", element: "e1" }, check: card },
    { do: { action: "left_click", element: "e2" }, check: "Copied to the clipboard" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Copied the key." })];
  await a.run("copy my example key"); await sleep(400); while (a.running) await sleep(50); await sleep(300);
  const sentNow = prompts.slice(p0), plan = sentNow.find((p) => !/A Mac agent says/.test(p)) ?? "";
  const verify = sentNow.find((p) => /A Mac agent says it finished/.test(p)), worked = sentNow.find((p) => /A Mac agent says it did one step/.test(p));
  const leaks = secrets.filter((x) => sentNow.some((p) => p.includes(x)));
  t("no made-up secret is in any prompt sent", sentNow.length >= 2 && leaks.length === 0, `${sentNow.length} prompt(s); leaked: ${leaks.map((x) => x.slice(0, 8) + "…").join(", ") || "none"}`);
  t("  the plan's prompt has the placeholders", ["[hidden key]", "[hidden token]", "[hidden card number]"].every((x) => plan.includes(x)) && /Window: Keys · \[hidden key\]/.test(plan) && /"API key" =\"?\[hidden key\]/.test(plan.replace(/\\"/g, "")) , plan.match(/e3 [^\n]*/)?.[0]);
  t("  and the ordinary text around them", ["Card on file: [hidden card number]", "Backup card [hidden card number]", "Order 1234 5678 9012 3456", "Call +1 415 555 0100", '"Show card"', '"Revoke [hidden key]"', "Bearer [hidden token]"].every((x) => plan.includes(x)));
  t("  and tells the model what the placeholders mean", /shown to you as \[hidden \.\.\.\]/.test(plan));
  t("the step check (stepWorked) prompt was sent, masked", !!worked && worked.includes("[hidden key]") && worked.includes("Order 1234 5678 9012 3456"), worked ? "" : "no stepWorked prompt");
  t("the done check (verifyDone) prompt was sent, masked", !!verify && verify.includes("[hidden card number]") && verify.includes("[hidden key]"), verify ? "" : "no verifyDone prompt");
  const steps = acts.slice(a0).flatMap((x) => x.actions ?? []).map((x) => x.element);
  t("the page still sees the real text: the check on the real card number passed, and its steps ran", JSON.stringify(steps) === JSON.stringify(["e1", "e2", "e1"]) && !(globalThis.__appended ?? []).some((l) => /expected "4242/.test(l)), JSON.stringify(steps));  // "What is this?" with the pointer on the button whose label holds a token: the pointer line is masked too.
  globalThis.__pointer = { x: 25, y: 26 }; // (50, 52) in screen points: on e4
  globalThis.__sampleTexts = [J({ thought: "say what it is", risk: "none" }, { end: true, done: true, say: "A button to revoke a key." })];
  const p1 = prompts.length;
  await a.run("what is this?"); await sleep(100); while (a.running) await sleep(50);
  const line = (prompts.slice(p1).map((p) => p.match(/\n(When the task was given, the mouse pointer[^\n]*)/)?.[1]).find(Boolean)) ?? "";
  t("the line about what is under the pointer is masked too", /on e4 Button "Revoke \[hidden key\]"/.test(line) && !secrets.some((x) => prompts.slice(p1).some((p) => p.includes(x))), line.slice(0, 120));
  globalThis.__pointer = null;
};

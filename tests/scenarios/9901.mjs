// The Chrome connection (Chrome.swift) from the page's side, on a stand-in helper with a made-up
// sign-up form: off by default (nothing connects), on by "chrome connection on"; the planner gets
// the task tab's fields with [filled]/[empty] and refused marks, never a value, never another tab;
// web_fill goes to the helper and the log keeps lengths only; Create account and a terms box ask
// first; the connection closes when the task ends; no connection means macOS accessibility as before;
// a tab that moves to another site stops the task.
export default async ({ a, t, sleep, J, E, filler, prompts, emit }) => {
  await sleep(300);
  const calls = () => globalThis.__chromeCalls ?? [];
  const ops = () => calls().map((c) => c.op);
  // macOS accessibility's view of the page: the same fields, the email's text included.
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Google Chrome", pid: 9, bundle_id: "com.google.Chrome" }, window: { title: "Example sign-up", frame: [0, 0, 1200, 800] },
    elements: [E("e1", "AXTextField", "Full name"), E("e2", "AXTextField", "Email", { value: "old@example.com" }), E("e3", "AXButton", "Create account"), ...filler] });
  // The helper's answers for a made-up form (values as Chrome.swift gives them: never the text).
  let mode = "ok", filled = [], clicked = [];
  globalThis.__chromeHook = (x) => {
    if (x.op === "switch" || x.op === "disconnect" || x.op === "status") return {};
    if (x.op === "connect") return mode === "fail" ? { __error: "Chrome didn't connect (is remote debugging on?)" } : { connected: true, host: "signup.example.com" };
    if (x.op === "scan") return mode === "moved" ? { moved: true, host: "elsewhere.example.net" } : { host: "signup.example.com", texts: ["Join the Example Club"], elements: [
      { id: "c1_4", role: "TextField", label: "Full name", value: "[empty]" },
      { id: "c1_7", role: "TextField", label: "Email", value: "[filled]" },
      { id: "c1_10", role: "TextField", label: "Choose a secret", value: "[empty]", refused: "password field" },
      { id: "c1_15", role: "CheckBox", label: "I agree to the terms", value: "unchecked" },
      { id: "c1_16", role: "Button", label: "Create account" },
      { id: "c1_19", role: "TextField", label: "City", value: "[empty]", in_frame: true }] };
    if (x.op === "fill") { filled.push(x.fields); return { filled: x.fields.length, fields: x.fields.map((f) => ({ id: f.id, status: f.id === "c1_10" ? "refused: password field" : "ok" })) }; }
    if (x.op === "click") { clicked.push(x.id); return { clicked: x.id }; }
    return {};
  };
  const plan = (...steps) => J({ thought: "fill the form", risk: "none" }, ...steps.map((d) => ({ do: d })), { end: true, done: true, say: "Done." });
  const logged = () => (globalThis.__appended ?? []).join("\n");

  // 1. Off by default: a task in Chrome connects to nothing.
  globalThis.__sampleTexts = [plan({ action: "set_value", element: "e1", value: "Robin Example" })];
  await a.run("put Robin Example in the name box");
  t("switched off (the default): a task in Chrome never connects", !ops().includes("connect"), ops().join(","));

  // 2. Switched on by voice.
  await a.run("chrome connection on");
  t("\"chrome connection on\" switches it on in the helper", calls().some((c) => c.op === "switch" && c.on === true) && /Chrome connection on/.test(a.lastSay), a.lastSay);

  // 3. A task in Chrome: connects to the task's tab (by the window's title), the planner sees the fields.
  let n0 = prompts.length, l0 = (globalThis.__appended ?? []).length; filled = [];
  // (the task's own words are logged as said: that is the logging round's business, not this one's)
  const loggedSince = (i) => (globalThis.__appended ?? []).slice(i).filter((l) => !/^\{"t":\d+,"task"/.test(l)).join("\n");
  globalThis.__sampleTexts = [plan({ action: "web_fill", fields: [{ element: "c1_4", value: "Robin Example" }, { element: "c1_19", value: "Springfield" }] })];
  await a.run("fill in my name Robin Example and city Springfield on this sign-up form");
  const p = prompts.slice(n0).find((x) => /c1_4/.test(x)) ?? "";
  t("connects with the window's title, during the task", calls().some((c) => c.op === "connect" && c.title === "Example sign-up"), JSON.stringify(calls().filter((c) => c.op === "connect")));
  t("the planner gets the tab's fields with c ids, [filled]/[empty], and how to fill them", /c1_4 TextField "Full name" ="\[empty\]"/.test(p) && /c1_7 TextField "Email" ="\[filled\]"/.test(p) && /web_fill/.test(p), p.slice(0, 400));
  t("  the password field is marked REFUSED", /c1_10 TextField "Choose a secret".*REFUSED \(password field/.test(p));
  t("  a field in an embedded frame is there", /c1_19 TextField "City".*embedded frame/.test(p));
  t("  accessibility's copy of the email field, with its text, is left out", /c1_7/.test(p) && !p.includes("old@example.com") && !/e2 \w*TextField "Email"/.test(p));
  t("web_fill went to the helper as one fill", filled.length === 1 && filled[0].length === 2 && filled[0][0].id === "c1_4", JSON.stringify(filled));
  t("the log keeps the fields and their lengths, not the values", /"chrome":true/.test(loggedSince(l0)) && !loggedSince(l0).includes("Robin Example") && !loggedSince(l0).includes("Springfield") && /"chars":13/.test(loggedSince(l0)), loggedSince(l0).slice(0, 300));
  t("the connection is closed when the task ends", ops().lastIndexOf("disconnect") > ops().lastIndexOf("connect"), ops().join(","));

  // 4. A password field the model fills anyway: the helper refuses it, the step fails and says why.
  l0 = (globalThis.__appended ?? []).length;
  globalThis.__sampleTexts = [plan({ action: "web_fill", fields: [{ element: "c1_10", value: "made-up-pw" }] }), J({ thought: "stop", risk: "none" }, { end: true, done: true, say: "Please type your password yourself." })];
  await a.run("fill in the password made-up-pw");
  t("a password fill is refused by the helper, the step fails, and the value isn't logged", /refused: password field/.test(loggedSince(l0)) && !loggedSince(l0).includes("made-up-pw"), loggedSince(l0).slice(0, 300));

  // 5. Create account asks first, whatever risk the plan gave it; "no" leaves it unpressed.
  clicked = []; globalThis.__confirms = [];
  globalThis.__sampleTexts = [plan({ action: "left_click", element: "c1_16" })];
  let no = setTimeout(() => emit("pill_click", { button: "no" }), 900);
  await a.run("press create account"); clearTimeout(no); await sleep(150);
  t("Create account asks first, and \"no\" leaves it unpressed", globalThis.__confirms.some((c) => /account: click "Create account"/.test(c.confirm)) && !clicked.length, JSON.stringify(globalThis.__confirms));
  // A terms box in a fill: asked too.
  globalThis.__confirms = []; filled = [];
  globalThis.__sampleTexts = [plan({ action: "web_fill", fields: [{ element: "c1_4", value: "Robin Example" }, { element: "c1_15", value: "true" }] })];
  no = setTimeout(() => emit("pill_click", { button: "no" }), 900);
  await a.run("fill my name and tick the box"); clearTimeout(no); await sleep(150);
  t("ticking \"I agree to the terms\" asks first; \"no\" fills nothing", globalThis.__confirms.some((c) => /account: tick "I agree to the terms"/.test(c.confirm)) && !filled.length, JSON.stringify(globalThis.__confirms));

  // 6. No connection (remote debugging off, Allow not pressed): macOS accessibility, as before.
  mode = "fail"; n0 = prompts.length;
  globalThis.__sampleTexts = [plan({ action: "set_value", element: "e1", value: "Robin Example" })];
  await a.run("fill in the sign-up form for Robin Example");
  const p2 = prompts.slice(n0).find((x) => /Elements \(/.test(x) && !/A Mac agent says/.test(x)) ?? "";
  t("no connection: the task goes on with accessibility's elements", /e1 \w*TextField "Full name"/.test(p2) && !/c1_4/.test(p2) && /"not connected"/.test(logged()), p2.slice(-1500));

  // 7. The tab went to another site: the task stops and says so.
  mode = "moved";
  globalThis.__sampleTexts = [plan({ action: "left_click", element: "e3" })];
  await a.run("fill in the form");
  t("the tab moved to another site: the task stops and asks", /moved to another site \(elsewhere\.example\.net\)/.test(a.lastSay), a.lastSay);

  // 8. Private mode without Chrome among the allowed apps: no connection.
  mode = "ok"; const before = ops().filter((o) => o === "connect").length;
  __done.prefs.privateOn = true; __done.prefs.privateApps = [{ id: "com.apple.Notes", name: "Notes" }];
  globalThis.__sampleTexts = [plan({ action: "set_value", element: "e1", value: "x" })];
  await a.run("put x in the name box");
  t("private mode (Chrome not allowed): no connection", ops().filter((o) => o === "connect").length === before);
  __done.prefs.privateOn = false;

  // 9. Switched off again.
  await a.run("chrome connection off");
  const n1 = ops().filter((o) => o === "connect").length;
  globalThis.__sampleTexts = [plan({ action: "set_value", element: "e1", value: "x" })];
  await a.run("put x in the name box");
  t("\"chrome connection off\": off in the helper, and tasks don't connect", calls().some((c) => c.op === "switch" && c.on === false) && ops().filter((o) => o === "connect").length === n1);
};

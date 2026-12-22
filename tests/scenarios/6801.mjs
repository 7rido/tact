// Everyday keys run at once with no model call ("next tab", "copy", "zoom in" ...), and never ask.
// Sentences that only start the same way, and cut, paste, redo and a bare "forward", go to the planner.
export default async ({ a, t, sleep, J, E, filler, acts, prompts, emit }) => {
  await sleep(300);
  const plan = () => J({ thought: "the planner's turn", risk: "none" }, { end: true, done: true, say: "Done." });
  const keysOf = (from) => acts.slice(from).flatMap((x) => x.actions).filter((x) => x.action === "key").map((x) => x.text);
  const settle = async () => { while (a.running) await sleep(50); await sleep(150); };
  const app = (name) => { globalThis.__obsHook = (o) => ({ ...o, app: { name, pid: 3, bundle_id: `com.example.${name}` } }); };
  const run = async (task) => {
    globalThis.__sampleTexts = [plan(), plan(), plan()];
    const a0 = acts.length, p0 = prompts.length, c0 = (globalThis.__confirms ?? []).length;
    await a.run(task); await settle();
    return { keys: keysOf(a0), plans: prompts.length - p0, asked: (globalThis.__confirms ?? []).length - c0 };
  };
  const instant = async (task, want, where) => {
    const r = await run(task);
    t(`"${task}"${where ? ` in ${where}` : ""} presses ${want.join(", ")} at once, no model call, no ask`, JSON.stringify(r.keys) === JSON.stringify(want) && r.plans === 0 && r.asked === 0, JSON.stringify(r));
  };
  const planner = async (task, where) => {
    const r = await run(task);
    t(`"${task}"${where ? ` in ${where}` : ""} goes to the planner (no key pressed first)`, r.keys.length === 0 && r.plans > 0, JSON.stringify(r));
  };

  app("Safari");
  for (const [task, key] of [["Refresh.", "cmd+r"], ["reload the page", "cmd+r"], ["go forward", "cmd+]"], ["next tab", "ctrl+tab"],
    ["Previous tab.", "ctrl+shift+tab"], ["select all", "cmd+a"], ["Okay, select all.", "cmd+a"], ["Copy.", "cmd+c"], ["copy that", "cmd+c"],
    ["zoom in", "cmd+="], ["zoom out", "cmd+-"], ["reset zoom", "cmd+0"], ["minimize", "cmd+m"], ["press escape", "Escape"], ["Escape.", "Escape"]])
    await instant(task, [key]);
  await instant("zoom in, zoom in", ["cmd+=", "cmd+="]);
  // A "Select all" checkbox on screen is what "select all" means there; one that only has "all" in its name isn't.
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Safari", pid: 3, bundle_id: "com.example.Safari" }, elements: [E("e1", "CheckBox", "Select all"), ...filler] });
  let r = await run("select all"), clicks = acts.slice(-1)[0]?.actions?.[0];
  t('"select all" with a "Select all" checkbox on screen clicks it (as on main), no model call', r.keys.length === 0 && clicks?.action === "left_click" && clicks?.element === "e1" && r.plans === 0, JSON.stringify({ ...r, clicks }));
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Safari", pid: 3, bundle_id: "com.example.Safari" }, elements: [E("e1", "CheckBox", "Allow example cookies"), ...filler] });
  await instant("select all", ["cmd+a"], "a page with an \"Allow example cookies\" checkbox");
  // In a terminal none of these runs a command (only Return or a paste does): no ask either.
  app("Terminal");
  for (const [task, key] of [["copy", "cmd+c"], ["select all", "cmd+a"], ["minimize", "cmd+m"], ["escape", "Escape"]]) await instant(task, [key], "Terminal");
  // In Mail cmd+r replies and cmd+] isn't "forward a page": those two are for a browser only.
  app("Mail");
  await planner("reload", "Mail"); await planner("go forward", "Mail");
  app("Safari");
  for (const task of ["copy the example report to the Desktop", "Copy that and paste it in Notes.", "forward", "forward this to the example address",
    "paste", "paste it", "cut that", "redo", "new window", "reload the example app and wait", "select all the example files", "zoom in on the example map", "cancel the example order"])
    await planner(task);

  // By voice: an instant one goes at once; a pause inside it keeps it one command; a longer sentence that
  // starts with "copy that" waits for its end and is one task for the planner.
  const started = () => (globalThis.__started ?? []).length, last = () => (globalThis.__started ?? []).slice(-1)[0] ?? "";
  emit("stt_utterance", { text: "Hey Tact" }); await sleep(200);
  let a0 = acts.length, p0 = prompts.length; const t0 = Date.now();
  emit("stt_utterance", { text: "Next tab." });
  while (acts.length === a0 && Date.now() - t0 < 3000) await sleep(20);
  const ms = Date.now() - t0; await settle();
  t("said: 'Next tab.' goes in well under a second, no model call", JSON.stringify(keysOf(a0)) === '["ctrl+tab"]' && ms < 700 && prompts.length === p0, `${ms} ms, ${JSON.stringify(keysOf(a0))}`);
  a0 = acts.length; p0 = prompts.length; let n0 = started();
  emit("stt_utterance", { text: "zoom" }); await sleep(600);
  t("  'zoom' and a pause: nothing yet", acts.length === a0 && started() === n0);
  emit("stt_utterance", { text: "in." }); await sleep(900); await settle();
  t("  then 'in.': one command, 'zoom in', with no model call", JSON.stringify(keysOf(a0)) === '["cmd+="]' && started() === n0 + 1 && /^zoom in\.?$/i.test(last()) && prompts.length === p0, `${JSON.stringify(keysOf(a0))} ${JSON.stringify(last())}`);
  a0 = acts.length; p0 = prompts.length; n0 = started();
  globalThis.__sampleTexts = [plan(), plan(), plan()];
  emit("stt_utterance", { text: "copy that and" }); await sleep(1500);
  t("  'copy that and' waits for the rest", acts.length === a0 && started() === n0);
  emit("stt_utterance", { text: "paste it in Notes." }); await sleep(1300); await settle();
  t("  'copy that and paste it in Notes.' is one task for the planner, no cmd+c pressed", keysOf(a0).length === 0 && started() === n0 + 1 && /copy that and paste it in Notes/.test(last()) && prompts.length > p0, `${JSON.stringify(keysOf(a0))} ${JSON.stringify(last())}`);
  // "copy that" alone would go at once, but talking on within the short wait keeps the sentence whole.
  a0 = acts.length; p0 = prompts.length; n0 = started();
  globalThis.__sampleTexts = [plan(), plan(), plan()];
  emit("stt_utterance", { text: "copy that" }); await sleep(100); emit("stt_speech_start", {}); await sleep(700);
  emit("stt_utterance", { text: "and paste it in Notes." }); await sleep(1300); await settle();
  t("  'copy that', more speech at once, 'and paste it in Notes.': one planner task, no cmd+c", keysOf(a0).length === 0 && started() === n0 + 1 && /copy that and paste it in Notes/.test(last()) && prompts.length > p0, `${JSON.stringify(keysOf(a0))} ${JSON.stringify(last())}`);
  a0 = acts.length; p0 = prompts.length; n0 = started();
  globalThis.__sampleTexts = [plan(), plan(), plan()];
  emit("stt_utterance", { text: "Copy that and paste it in Notes." }); await sleep(1300); await settle();
  t("  said in one go: also one planner task, no cmd+c", keysOf(a0).length === 0 && started() === n0 + 1 && prompts.length > p0, `${JSON.stringify(keysOf(a0))} ${JSON.stringify(last())}`);
};

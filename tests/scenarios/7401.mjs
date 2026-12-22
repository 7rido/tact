// Filling a form: what Tact types into fields (a name, a birth date, an ID number) is written to no
// file but a remembered task's own steps in macros.json; a task marked "don't remember this" writes it
// nowhere at all. And "Clear Tact's action logs…" empties the logs only after an OK.
// Made-up form, made-up values.
export default async ({ a, t, sleep, J, E, filler, acts, emit }) => {
  await sleep(300);
  const NAME = "Ada Example", BIRTH = "01/02/1990", ID = "X1234567", PASS = "Z9876543";
  const VALUES = [NAME, BIRTH, ID];
  // The stand-in form: each field shows what was last put into it, and reads it back as a real field does.
  const typed = {};
  const valueOf = (x) => x.action === "type" ? x.text : x.value;
  globalThis.__actResult = (x) => {
    if (["type", "fill", "set_value"].includes(x.action) && x.element) {
      typed[x.element] = valueOf(x);
      return { index: 0, ok: true, ms: 1, output: { kind: "text", value: valueOf(x), ...(x.action === "fill" ? { typed: String(valueOf(x)).replace(/\D/g, "") } : {}) } };
    }
    return null;
  };
  globalThis.__obsHook = (o) => ({ ...o, app: { name: "Safari", pid: 3, bundle_id: "com.example.Safari" },
    window: { title: "Example application form", frame: [0, 0, 1000, 800] },
    elements: [E("e1", "TextField", "Full name", { value: typed.e1 ?? "" }), E("e2", "TextField", "Date of birth", { value: typed.e2 ?? "" }),
      E("e3", "TextField", "ID number", { value: typed.e3 ?? "" }), E("e4", "TextField", "Passport number", { value: typed.e4 ?? "" }), ...filler] });
  const plan = (thought, extra = []) => J({ thought, risk: "none" },
    { do: { action: "type", element: "e1", text: NAME }, check: NAME },
    { do: { action: "fill", element: "e2", value: BIRTH }, check: BIRTH },
    { do: { action: "set_value", element: "e3", value: ID }, check: ID },
    ...extra,
    { end: true, done: true, say: "The example form is filled in." });
  const settle = async () => { while (a.running) await sleep(50); await sleep(300); };
  const reset = () => { globalThis.__files = new Map(); globalThis.__appended = []; for (const k of Object.keys(typed)) delete typed[k]; };
  const files = () => [...(globalThis.__files ?? new Map()).entries()].map(([k, v]) => [k, String(v)]);
  const where = (v, skipMacroSteps) => {
    const hits = [];
    for (const [k, body] of files()) {
      let b = body;
      if (skipMacroSteps && k.endsWith("/.antdrive/macros.json")) { try { b = JSON.stringify(Object.values(JSON.parse(body)).map(({ steps, ...rest }) => rest)); } catch {} }
      if (b.includes(v)) hits.push(k.replace(/^.*\//, ""));
    }
    if ((globalThis.__appended ?? []).some((l) => l.includes(v))) hits.push("actions log");
    return hits;
  };
  const macrosFile = () => { try { return JSON.parse(globalThis.__files?.get("/Users/test/.antdrive/macros.json") ?? "{}"); } catch { return {}; } };

  // 1. Opt-out: "don't remember this". The values go into no file at all, the undo journal included.
  reset();
  globalThis.__sampleTexts = [plan(`Fill in ${NAME}, born ${BIRTH}, ID ${ID}`)];
  await a.run("Fill in the example form with my details, don't remember this"); await settle();
  const filled = acts.flatMap((x) => x.actions).filter((x) => ["type", "fill", "set_value"].includes(x.action)).map(valueOf);
  t("opt-out: the three values went into the form", VALUES.every((v) => filled.includes(v)), JSON.stringify(filled));
  for (const v of VALUES) { const h = where(v, false); t(`opt-out: "${v}" is in no file Tact wrote`, !h.length, h.join(", ")); }
  t("opt-out: the task wasn't remembered", !Object.keys(macrosFile()).length, Object.keys(macrosFile()).join(", "));
  t("opt-out: the undo journal still has the task (without the values)", /example form/.test(globalThis.__files?.get("/Users/test/.antdrive/journal.json") ?? ""));
  t("opt-out: the log keeps each step's field and length", (globalThis.__appended ?? []).some((l) => /"action":\{"action":"fill","field":"Date of birth","chars":10\}/.test(l)),
    (globalThis.__appended ?? []).filter((l) => /"fill"/.test(l)).join(" ").slice(0, 200));

  // 2. A normal task: remembered for replay, so macros.json keeps the values, in its steps only. This
  //    plan's thought also names a value typed by a later step of the same plan.
  reset();
  globalThis.__sampleTexts = [plan(`Fill in ${NAME}, born ${BIRTH}, ID ${ID}, passport ${PASS}`, [{ do: { action: "type", element: "e4", text: PASS }, check: PASS }])];
  await a.run("Fill in the example application with my details"); await settle();
  for (const v of [...VALUES, PASS]) { const h = where(v, true); t(`normal: "${v}" is in no file but the remembered task's steps`, !h.length, h.join(", ")); }
  const mac = Object.values(macrosFile())[0];
  t("normal: the remembered task keeps its values for replay", !!mac && VALUES.every((v) => JSON.stringify(mac.steps).includes(v)), JSON.stringify(mac ?? null).slice(0, 160));
  t("normal: the plan's thought is in the log, the values blanked", (globalThis.__appended ?? []).some((l) => /plan 1: Fill in \[typed\], born \[typed\]/.test(l)),
    (globalThis.__appended ?? []).filter((l) => /plan 1/.test(l)).join(" ").slice(0, 200));

  // 3. The same task again: replayed from memory with no model; the replay's steps aren't logged with their values.
  reset(); const a0 = acts.length;
  await a.run("Fill in the example application with my details"); await settle();
  t("replay: ran from memory", acts.length > a0 && /remembered task/.test(globalThis.__stats ?? ""), globalThis.__stats ?? "");
  for (const v of [...VALUES, PASS]) { const h = where(v, true); t(`replay: "${v}" is in no file but the remembered task's steps`, !h.length, h.join(", ")); }

  // 4. "Don't remember that", said on its own: the task just remembered is forgotten.
  await a.run("Don't remember that."); await settle();
  t("\"don't remember that\": the remembered task is gone, and its values with it", !Object.keys(macrosFile()).length && !VALUES.some((v) => where(v, false).includes("macros.json")), a.lastSay);

  // 5. Clear Tact's action logs…: asks first; No keeps them, OK empties only the daily action logs.
  const LOGS = "/Users/test/Library/Logs/Antdrive";
  globalThis.__readdir = (p) => p === LOGS ? [{ name: "actions-2026-12-01.jsonl" }, { name: "actions-2026-12-02.jsonl" }, { name: "other.txt" }] : [];
  reset();
  const press = async (answer) => {
    const btn = document.getElementById("logclear");
    if (typeof btn.onclick !== "function") return;
    const tick = setInterval(() => emit("pill_click", { button: answer }), 60);
    await btn.onclick(); clearInterval(tick);
  };
  await press("no");
  t("clear logs: it asks first, and No keeps every log", (globalThis.__appended ?? []).some((l) => /"clear_logs":false/.test(l)) && !files().some(([k]) => k.startsWith(LOGS + "/actions-")), files().map(([k]) => k).join(", "));
  await press("yes");
  const emptied = files().filter(([k, v]) => k.startsWith(LOGS + "/") && v === "").map(([k]) => k.replace(/^.*\//, ""));
  t("clear logs: OK empties the two daily action logs and nothing else", JSON.stringify(emptied.sort()) === '["actions-2026-12-01.jsonl","actions-2026-12-02.jsonl"]' && !files().some(([k]) => /other\.txt$/.test(k)), JSON.stringify(emptied));
  globalThis.__readdir = null; globalThis.__actResult = null; globalThis.__obsHook = null;
};

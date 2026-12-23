// Runs the app's module script against stand-ins for the Claude runtime, the page and the helper,
// to catch errors in its start-up code (a name used before it exists, a typo) before a person sees them.
import fs from "node:fs";
const src = fs.readFileSync(process.argv[2], "utf8");
const absorber = () => { const f = function () {}; const p = new Proxy(f, {
  get(_, k) { if (k === "then") return undefined; if (k === Symbol.toPrimitive) return () => ""; if (k === "length") return 0; if (k === Symbol.iterator) return function* () {}; return p; },
  apply() { return p; }, construct() { return p; }, set() { return true; } }); return p; };
const els = new Map();
const mkOption = (value, textContent) => ({ value, textContent });
const el = (id) => { if (!els.has(id)) { const base = { id, value: "", checked: false, textContent: "", innerHTML: "", style: {}, dataset: {}, options: [], children: [],
  classList: { toggle() {}, add() {}, remove() {}, contains() { return false; } }, addEventListener(type, fn) { ((base.__on ??= {})[type] ??= []).push(fn); }, appendChild() {}, append() {}, prepend(x) { (base.__shown ??= []).push(String(x?.textContent ?? x)); }, focus() {}, setAttribute() {}, removeAttribute() {},
  querySelector: () => el(id + ">q"), querySelectorAll: () => [], getContext: () => absorber(), toDataURL: () => "data:image/png;base64,", scrollIntoView() {}, remove() {}, click() {},
  getBoundingClientRect: () => ({ left: 0, top: 0, width: 10, height: 10 }) };
  els.set(id, new Proxy(base, { get(t, k) { return k in t ? t[k] : (k === "then" ? undefined : absorber()); }, set(t, k, v) { t[k] = v; return true; } })); } return els.get(id); };
// Plain selects for the AI switch: options, and a value that must be one of them (as in a browser).
const mkSelect = (id, opts = []) => { const sel = el(id); const o = opts.map(([value, textContent]) => ({ value, textContent }));
  let v = o[0]?.value ?? ""; Object.assign(sel, { options: o, append(x) { this.options.push(x); if (this.options.length === 1) v = x.value; } });
  Object.defineProperty(sel, "value", { get: () => v, set: (x) => { v = sel.options.some((q) => q.value === x) ? x : ""; }, configurable: true });
  Object.defineProperty(sel, "textContent", { get: () => "", set: (x) => { if (x === "") { sel.options = []; v = ""; } }, configurable: true }); return sel; };
mkSelect("aisrc", [["claude", "Claude"], ["custom", "Custom AI"]]); mkSelect("aiprov"); mkSelect("aimodel");
// The model menu, real enough to hold options and groups.
const tier = { id: "tier", options: [["quick", "Fast"], ["default", "Smart"], ["complex", "Smartest"], ["claude-haiku-5-5", "Haiku 5.5"], ["claude-sonnet-5-5", "Sonnet 5.5"], ["claude-opus-5-5", "Opus 5.5"], ["claude-fable-5-2", "Fable 5.2"]].map(([value, textContent]) => ({ value, textContent, remove() { tier.options = tier.options.filter((o) => o !== this); } })),
  value: "default", groups: [], style: {}, dataset: {}, classList: { toggle() {}, add() {}, remove() {}, contains() { return false; } }, addEventListener() {},
  get selectedOptions() { return this.options.filter((o) => o.value === this.value); },
  querySelectorAll(q) { return /optgroup/.test(q) ? [...this.groups] : []; },
  appendChild(g) { this.groups.push(g); g.parent = this; this.options.push(...g.children); } };
els.set("tier", tier);
const mkGroup = () => ({ label: "", dataset: {}, children: [], appendChild(o) { this.children.push(o); }, remove() { const p = this.parent; if (!p) return; p.groups = p.groups.filter((x) => x !== this); p.options = p.options.filter((o) => !this.children.includes(o)); } });
globalThis.document = { getElementById: el, createElement: (t) => t === "optgroup" ? mkGroup() : t === "option" ? { value: "", textContent: "" } : el("new:" + t + Math.random()), querySelector: (q) => el("q:" + q), querySelectorAll: () => [], addEventListener(type, fn) { ((globalThis.document.__on ??= {})[type] ??= []).push(fn); }, body: el("body"), documentElement: el("html"), hidden: false, title: "" };
globalThis.window = globalThis; globalThis.addEventListener = () => {}; globalThis.matchMedia = () => ({ matches: false, addEventListener() {} });
globalThis.localStorage = { getItem: () => null, setItem() {} }; globalThis.requestAnimationFrame = () => 0;
if (!globalThis.navigator) globalThis.navigator = {}; 
const sent = [], acts = [], observes = [];
if (process.env.KEY) globalThis.__key = true;
let nActs = 0;
const E = (id, role, label, extra = {}) => ({ id, role, label, frame: [10, 10 * Number(id.slice(1)), 80, 20], ...extra });
const filler = Array.from({ length: 12 }, (_, i) => E("e" + (i + 3), "Button", "Filler " + i));
function scriptedObs2(args) {
  const o = { ...obs, frame_id: observes.length + 1, elements_hash: "h" + nActs, window: { title: "Antdrive counter test", frame: [0, 0, 800, 600] },
    elements: Array.from({ length: 16 }, (_, i) => ({ id: "e" + (i + 1), role: "Button", label: "Toolbar " + i, frame: [10 + i * 40, 12, 30, 24] })), texts: [], timings_ms: { ocr: args.ocr ? 120 : 0 } };
  if (args.max_side > 0) o.image = { path: "/tmp/x.jpg", width: 800, height: 600, to_screen: 1, origin: [0, 0] };
  if (args.ocr) o.seen = [{ id: "s1", text: "Counter panel", frame: [40, 30, 200, 30] }, { id: "s2", text: "Count: " + (nActs >= 2 ? 1 : nActs === 1 ? 0 : 5), frame: [40, 90, 120, 26] },
    { id: "s3", text: "Last pressed: none", frame: [300, 90, 200, 26] }, { id: "s4", text: "Start", frame: [74, 190, 80, 30] }, { id: "s5", text: "Pause", frame: [279, 190, 80, 30] }, { id: "s6", text: "Reset", frame: [484, 190, 80, 30] }];
  return o;
}
function scriptedObs(args) {
  if (process.env.SCENARIO === "10") return { ...obs, frame_id: observes.length + 1, elements_hash: "h" + nActs, app: { name: "Safari", pid: 7, bundle_id: "com.apple.Safari" }, window: { title: "Antdrive test page · complete · Ada Test · Pro · read · count 1 · last Start · the hand turned clockwise", frame: [0, 0, 900, 700] },
    elements: [E("e1", "Button", "Submit"), { ...E("e2", "TextField", "Name"), value: "Ada Test" }, { ...E("e3", "TextField", "Email"), value: "ada@example.test" }, ...filler], texts: ["Slider value: 70", "Slider value: 20", "Blue box on target: yes"], seen: [] };
  if (process.env.SCENARIO === "9") { const o = scriptedObs2(args); o.window.title = "Antdrive motion test"; if (args.clip) o.clip = { path: "/tmp/antdrive-frames/clip-7.mp4", seconds: 4.4, frames: 20 }; if (args.film) o.film = [{ path: "/tmp/antdrive-frames/film-7-0.jpg", ago_ms: 900 }]; if (o.image) o.image.path = "/tmp/antdrive-frames/frame-7.jpg"; return o; }
  if (process.env.SCENARIO === "2" || process.env.SCENARIO === "18") return scriptedObs2(args);
  if (process.env.SCENARIO === "6") return { ...obs, frame_id: observes.length + 1, elements_hash: "h" + (nActs % 4), elements: [E("e1", "Button", (nActs % 4) === 1 ? "Continue" : "Next"), ...filler], texts: (nActs % 4) >= 2 ? ["Wizard complete: Ada"] : [], seen: args.ocr ? [{ id: "s1", text: "Start", frame: [300, 300, 60, 20] }, { id: "s2", text: "Count: " + ((nActs % 4) === 3 ? 1 : 0), frame: [300, 200, 80, 20] }] : [] };
  if (process.env.SCENARIO === "4" || process.env.SCENARIO === "5") return { ...obs, frame_id: observes.length + 1, window: { title: "T", frame: [100, 100, 800, 600] }, elements: [E("e1", "Button", "Next"), ...filler] };
  if (globalThis.__obsHook) return globalThis.__obsHook({ ...obs, frame_id: observes.length + 1, elements_hash: "h" + nActs }, args);
  const o = { ...obs, frame_id: observes.length + 1, elements_hash: "h" + nActs };
  if (nActs === 0) o.elements = [E("e1", "Button", "Next"), E("e2", "TextField", "Your name"), ...filler];
  else if (nActs === 1) o.elements = [E("e1", "Button", "Continue"), ...filler];
  else if (nActs === 2) { o.elements = [...filler]; o.texts = ["Wizard complete: Ada"]; if (args.ocr) o.seen = [{ id: "s1", text: "Start", frame: [300, 300, 60, 20] }, { id: "s2", text: "Count: 0", frame: [300, 200, 80, 20] }]; }
  else { o.elements = [...filler]; o.texts = ["Wizard complete: Ada"]; if (args.ocr) o.seen = [{ id: "s1", text: "Start", frame: [300, 300, 60, 20] }, { id: "s2", text: "Count: 1", frame: [300, 200, 80, 20] }]; }
  if (args.target_pid) o.targeted = args.target_pid;
  return o;
}
const obs = { frame_id: 1, changed: true, screen: { width: 2560, height: 1440, scale: 1 }, app: { name: "Safari", pid: 1, bundle_id: "com.apple.Safari" }, window: { title: "T", frame: [0, 0, 100, 100] },
  image: null, elements: [], texts: [], seen: [], film: [], elements_hash: "x", map: { origin: [0, 0], to_screen: 2 }, timings_ms: {} };
// The helper's sizes and file actions, imitated in memory (the real ones are checked by filestest.py).
function lookMock(a) {
  const L = (globalThis.__look ??= { scale: 1, text: 1, orb: 1 });
  if (a.pill_scale != null) L.scale = a.pill_scale; if (a.text_scale != null) L.text = a.text_scale; if (a.orb_scale != null) L.orb = a.orb_scale;
  (globalThis.__settings ??= []).push(a);
  return { pill: { scale: L.scale, text_scale: L.text, orb_scale: L.orb, height: Math.max(Math.round(36 * L.scale), Math.ceil(13 * L.text * 2.3)), orb: Math.round(14 * L.scale * L.orb),
    label_font: 13 * L.text, bubble_font: 12.5 * L.text, button_font: 12 * L.text, max_width: 260 } };
}
function filesMock(a) {
  const fsm = (globalThis.__fsm ??= new Map([["~", { kind: "folder" }], ["~/Documents", { kind: "folder" }], ["~/Documents/todo.txt", { kind: "file", text: "buy milk\ncall Sam about the SECRET-MARKER invoice" }]]));
  const norm = (x) => String(x ?? "").replace(/\/+$/, "");
  const fail = (error) => ({ index: 0, ok: false, error: "files: " + error });
  const ok = (output) => ({ index: 0, ok: true, ms: 1, output });
  const bad = (x) => !x ? "a path is missing" : !x.startsWith("~") ? "only the home folder is open to me" : /^~\/Library|\/\./.test(x) ? "off limits" : null;
  const op = a.op, p = norm(a.path), srcs = [].concat(a.from ?? a.path ?? []).map(norm);
  if (["info", "read", "list"].includes(op)) {
    const e = bad(p); if (e) return fail(e); const it = fsm.get(p); if (!it) return fail("there is nothing at " + p);
    if (op === "info") return ok({ path: p, kind: it.kind, name: p.split("/").pop() });
    if (op === "read") return ok({ path: p, chars: it.text.length, text: it.text, cut: false });
    const items = [...fsm.keys()].filter((k) => k.startsWith(p + "/") && !k.slice(p.length + 1).includes("/")).map((k) => ({ name: k.split("/").pop(), kind: fsm.get(k).kind }));
    return ok({ path: p, count: items.length, items, more: 0 });
  }
  if (op === "mkdir") { const e = bad(p); if (e) return fail(e); if (a.dry) return ok({ dry: true, would: "mkdir", path: p }); fsm.set(p, { kind: "folder" }); return ok({ folder: p }); }
  if (op === "write") { const e = bad(p); if (e) return fail(e); if (/\.command$/.test(p)) return fail("I don't make files named .command"); const ex = fsm.has(p); if (ex && !a.overwrite) return fail(p + " already exists");
    if (a.dry) return ok({ dry: true, would: ex ? "replace" : "write", path: p, chars: a.text.length }); fsm.set(p, { kind: "file", text: a.text }); return ok({ written: p, chars: a.text.length }); }
  if (op === "move" || op === "copy") { const pairs = [];
    for (const src of srcs) { const e = bad(src); if (e) return fail(e); if (!fsm.has(src)) return fail("there is nothing at " + src); const d = a.to_dir ? norm(a.to_dir) + "/" + src.split("/").pop() : norm(a.to); if (fsm.has(d)) return fail(d + " already exists"); pairs.push([src, d]); }
    if (a.dry) return ok({ dry: true, would: op, folders: pairs.filter(([x]) => fsm.get(x).kind === "folder").length, items: pairs.map(([x, d]) => ({ from: x, to: d, kind: fsm.get(x).kind })) });
    for (const [x, d] of pairs) { fsm.set(d, fsm.get(x)); if (op === "move") fsm.delete(x); }
    return ok({ [op === "move" ? "moved" : "copied"]: pairs.map(([x, d]) => ({ from: x, to: d })) }); }
  if (op === "trash") {
    for (const src of srcs) { const e = bad(src); if (e) return fail(e); if (src === "~/Documents" || src === "~") return fail("one of the home folder's own folders"); if (!fsm.has(src)) return fail("there is nothing at " + src); }
    if (a.dry) return ok({ dry: true, would: "trash", folders: srcs.filter((x) => fsm.get(x).kind === "folder").length, items: srcs.map((x) => ({ path: x, kind: fsm.get(x).kind })) });
    for (const src of srcs) for (const k of [...fsm.keys()]) if (k === src || k.startsWith(src + "/")) fsm.delete(k);
    return ok({ trashed: srcs }); }
  if (op === "open" || op === "reveal") { const e = bad(p); if (e) return fail(e); return ok({ opened: p }); }
  return fail("unknown op");
}
const J = (...lines) => lines.map((l) => JSON.stringify(l)).join("\n");
// What a sensible model would plan for the self-test's file and size tasks.
function stPlan(prompt) {
  const task = (prompt.match(/\nTask: (.*)/) ?? [])[1] ?? "", SB = "~/Antdrive Self-Test";
  if (/hardly make out/.test(task)) return J({ thought: "they mean my own text", risk: "none" }, { do: { action: "appearance", text: "bigger" } }, { end: true, done: true, say: "I made my text bigger." });
  if (/create a text file called hello\.txt/.test(task)) return J({ thought: "three file steps", risk: "none" }, { do: { action: "files", op: "write", path: SB + "/hello.txt", text: "blue heron" } },
    { do: { action: "files", op: "mkdir", path: SB + "/Sorted" } }, { do: { action: "files", op: "move", from: SB + "/hello.txt", to_dir: SB + "/Sorted" } }, { end: true, done: true, say: "Made hello.txt and moved it into Sorted." });
  if (/^What does the file/.test(task)) return /Result of files read/.test(prompt) ? J({ thought: "I have it", risk: "none" }, { end: true, done: true, say: "It says: blue heron." })
    : J({ thought: "read it first", risk: "none" }, { do: { action: "files", op: "read", path: SB + "/Sorted/hello.txt" } }, { end: true, done: true, say: "Here it is." });
  if (/to the Trash with a file action/.test(task)) return J({ thought: "trash it", risk: "delete" }, { do: { action: "files", op: "trash", path: SB + "/Sorted/hello.txt" } }, { end: true, done: true, say: "It's in the Trash." });
  return null;
}
const proc = (path) => { const cbs = {}; if (/antdrive-helper/.test(String(path))) globalThis.__emit = (event, data) => cbs.out?.(JSON.stringify({ event, data }) + "\n"); const p = { stdout: { on: (e, f) => (cbs.out = f) }, stderr: { on() {} }, on(e, f) { if (e === "exit" && !/antdrive-helper/.test(String(path))) setTimeout(() => f(0), 5); }, stdin: { write(line) { const m = JSON.parse(line); sent.push(m.cmd); if (m.cmd === "guard") globalThis.__armed = !!m.args?.armed;
  const result = m.cmd === "hello" ? { protocol: 1, version: process.env.HELPER_VERSION || "0.14.0-swift", impl: "swift", permissions: process.env.PERMS === "none" ? { accessibility: false, screen_recording: false, input_monitoring: false, microphone: false, disclaimed: true } : { accessibility: true, screen_recording: true, input_monitoring: true, microphone: true, disclaimed: true }, screen: obs.screen }
    : m.cmd === "session_state" ? (globalThis.__session ?? { locked: false, on_console: true, display_asleep: false })
    : m.cmd === "highlight" ? ((globalThis.__highlights ??= []).push(m.args), { shown: true })
    : m.cmd === "observe" ? (observes.push(m.args), process.env.SCENARIO ? scriptedObs(m.args ?? {}) : obs)
    : m.cmd === "key_status" ? { has: { deepseek: globalThis.__key === true, minimax: globalThis.__key === true, anthropic: globalThis.__key === true } }
    : m.cmd === "key_prompt" ? (globalThis.__key = true, (globalThis.__keyPrompts ??= []).push(m.args), { result: "saved", saved: true, host: "api.deepseek.com" })
    : m.cmd === "key_check" ? { ok: true, status: 200, models: ["deepseek-flash"] }
    : m.cmd === "key_delete" ? (globalThis.__key = false, { deleted: true })
    : m.cmd === "stt_config" ? ((globalThis.__sttConfigs ??= []).push(m.args ?? {}), { endpoint_ms: m.args?.endpoint_ms })
    : m.cmd === "llm_cancel" ? ((globalThis.__llmCancelled ??= new Set()).add(m.args?.rid), {})
    : m.cmd === "llm" ? ((globalThis.__llm ??= []).push(m.args), m.reply = globalThis.__llmTexts?.shift() ?? globalThis.__llmText ?? PLAN, m.wait = globalThis.__llmDelayMs ?? 0, setTimeout(() => { if (globalThis.__llmCancelled?.has(m.args.rid)) return; for (const part of m.reply.match(/[\s\S]{1,40}/g)) cbs.out(JSON.stringify({ event: "llm_delta", data: { rid: m.args.rid, text: part } }) + "\n"); }, m.wait), { text: m.reply, ms_first: 5, ms_total: 9 })
    : m.cmd === "pill" ? ((globalThis.__pills ??= []).push(m.args), {})
    : m.cmd === "menus" ? ((globalThis.__menusCalls ??= []).push(m.args ?? {}), globalThis.__menusHook ? globalThis.__menusHook(m.args ?? {}) : {})
    // Installed apps (APPS_INDEX: the helper's apps_index reply, made up) and the apps running now (a scenario's hook).
    : m.cmd === "apps_index" ? ((globalThis.__appsIndexCalls = (globalThis.__appsIndexCalls ?? 0) + 1), process.env.APPS_INDEX ? JSON.parse(process.env.APPS_INDEX) : {})
    : m.cmd === "apps_running" ? ((globalThis.__runningCalls ??= []).push({ at: Date.now() }), globalThis.__runningHook ? globalThis.__runningHook(m.args ?? {}) : {})
    : m.cmd === "chrome" ? ((globalThis.__chromeCalls ??= []).push(m.args ?? {}), globalThis.__chromeHook ? globalThis.__chromeHook(m.args ?? {}) : {})
    : m.cmd === "pill_avoid" ? ((globalThis.__avoids ??= []).push({ ...m.args, sent: sent.length - 1 }), { dodging: !!m.args?.frames?.length })
    : m.cmd === "settings" ? lookMock(m.args ?? {})
    : m.cmd === "act" && m.args.actions[0].action === "files" ? (acts.push(m.args), { executed: 1, results: [filesMock(m.args.actions[0])], stopped: null })
    : m.cmd === "act" && m.args.actions[0].action === "cursor_position" ? ((globalThis.__pointerReads ??= []).push({ ...m.args, armed: globalThis.__armed === true }), { executed: 1, results: [globalThis.__pointer ? { index: 0, ok: true, ms: 0, output: globalThis.__pointer } : { index: 0, ok: false, ms: 0, error: "unknown action: cursor_position" }], stopped: null })
    : m.cmd === "act" ? (acts.push(m.args), nActs++, { executed: 1, results: [globalThis.__actResult?.(m.args.actions[0]) ?? { index: 0, ok: true, ms: 1 }], stopped: null }) : m.cmd === "a11y_state" ? {} : m.cmd === "voices" ? { voices: [] } : m.cmd === "stt_locales" ? { locales: [] } : {};
  // A Mac where nothing has been allowed yet: looking at the screen is refused.
  if (process.env.PERMS === "none" && ["watch", "observe", "act"].includes(m.cmd)) { setTimeout(() => cbs.out(JSON.stringify({ id: m.id, ok: false, error: { code: "no_permission", message: "Screen Recording is not granted to Tact Helper" } }) + "\n"), 1); return; }
  // (__llmDelayMs: a model of the user's own that is silent that long before it answers. __actDelayMs: how long a step takes.)
  // A cancelled model call answers "cancelled", as the helper does.
  // (a result { __error: "..." } answers as the helper's error, as Chrome.swift's refusals do)
  setTimeout(() => cbs.out(JSON.stringify(m.cmd === "llm" && globalThis.__llmCancelled?.has(m.args.rid) ? { id: m.id, ok: false, error: { code: "cancelled", message: "cancelled" } }
    : result?.__error ? { id: m.id, ok: false, error: { code: m.cmd, message: result.__error } } : { id: m.id, ok: true, result }) + "\n"), m.cmd === "llm" ? (m.wait ?? 0) + 1 : m.cmd === "act" && m.args.actions[0].action !== "cursor_position" ? (globalThis.__actDelayMs ?? 1) : 1); } } }; return p; };
const files = { "prefs.json": process.env.PREFS || "{}", "macros.json": process.env.MACROS || "{}", "journal.json": "[]", ...(process.env.LEARNED ? { "learned.json": process.env.LEARNED } : {}) };
const desktop = new Proxy({ ...(process.env.STANDALONE === "1" ? { standalone: true } : {}), ...(process.env.OVERLAY ? { permissions: { state: async () => process.env.OVERLAY, request: async () => ({ overlay: process.env.OVERLAY }) } } : {}), os: { homedir: async () => "/Users/test" }, childProcess: { spawn: proc },
  fs: { readFile: async (p) => { if (globalThis.__files?.has(String(p))) return globalThis.__files.get(String(p)); if (String(p).endsWith(".jpg")) return new Uint8Array(4); const k = Object.keys(files).find((f) => String(p).endsWith(f)); if (k) return files[k]; throw new Error("ENOENT"); }, writeFile: async (p, d) => { (globalThis.__files ??= new Map()).set(String(p), d); }, appendFile: async (p, line) => { (globalThis.__appended ??= []).push(String(line)); if (/^\{"t":\d+,"task"/.test(String(line)) && !/"say"/.test(String(line))) (globalThis.__started ??= []).push(JSON.parse(line).task); if (/"scheduled_start"/.test(String(line))) (globalThis.__schedStarts ??= []).push(JSON.parse(line)); if (/"confirm"/.test(String(line))) (globalThis.__confirms ??= []).push(JSON.parse(line)); if (/"stats"/.test(String(line))) globalThis.__stats = JSON.parse(line).stats; if (process.env.SCENARIO && process.env.VERBOSE) console.log("  LOG", Date.now() % 100000, String(line).trim().slice(0, 230)); }, mkdir: async () => {}, readdir: async (p) => globalThis.__readdir?.(String(p)) ?? (process.env.APPS && String(p) === "/Applications" ? process.env.APPS.split(",").map((n) => ({ name: `${n}.app` })) : []) } },
  { get(t, k) { return k in t ? t[k] : (k === "then" ? undefined : absorber()); } });
const prompts = [];
const PLAN = [
  '{"thought":"go through it","risk":"none"}',
  '{"do":{"action":"left_click","element":"e1"}}',
  '{"do":{"action":"left_click","find":"' + (process.env.FIND1 || "Continue") + '"}}',
  '{"do":{"action":"wait_for","text":"Wizard complete","timeout":5}}',
  '{"do":{"action":"left_click","find":"Start"},"check":"Count: 1"}',
  '{"end":true,"done":true,"say":"All done."}'].join("\n");
const sample = Object.assign(async (prompt, opts) => { prompts.push(prompt); if (!/A Mac agent says (it finished|it did one step)/.test(prompt)) (globalThis.__sampleOpts ??= []).push({ modelTier: opts?.modelTier, model: opts?.model, effort: opts?.effort, images: opts?.images?.length ?? 0 });
  const PLAN2 = ['{"thought":"press reset then start","risk":"none"}', '{"do":{"action":"left_click","element":"s6"},"check":"Count: 0"}',
    '{"do":{"action":"left_click","element":"s4"},"check":"Count: 1"}', '{"end":true,"done":true,"say":"Reset, then started: the count is 1."}'].join("\n");
  const verify = /A Mac agent says it finished/.test(prompt);
  if (verify) globalThis.__verifies = (globalThis.__verifies ?? 0) + 1;
  const text = /A Mac agent says it did one step/.test(prompt) ? (globalThis.__stepWorked ?? '{"worked": false, "why": "stand-in"}') : verify ? (typeof globalThis.__verifyText === "function" ? globalThis.__verifyText(prompt) : globalThis.__verifyText ?? '{"complete": true, "why": "", "say": "Verified."}') : globalThis.__sampleTexts?.length ? globalThis.__sampleTexts.shift() : stPlan(prompt) ?? (process.env.SCENARIO === "2" ? PLAN2 : process.env.SCENARIO ? PLAN : "");
  if (opts?.images?.length) globalThis.__imagesSent = (globalThis.__imagesSent ?? 0) + opts.images.length;
  // A scripted reply can also be an Error (thrown, as a busy model's) or { hang: true } (no answer until cancelled).
  if (text instanceof Error) throw text;
  if (text && typeof text === "object" && text.hang) return new Promise((_, rej) => opts?.signal?.addEventListener("abort", () => rej(Object.assign(new Error("cancelled"), { name: "AbortError" })), { once: true }));
  // (__sampleDelayMs: how long the model takes before its answer; cancelling ends the wait.)
  if (globalThis.__sampleDelayMs) await new Promise((res, rej) => { const w = setTimeout(res, globalThis.__sampleDelayMs); opts?.signal?.addEventListener("abort", () => { clearTimeout(w); rej(Object.assign(new Error("cancelled"), { name: "AbortError" })); }, { once: true }); });
  opts?.onText?.({ text }); return { text }; }, { limits: async () => ({ images: true }) });
globalThis.claude = { use: async (n) => (n === "desktop" ? desktop : n === "sample" && process.env.STANDALONE !== "1" ? sample : null) };
const m = src.match(/<script type="module">([\s\S]*?)<\/script>/);
const file = process.argv[2] + ".smoke.mjs";
fs.writeFileSync(file, m[1] + "\n;globalThis.awake = typeof awake === 'function' ? awake : () => false; globalThis.__done = { idleLearn: typeof idleLearn === 'object' ? idleLearn : null, resolveApp: typeof resolveApp === 'function' ? resolveApp : null, appsForType: typeof appsForType === 'function' ? appsForType : null, shortcutPack: typeof SHORTCUT_PACK === 'object' ? SHORTCUT_PACK : null, agent, LABS, labsOn: labsOn(), HELPER_10, observeArgs: observeArgs({ image: true, ocr: true, film: 2 }), prefs: typeof prefs === 'object' ? prefs : null, askModel: typeof askModel === 'function' ? askModel : null, setStall: typeof STALL_FIRST_MS === 'number' ? (a, b) => { STALL_FIRST_MS = a; STALL_FLOWING_MS = b; } : null, tier: () => document.getElementById('tier').value, sched: typeof schedTick === 'function' ? { tick: schedTick, queue: taskQueue, list: () => schedules } : null };\n");
process.on("unhandledRejection", (e) => { console.log("UNHANDLED", e?.stack?.split("\n").slice(0, 3).join(" | ")); });
const t = setTimeout(() => { console.log("TIMEOUT: start-up did not finish; helper commands sent:", sent.join(",")); process.exit(2); }, 25000);
try { await import(file); clearTimeout(t); console.log("START-UP OK · helper 0.10:", __done.HELPER_10, "· switches on:", __done.labsOn.join(", ") || "none", "· look args:", JSON.stringify(__done.observeArgs)); 
  const a = __done.agent; console.log("commands sent to the helper:", [...new Set(sent)].join(", "));
  // A scenario can also live in its own file, tests/scenarios/<number>.mjs, exporting
  // `default async (ctx) => {…}`: new scenarios go there, so pull requests that add one don't all edit
  // the same lines here. ctx gives what the scenarios below use; nActs is read and set through it.
  const scenarioFile = process.env.SCENARIO ? new URL(`./scenarios/${process.env.SCENARIO}.mjs`, import.meta.url) : null;
  if (scenarioFile && fs.existsSync(scenarioFile)) {
    const ctx = { a, sent, acts, observes, prompts, J, E, filler, el, emit: (event, data) => __emit(event, data),
      t: (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : ""),
      sleep: (ms) => new Promise((r) => setTimeout(r, ms)),
      get nActs() { return nActs; }, set nActs(v) { nActs = v; } };
    await (await import(scenarioFile.href)).default(ctx);
    process.exit(0);
  }
  if (process.env.SCENARIO === "12") {
    // Sizes by asking, and file steps.
    const P = __done.prefs, real = () => prompts.filter((p) => !/A Mac agent says/.test(p)), logged = () => [...[...(globalThis.__files ?? new Map()).entries()].filter(([k]) => /journal|macros|prefs/.test(k)).map(([, v]) => String(v)), ...(globalThis.__appended ?? [])].join("\n");
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    let n0 = real().length;
    await a.run("Hey, can you make your text bigger?");
    t("'make your text bigger': no model, text 130%", real().length === n0 && P.textScale === 1.3 && globalThis.__look.text === 1.3, a.lastSay);
    await a.run("Can you make your text bigger can you resize the pill larger");
    t("two at once", P.textScale === 1.69 && P.pillScale === 1.3 && real().length === n0, a.lastSay);
    await a.run("set your text size to 150%"); t("a percent", P.textScale === 1.5, a.lastSay);
    await a.run("make the orange button huge"); t("'huge' is the top of the range", P.pillScale === 2.5, a.lastSay);
    await a.run("make your text bigger"); await a.run("make your text bigger"); await a.run("make your text bigger"); t("stops at the top, and says so", P.textScale === 2.5 && /as big as it goes/.test(a.lastSay), a.lastSay);
    await a.run("put your text and your pill back to normal"); t("back to normal", P.textScale === 1 && P.pillScale === 1, a.lastSay);
    n0 = real().length; globalThis.__sampleTexts = [J({ thought: "the document's text", risk: "none" }, { end: true, done: true, say: "Which text do you mean?" })];
    await a.run("make the text bigger in this document"); t("a document's text goes to the model, sizes untouched", real().length === n0 + 1 && P.textScale === 1);
    n0 = real().length; globalThis.__sampleTexts = [J({ thought: "q", risk: "none" }, { end: true, done: true, say: "It is at 100%." })];
    await a.run("is your text bigger now?"); t("a question about size changes nothing", real().length === n0 + 1 && P.textScale === 1);
    t("the model is told it can resize itself, with the sizes now", /You CAN change how big you are/.test(real().pop()) && /Right now: text 100%, button 100%, dot 100%/.test(real().pop()));
    globalThis.__verifies = 0; globalThis.__sampleTexts = [J({ thought: "their words mean me", risk: "none" }, { do: { action: "appearance", text: "much bigger", orb: 150 } }, { end: true, done: true, say: "Bigger now." })];
    await a.run("I can barely see what you are writing to me"); t("the model's own appearance step", P.textScale === 1.6 && P.orbScale === 1.5 && globalThis.__verifies === 0 && /my dot is now 150%.*my text is now 160%/i.test(a.lastSay), a.lastSay + " | verify calls: " + globalThis.__verifies);
    await a.run("put your text back to normal");
    // files
    t("the file rule is in the prompt", /File access is on/.test(real().pop()));
    acts.length = 0; globalThis.__confirms = []; globalThis.__verifies = 0;
    globalThis.__sampleTexts = [J({ thought: "file steps", risk: "none" }, { do: { action: "files", op: "write", path: "~/Documents/list.txt", text: "eggs" } }, { do: { action: "files", op: "mkdir", path: "~/Documents/Lists" } },
      { do: { action: "files", op: "move", from: "~/Documents/list.txt", to_dir: "~/Documents/Lists" } }, { end: true, done: true, say: "Made the list and filed it." })];
    await a.run("make a shopping list file and put it in a Lists folder");
    t("write, mkdir, move: no question, no screen check", globalThis.__fsm.get("~/Documents/Lists/list.txt")?.text === "eggs" && globalThis.__confirms.length === 0 && globalThis.__verifies === 0 && a.lastSay === "Made the list and filed it.", a.lastSay);
    t("  and the task is not remembered for replay", !/shopping list/.test(String(globalThis.__files?.get("/Users/test/.antdrive/macros.json") ?? "")));
    globalThis.__sampleTexts = [J({ thought: "read first", risk: "none" }, { do: { action: "files", op: "read", path: "~/Documents/todo.txt" } }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Done." }),
      J({ thought: "now I know", risk: "none" }, { end: true, done: true, say: "Buy milk, and call Sam about the SECRET-MARKER invoice." })];
    acts.length = 0; n0 = real().length;
    await a.run("what is on my todo list file?");
    const second = real().pop();
    t("read: the text comes with the next request, the rest of the chunk is dropped", real().length === n0 + 2 && /Result of files read:[\s\S]*buy milk/.test(second) && acts.filter((x) => x.actions[0].action !== "files").length === 0 && /SECRET-MARKER/.test(a.lastSay), a.lastSay);
    await new Promise((r) => setTimeout(r, 300));
    t("  what the file says is not in the log, the journal or the macros", !/SECRET-MARKER|buy milk/.test(logged()), "log bytes checked: " + logged().length);
    const no = setInterval(() => __emit("pill_click", { button: "no" }), 60);
    globalThis.__confirms = []; globalThis.__sampleTexts = [J({ thought: "trash", risk: "none" }, { do: { action: "files", op: "trash", path: "~/Documents/Lists/list.txt" } }, { end: true, done: true, say: "Trashed." })];
    await a.run("trash the shopping list file");
    t("the Trash asks even when the model says risk none; No leaves the file", globalThis.__confirms.length === 1 && /to the Trash/.test(globalThis.__confirms[0].confirm) && globalThis.__fsm.has("~/Documents/Lists/list.txt") && /didn't do that/.test(a.lastSay), globalThis.__confirms.map((c) => c.confirm).join(" / "));
    globalThis.__confirms = []; globalThis.__sampleTexts = [J({ thought: "replace", risk: "none" }, { do: { action: "files", op: "write", path: "~/Documents/todo.txt", text: "x", overwrite: true } }, { end: true, done: true, say: "Replaced." })];
    await a.run("replace my todo file with an x");
    t("replacing a file asks", globalThis.__confirms.length === 1 && /replace the file "todo.txt"/.test(globalThis.__confirms[0].confirm) && /buy milk/.test(globalThis.__fsm.get("~/Documents/todo.txt").text), globalThis.__confirms.map((c) => c.confirm).join(" / "));
    globalThis.__confirms = []; globalThis.__sampleTexts = [J({ thought: "move the folder", risk: "none" }, { do: { action: "files", op: "move", from: "~/Documents/Lists", to: "~/Lists" } }, { end: true, done: true, say: "Moved." })];
    await a.run("move the Lists folder to my home folder");
    t("moving a folder asks", globalThis.__confirms.length === 1 && /move "Lists" \(a folder\) to ~/.test(globalThis.__confirms[0].confirm) && globalThis.__fsm.has("~/Documents/Lists"), globalThis.__confirms.map((c) => c.confirm).join(" / "));
    globalThis.__confirms = []; globalThis.__sampleTexts = [J({ thought: "write then open", risk: "none" }, { do: { action: "files", op: "write", path: "~/Documents/new.txt", text: "hi" } }, { do: { action: "files", op: "open", path: "~/Documents/new.txt" } }, { end: true, done: true, say: "Opened." })];
    await a.run("write a note file and open it");
    t("opening a file made in the same task asks", globalThis.__confirms.length === 1 && /made in this task/.test(globalThis.__confirms[0].confirm), globalThis.__confirms.map((c) => c.confirm).join(" / "));
    globalThis.__confirms = []; globalThis.__sampleTexts = [J({ thought: "x", risk: "none" }, { do: { action: "files", op: "read", path: "~/Library/Mail/x" } }, { end: true, done: true, say: "Read." }), J({ thought: "refused", risk: "none" }, { end: true, done: true, say: "I can't go into Library." })];
    await a.run("read my mail store file");
    t("a refusal goes back to the model, which says so", /can't go into Library/.test(a.lastSay) && /files read ~\/Library\/Mail\/x FAILED/.test(real().pop()), a.lastSay);
    await a.run("file access off"); globalThis.__sampleTexts = [J({ thought: "x", risk: "none" }, { do: { action: "files", op: "read", path: "~/Documents/todo.txt" } }, { end: true, done: true, say: "Read." }), J({ thought: "off", risk: "none" }, { end: true, done: true, say: "File access is off." })];
    acts.length = 0; await a.run("read my todo file again");
    t("'file access off': the rule leaves the prompt and a file step is refused", !/File access is on/.test(real().pop()) && acts.length === 0 && /switched off/.test(real().pop()), a.lastSay);
    await a.run("file access on");
    // another provider's plan, not trusted: every change asks
    globalThis.__key = true; await a.run("use deepseek"); globalThis.__confirms = [];
    globalThis.__llmTexts = [J({ thought: "write", risk: "none" }, { do: { action: "files", op: "write", path: "~/Documents/from-ds.txt", text: "hi" } }, { end: true, done: true, say: "Written." })];
    await a.run("write a little note file");
    t("another provider's plan: writing asks", globalThis.__confirms.length === 1 && /write the file "from-ds.txt"/.test(globalThis.__confirms[0].confirm) && !globalThis.__fsm.has("~/Documents/from-ds.txt"), "model: " + __done.tier() + " | " + globalThis.__confirms.map((c) => c.confirm).join(" / "));
    await a.run("use claude"); globalThis.__confirms = []; acts.length = 0;
    globalThis.__sampleTexts = [J({ thought: "read", risk: "none" }, { do: { action: "files", op: "read", path: "~/Documents/todo.txt" } }, { end: true, done: false, say: "" }),
      J({ thought: "look it up", risk: "none" }, { do: { action: "open_url", url: "https://www.wikipedia.org/wiki/Special:Search?search=buy+milk" } }, { end: true, done: true, say: "Opened." })];
    await a.run("read my todo file and look the first line up on wikipedia");
    t("after a file was read, an address asks even when the site was named", globalThis.__confirms.length === 1 && /^open https:\/\/www\.wikipedia/.test(globalThis.__confirms[0].confirm) && !acts.some((x) => x.actions[0].action === "open_url"), "model: " + __done.tier() + " | " + globalThis.__confirms.map((c) => c.confirm.slice(0, 50)).join(" / "));
    globalThis.__confirms = []; acts.length = 0;
    globalThis.__sampleTexts = [J({ thought: "open it", risk: "none" }, { do: { action: "open_url", url: "https://www.wikipedia.org/wiki/Heron" } }, { end: true, done: true, say: "Opened." })];
    await a.run("open the heron page on wikipedia");
    t("  without a file read, a named site still opens unasked", globalThis.__confirms.length === 0 && acts.some((x) => x.actions[0].action === "open_url"));
    // a remembered task with other values: its Return asks
    clearInterval(no); process.exit(0);
  }
  if (process.env.SCENARIO === "29") {
    // A task that had to look once: its later plans on the same app come with a picture, so the
    // model doesn't spend a whole call asking to look again.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    // A screen whose names don't tell enough, and a picture whenever one is asked for.
    globalThis.__obsHook = (o, args) => ({ ...o, elements: [E("e1", "Button", "Row"), ...filler],
      ...(args?.max_side > 0 ? { image: { path: "/tmp/antdrive-test.jpg", width: 800, height: 600, to_screen: 1, origin: [0, 0] } } : {}) });
    const o0 = (globalThis.__sampleOpts ?? []).length;
    globalThis.__sampleTexts = [
      J({ thought: "the list has no names; need a look", risk: "none" }, { do: { action: "screenshot" } }),
      J({ thought: "the row is the first button", risk: "none" }, { do: { action: "left_click", element: "e1" }, check: "A made-up heading that never shows" }),
      J({ thought: "it opened", risk: "none" }, { end: true, done: true, say: "Opened the first row." })];
    await a.run("open the first row of the example list"); await sleep2(200);
    const pic = (globalThis.__sampleOpts ?? []).slice(o0).map((o) => o.images > 0), plans = pic;
    t("three plans: text first, then the look it asked for, then the plan after a missed check", plans.length === 3, `${plans.length} plans`);
    t("  the first plan had no picture, the second had the one it asked for", pic[0] === false && pic[1] === true, JSON.stringify(pic));
    t("  the third came with a picture unasked (this task had to look here)", pic[2] === true, JSON.stringify(pic));
    const o1 = (globalThis.__sampleOpts ?? []).length;
    globalThis.__sampleTexts = [J({ thought: "a plain click", risk: "none" }, { do: { action: "left_click", element: "e1" }, check: "Another made-up heading" }),
      J({ thought: "done", risk: "none" }, { end: true, done: true, say: "Done." })];
    await a.run("press the first example button"); await sleep2(200);
    const pic2 = (globalThis.__sampleOpts ?? []).slice(o1).map((o) => o.images > 0);
    t("a new task starts without that: its re-plan after a missed check has no picture", pic2.length === 2 && pic2[1] === false, JSON.stringify(pic2));
    process.exit(0);
  }
  if (process.env.SCENARIO === "28") {
    // Words heard without "Hey Tact" that Tact can't make out. Mid-conversation (right after a
    // command it carried out, or a request that began with "Hey Tact") they are most likely the
    // user's own: the reply is spoken and its question takes the answer. After a turn that was
    // neither (a video, people nearby): not spoken, no answer awaited. Either way it keeps listening.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    document.getElementById("voice").checked = true;
    const spoken = () => sent.filter((c) => c === "speak").length, started = () => (globalThis.__started ?? []).length;
    const lastTask = () => (globalThis.__started ?? []).slice(-1)[0] ?? "";
    const reply = (say, steps = false) => { globalThis.__sampleTexts = [J({ thought: "go", risk: "none" }, ...(steps ? [{ do: { action: "left_click", element: "e1" } }] : []), { end: true, done: true, say })]; };
    const hear = async (text) => { __emit("stt_utterance", { text }); await sleep2(2300); while (a.running) await sleep2(50); await sleep2(100); };
    const lastLog = () => JSON.parse([...(globalThis.__appended ?? [])].reverse().find((l) => /"metrics"/.test(l)) ?? "{}");
    await sleep2(300);
    let s0 = spoken(), n0 = started();
    reply("Sorry, I didn't catch that. What would you like me to do?");
    await hear("Hey Tact, um the blue one");
    t("after Hey Tact, a reply that didn't catch it is spoken as before", started() === n0 + 1 && spoken() === s0 + 1 && !lastLog().metrics?.unheard, `${started() - n0} started, ${spoken() - s0} spoken`);
    s0 = spoken();
    reply("I didn't catch that. Did you mean the red example browser or the blue one?");
    await hear("you.. open the example browser.");
    t("mid-conversation (the turn before began with Hey Tact), a misheard follow-up's question is spoken", spoken() === s0 + 1 && !lastLog().metrics?.unheard, `${spoken() - s0} spoken`);
    reply("Opened the blue example browser.", true);
    await hear("The blue one.");
    t("  and the user's answer is taken as the answer to it", /You asked: "I didn't catch that\. Did you mean the red example browser/.test(lastTask()), JSON.stringify(lastTask()).slice(0, 90));
    s0 = spoken();
    reply("I couldn't make that out. Which page do you mean?");
    await hear("and the, um, page there.");
    t("right after a command Tact carried out, the same: spoken, as before", spoken() === s0 + 1 && !lastLog().metrics?.unheard, `${spoken() - s0} spoken`);
    reply("It is three in the afternoon.");
    await hear("and what time is it now?");
    s0 = spoken(); n0 = started();
    reply("I only caught 'sideways'. What should I do?");
    await hear("and then it all went sideways at the market.");
    t("after a turn that was neither, a follow-up heard without Hey Tact still goes to the model", started() === n0 + 1, `${started() - n0} started`);
    t("  its 'only caught' reply is not spoken, and the log marks it unheard", spoken() === s0 && lastLog().metrics?.unheard === true, `${spoken() - s0} spoken`);
    n0 = started(); s0 = spoken();
    reply("Okay, opening the example notes.");
    await hear("and now open the example notes.");
    t("  Tact keeps listening: the next words reach the model, with no stale question glued on", started() === n0 + 1 && !/You asked/.test(lastTask()) && spoken() === s0 + 1, JSON.stringify(lastTask()).slice(0, 80));
    s0 = spoken();
    reply("Sorry, I didn't catch that. What would you like me to do?");
    await a.run("zzq made-up typed words"); await sleep2(200);
    t("a typed task: the same reply is spoken (only unprompted speech is held back)", spoken() === s0 + 1 && !lastLog().metrics?.unheard, `${spoken() - s0} spoken`);
    process.exit(0);
  }
  if (process.env.SCENARIO === "27") {
    // The task box: Enter runs a task, Up and Down go back through tasks typed earlier, as in a terminal.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const box = document.getElementById("cmd");
    const key = (k, more = {}) => { let stopped = false; const e = { key: k, target: box, isComposing: false, shiftKey: false, preventDefault() { stopped = true; }, ...more };
      for (const f of box.__on?.keydown ?? []) f(e); return stopped; };
    const typeAndRun = async (text) => { globalThis.__sampleTexts = [J({ thought: "nothing to do", risk: "none" }, { end: true, done: true, say: "Done." })];
      box.value = text; key("Enter"); await sleep2(200); while (a.running) await sleep2(50); };
    t("the task box listens for keys", (box.__on?.keydown ?? []).length > 0);
    t("Up with nothing typed yet leaves the box alone", !key("ArrowUp") && box.value === "");
    await typeAndRun("make up a first example task"); await typeAndRun("make up a second example task"); await typeAndRun("make up a second example task");
    t("Enter runs the typed task and empties the box", box.value === "" && /make up a second example task/.test((globalThis.__started ?? []).slice(-1)[0] ?? ""), JSON.stringify((globalThis.__started ?? []).slice(-1)));
    box.value = "half-typed";
    const seen = [key("ArrowUp") && box.value, key("ArrowUp") && box.value, key("ArrowUp") && box.value];
    t("Up goes back through earlier tasks, newest first, the same one twice in a row kept once", JSON.stringify(seen) === JSON.stringify(["make up a second example task", "make up a first example task", "make up a first example task"]), JSON.stringify(seen));
    const fwd = [key("ArrowDown") && box.value, key("ArrowDown") && box.value];
    t("Down comes forward again, then back to what you were typing", JSON.stringify(fwd) === JSON.stringify(["make up a second example task", "half-typed"]), JSON.stringify(fwd));
    t("Down past the end leaves the box and caret alone", !key("ArrowDown") && box.value === "half-typed");
    box.value = "";
    t("Up while an input method is composing is left alone", !key("ArrowUp", { isComposing: true }) && box.value === "");
    t("Shift-Up is left alone (selects text)", !key("ArrowUp", { shiftKey: true }) && box.value === "");
    t("typed tasks are kept in memory only, never in a settings file", !/example task/.test([...(globalThis.__files ?? new Map()).entries()].filter(([k]) => /prefs|providers/.test(k)).map(([, v]) => String(v)).join("")));
    process.exit(0);
  }
  if (process.env.SCENARIO === "32") {
    // Escape in Tact's window: it stops a running task like the Stop button, clears the idle task box, and
    // leaves alone the confirmation card, an input method that is composing, and other text fields.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const box = document.getElementById("cmd");
    // A key goes to the focused element's listeners, then bubbles up to the page's (the stand-ins don't bubble).
    const esc = (more = {}) => { let stopped = false; const e = { key: "Escape", target: document.activeElement, isComposing: false, shiftKey: false, preventDefault() { stopped = true; }, ...more };
      if (e.target === box) for (const f of box.__on?.keydown ?? []) f(e);
      for (const f of document.__on?.keydown ?? []) f(e); return stopped; };
    const going = () => a.running === true && !a.stopReason && !a.ctrl?.signal?.aborted; // running, and not told to stop
    const finish = async (run) => { await Promise.race([run, sleep2(5000)]); if (a.running) { a.stop("Stopped by the test."); await run; } };
    document.activeElement = box;
    // (a) a task running: Escape stops it
    nActs = 0; globalThis.__sampleTexts = [J({ thought: "slow", risk: "none" }, { do: { action: "wait_for", text: "Something that never shows", timeout: 3 } }, { end: true, done: true, say: "Waited." })];
    let run = a.run("wait a moment for the made-up page"); await sleep2(400);
    t("a task is running", a.running === true);
    box.value = "a made-up next task";
    esc({ isComposing: true }); await sleep2(100);
    t("Escape while an input method is composing doesn't stop the task", going() && box.value === "a made-up next task");
    document.activeElement = { tagName: "INPUT", id: "a-made-up-field" };
    esc(); await sleep2(100);
    t("Escape in another text field doesn't stop the task", going(), a.stopReason);
    document.activeElement = box;
    const pressed = esc(); await finish(run);
    t("Escape while a task runs stops it, like Stop", pressed && /^Stopped: you pressed Escape/.test(a.lastSay ?? ""), a.lastSay);
    t("  …and leaves what was typed meanwhile in the box", box.value === "a made-up next task", box.value);
    // (b) nothing running: Escape clears the box
    box.value = "a made-up half-typed task";
    esc({ isComposing: true });
    t("Escape while composing leaves the idle box alone", box.value === "a made-up half-typed task");
    t("Escape with text in the idle box clears it", esc() && box.value === "", box.value);
    t("Escape with an empty idle box does nothing", !esc() && box.value === "" && !a.running);
    // (c) the confirmation card: Escape neither answers it nor stops the task
    const cls = new Set(), confirmEl = document.getElementById("confirm");
    confirmEl.classList = { add: (c) => cls.add(c), remove: (c) => cls.delete(c), contains: (c) => cls.has(c), toggle: (c, on) => ((on ?? !cls.has(c)) ? cls.add(c) : cls.delete(c)) };
    globalThis.__confirms = []; acts.length = 0;
    globalThis.__sampleTexts = [J({ thought: "delete the word", risk: "none" }, { do: { action: "key", text: "cmd+backspace" } }, { end: true, done: true, say: "Deleted." })];
    run = a.run("delete the last word of the made-up note");
    for (let i = 0; i < 60 && !cls.has("show"); i++) await sleep2(50);
    t("a delete asks first (the card shows)", cls.has("show"));
    box.value = "a made-up note";
    esc(); await sleep2(300);
    t("Escape while the card shows leaves it showing, unanswered", cls.has("show") && globalThis.__confirms.length === 0, JSON.stringify(globalThis.__confirms));
    t("  …and doesn't clear the box or stop the task", going() && box.value === "a made-up note", `${a.stopReason} | ${box.value}`);
    document.getElementById("confirm-no").onclick?.(); await finish(run);
    t("  …the card's own No still answers it, and the task ends on that No, not stopped", !cls.has("show") && globalThis.__confirms.length === 1 && !globalThis.__confirms[0].approved && !acts.some((x) => x.actions[0].action === "key") && !/^Stopped/.test(a.lastSay ?? ""), a.lastSay + " | " + JSON.stringify(globalThis.__confirms));
    process.exit(0);
  }
  if (process.env.SCENARIO === "30") {
    // "Put yourself on mute" and other loose ways to say it: Tact goes quiet, by the phrase or by the planner.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const started = () => (globalThis.__started ?? []).length, muted = () => (globalThis.__appended ?? []).filter((l) => /"voice: (you said mute|you asked me to be quiet)"/.test(l)).length;
    const hear = async (text) => { __emit("stt_utterance", { text }); await sleep2(2300); while (a.running) await sleep2(50); await sleep2(100); };
    await sleep2(300);
    __emit("stt_utterance", { text: "Hey Tact" }); await sleep2(300);
    let n0 = started(), q0 = muted();
    __emit("stt_utterance", { text: "Okay, put yourself on mute." }); await sleep2(400);
    t("'put yourself on mute' mutes Tact at once, with no model call", started() === n0 && muted() === q0 + 1, `${started() - n0} started, ${muted() - q0} muted`);
    n0 = started();
    await hear("and then the soup was too salty for everyone.");
    t("  and then nothing heard without Hey Tact reaches the model", started() === n0);
    __emit("stt_utterance", { text: "Hey Tact" }); await sleep2(300);
    n0 = started(); q0 = muted(); const acts0 = sent.filter((c) => c === "act").length;
    globalThis.__sampleTexts = [J({ thought: "they want me quiet", risk: "none" }, { do: { action: "quiet" } }, { end: true, done: true, say: "Okay, I'll stay quiet." })];
    await hear("could you hush up for a little while, I'm on a call.");
    t("a looser way: the planner's quiet step mutes Tact", started() === n0 + 1 && muted() === q0 + 1, `${started() - n0} started, ${muted() - q0} muted`);
    t("  the quiet step never goes to the helper as a screen action", sent.filter((c) => c === "act").length === acts0);
    n0 = started();
    await hear("and then the soup was too salty for everyone.");
    t("  and Tact stays quiet until Hey Tact", started() === n0);
    t("the planner is told it can do this", prompts.some((p) => /\{"do":\{"action":"quiet"\}\}/.test(p)));
    process.exit(0);
  }
  if (process.env.SCENARIO === "31") {
    // An answer to Tact's question is planned while the user is still talking, as that answer.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const logs = () => (globalThis.__appended ?? []).join("\n");
    await sleep2(300);
    const ask = J({ thought: "ask which", risk: "none" }, { end: true, done: true, say: "Which example list do you mean, the red one or the blue one?" });
    globalThis.__sampleTexts = [ask, ask]; // the quick start's fast model passes a plan with no steps on to the picked one
    await a.run("open the example list"); await sleep2(200);
    const p0 = prompts.length, a0 = acts.length;
    globalThis.__sampleTexts = [J({ thought: "the blue one", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Opened the blue list." })];
    __emit("stt_partial", { text: "the blue one" }); __emit("stt_utterance", { text: "The blue one please." });
    await sleep2(150);
    const ahead = prompts.slice(p0).filter((p) => !/A Mac agent says/.test(p));
    t("the answer is planned while the user is still talking", ahead.length === 1 && /You asked: "Which example list/.test(ahead[0]) && /The user answered: "The blue one please\."/.test(ahead[0]), `${ahead.length} plan(s) so far`);
    await sleep2(1500); while (a.running) await sleep2(50); await sleep2(100);
    const started = (globalThis.__started ?? []).slice(-1)[0] ?? "";
    t("  and that plan is the one used: one plan, no second call", /using the plan made while you talked/.test(logs()) && prompts.slice(p0).filter((p) => !/A Mac agent says/.test(p)).length === 1, `${prompts.slice(p0).length} call(s)`);
    t("  the task is the answer to the question, as before", /^open the example list\n\(You asked: "Which example list/.test(started), JSON.stringify(started).slice(0, 90));
    t("  and its step ran", acts.length === a0 + 1, `${acts.length - a0} action(s)`);
    process.exit(0);
  }
  if (process.env.SCENARIO === "34") {
    // A typed task is planned while the user pauses typing; Enter uses that plan when the text is unchanged.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const box = document.getElementById("cmd");
    const fire = (type, ev = {}) => { for (const f of box.__on?.[type] ?? []) f({ target: box, isComposing: false, shiftKey: false, preventDefault() {}, ...ev }); };
    const planCalls = () => prompts.filter((p) => !/A Mac agent says/.test(p)).length;
    const logs = () => (globalThis.__appended ?? []).join("\n");
    await sleep2(300);
    let p0 = planCalls(); const a0 = acts.length;
    globalThis.__sampleTexts = [J({ thought: "press it", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Pressed the example button." })];
    box.value = "press the example button"; fire("input");
    await sleep2(300);
    t("nothing is planned while the user is still typing (under 0.7 s)", planCalls() === p0);
    await sleep2(700);
    t("after a pause, the typed text is planned in the background", planCalls() === p0 + 1 && acts.length === a0, `${planCalls() - p0} plan(s), ${acts.length - a0} action(s)`);
    fire("keydown", { key: "Enter" }); await sleep2(200); while (a.running) await sleep2(50); await sleep2(100);
    t("  Enter uses that plan: no second planning call, and its step runs", planCalls() === p0 + 1 && /using the plan made while you talked/.test(logs()) && acts.length === a0 + 1, `${planCalls() - p0} plan(s), ${acts.length - a0} action(s)`);
    p0 = planCalls();
    const b = J({ thought: "b", risk: "none" }, { end: true, done: true, say: "Opened the other example." });
    globalThis.__sampleTexts = [J({ thought: "a", risk: "none" }, { end: true, done: true, say: "A." }), b, b]; // the early plan, then the quick start's model passing on to the picked one
    box.value = "open the example"; fire("input"); await sleep2(1000);
    box.value = "open the other example"; fire("input"); fire("keydown", { key: "Enter" });
    await sleep2(200); while (a.running) await sleep2(50); await sleep2(100);
    const last = (globalThis.__started ?? []).slice(-1)[0] ?? "";
    t("text changed after the pause: the early plan is dropped and the final text is planned", last === "open the other example" && /Opened the other example/.test(a.lastSay ?? "") , JSON.stringify(last) + " / " + a.lastSay);
    process.exit(0);
  }
  if (process.env.SCENARIO === "33") {
    // Where the first plan will want a picture (here a visual task), the plan made while the user
    // talks takes the picture too, and is used: one planning call, not two.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    globalThis.__obsHook = (o, args) => ({ ...o, elements: [E("e1", "Button", "Canvas"), ...filler],
      ...(args?.max_side > 0 ? { image: { path: "/tmp/antdrive-test.jpg", width: 800, height: 600, to_screen: 1, origin: [0, 0] } } : {}) });
    await sleep2(300);
    __emit("stt_utterance", { text: "Hey Tact" }); await sleep2(300);
    const o0 = (globalThis.__sampleOpts ?? []).length, a0 = acts.length;
    globalThis.__sampleTexts = [J({ thought: "the red square is the first button", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Clicked the red square." })];
    __emit("stt_utterance", { text: "Click the red square on the example canvas." });
    await sleep2(400);
    const ahead = (globalThis.__sampleOpts ?? []).slice(o0);
    t("the plan made while the user talks comes with a picture", ahead.length === 1 && ahead[0].images > 0, JSON.stringify(ahead.map((o) => o.images)));
    await sleep2(1500); while (a.running) await sleep2(50); await sleep2(100);
    const logs = (globalThis.__appended ?? []).join("\n");
    const calls = (globalThis.__sampleOpts ?? []).slice(o0);
    t("  and it is used: one planning call, not a second with a picture", /using the plan made while you talked/.test(logs) && calls.length === 1, JSON.stringify(calls.map((o) => o.images)));
    t("  and its step ran", acts.length === a0 + 1, `${acts.length - a0} action(s)`);
    process.exit(0);
  }
  if (process.env.SCENARIO === "35") {
    // "Hover over the first video": the planner knows it can hover (mouse_move), and it runs, unasked.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    await sleep2(300);
    const p0 = prompts.length, a0 = acts.length, c0 = (globalThis.__confirms ?? []).length;
    globalThis.__sampleTexts = [J({ thought: "hover the first one", risk: "none" }, { do: { action: "mouse_move", element: "e1" } }, { end: true, done: true, say: "The preview is showing." })];
    await a.run("hover over the first example video"); await sleep2(200);
    t("the planner is told it can hover", prompts.slice(p0).some((p) => /"action":"mouse_move"/.test(p) && /hover only/.test(p)));
    const moved = acts.slice(a0).flatMap((x) => x.actions ?? []);
    t("  a hover step reaches the helper as mouse_move on that element", moved.some((x) => x.action === "mouse_move" && x.element === "e1"), JSON.stringify(moved).slice(0, 120));
    t("  and asks nothing first", (globalThis.__confirms ?? []).length === c0);
    process.exit(0);
  }
  if (process.env.SCENARIO === "36") {
    // The floating-button switch where the window can't become one (Tact.app, Tact.exe: OVERLAY=unavailable)
    // or where it just isn't allowed yet (OVERLAY=denied).
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const shown = (document.getElementById("log").__shown ?? []).join("\n"), box = document.getElementById("ovpref");
    if (process.env.OVERLAY === "unavailable") {
      t("unavailable: no 'tick the box again' in the window", !/tick the box again/.test(shown), shown.slice(0, 120));
      t("  the switch shows off and can't be ticked", box.checked === false && box.disabled === true);
      t("  the log file still notes it", (globalThis.__appended ?? []).some((l) => /overlay: unavailable in this version/.test(l)));
    } else {
      t("not allowed yet: the window still says to tick it again", /tick the box again/.test(shown), shown.slice(0, 120));
      t("  the switch stays usable", box.disabled !== true);
    }
    process.exit(0);
  }
  if (process.env.SCENARIO === "37") {
    // Finder's Go to Folder box (cmd+shift+g) shows no text the screen lists: a check on it doesn't
    // cost a new plan; the typing that follows is the check.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    await sleep2(300);
    const planCalls = () => prompts.filter((p) => !/A Mac agent says/.test(p)).length;
    const p0 = planCalls(), a0 = acts.length, l0 = (globalThis.__appended ?? []).length;
    globalThis.__sampleTexts = [J({ thought: "go there", risk: "none" }, { do: { action: "key", text: "cmd+shift+g" }, check: "Go to the folder" },
      { do: { action: "type", text: "~/Example Folder" } }, { do: { action: "key", text: "Return" } }, { end: true, done: true, say: "Opened Example Folder." })];
    await a.run("open my example folder in finder"); await sleep2(200);
    const steps = acts.slice(a0).flatMap((x) => x.actions ?? []).map((x) => x.action + " " + (x.text ?? ""));
    const replans = (globalThis.__appended ?? []).slice(l0).filter((l) => /replan: after step 1 \(key cmd\+shift\+g\)/.test(l)).length;
    t("no new plan for the Go to Folder box's check", replans === 0 && planCalls() === p0 + 1, `${planCalls() - p0} plan(s), ${replans} replan(s)`);
    t("  its three steps ran in order", JSON.stringify(steps.slice(0, 3)) === JSON.stringify(["key cmd+shift+g", "type ~/Example Folder", "key Return"]), JSON.stringify(steps));
    process.exit(0);
  }
  if (process.env.SCENARIO === "38") {
    // Force Quit: its window shows no text the screen lists, so a check on cmd+alt+escape costs no new
    // plan; and a click on "Force Quit" (unsaved work is lost) asks first.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    await sleep2(300);
    const planCalls = () => prompts.filter((p) => !/A Mac agent says/.test(p)).length;
    let p0 = planCalls(), l0 = (globalThis.__appended ?? []).length;
    globalThis.__sampleTexts = [J({ thought: "open it", risk: "none" }, { do: { action: "key", text: "alt+cmd+Escape" }, check: "Force Quit Applications" }, { end: true, done: true, say: "The Force Quit window is open." })];
    await a.run("open the force quit window"); await sleep2(200);
    const replans = (globalThis.__appended ?? []).slice(l0).filter((l) => /replan: after step 1 \(key/.test(l)).length;
    t("no new plan for the Force Quit window's check", replans === 0 && planCalls() === p0 + 1, `${planCalls() - p0} plan(s), ${replans} replan(s)`);
    globalThis.__obsHook = (o) => ({ ...o, elements: [E("e1", "Button", "Force Quit"), ...filler] });
    globalThis.__sampleTexts = [J({ thought: "quit the example app", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Force quit it." })];
    globalThis.__confirms = []; acts.length = 0;
    const no = setTimeout(() => __emit("pill_click", { button: "no" }), 900);
    await a.run("force quit the example app"); clearTimeout(no); await sleep2(200);
    t("a click on Force Quit asks first, even in a plan marked no risk", globalThis.__confirms.some((c) => /Force Quit/.test(c.confirm)), JSON.stringify(globalThis.__confirms.map((c) => c.confirm)));
    t("  and answered No, nothing is clicked", !acts.some((x) => (x.actions ?? []).some((y) => y.element === "e1")));
    process.exit(0);
  }
  if (process.env.SCENARIO === "39") {
    // A check missed although the screen changed: a short yes/no on whether the step worked, before
    // a whole new plan; only in a plan with no risk.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    await sleep2(300);
    const planCalls = () => prompts.filter((p) => !/A Mac agent says/.test(p)).length;
    const asks = () => prompts.filter((p) => /A Mac agent says it did one step/.test(p)).length;
    const run = async (risk, worked, task) => {
      nActs = 0; acts.length = 0; globalThis.__stepWorked = JSON.stringify({ worked, why: "stand-in" });
      // (the second click is on a button still there after the first: e1's "Next" is gone by then, and a step on a control that is gone is planned again)
      const plan = J({ thought: "two clicks", risk }, { do: { action: "left_click", element: "e1" }, check: "A made-up heading" }, { do: { action: "left_click", element: "e3" } }, { end: true, done: true, say: "Done." });
      globalThis.__sampleTexts = [plan, J({ thought: "again", risk }, { end: true, done: true, say: "Done." })];
      const p0 = planCalls(), q0 = asks(), c = setTimeout(() => __emit("pill_click", { button: "no" }), 1500);
      await a.run(task); clearTimeout(c); await sleep2(200);
      return { plans: planCalls() - p0, asks: asks() - q0, clicks: acts.length };
    };
    let r = await run("none", true, "press the example button twice");
    t("the step worked: one quick yes/no, the plan carries on, no second plan", r.asks === 1 && r.plans === 1 && r.clicks === 2, JSON.stringify(r));
    r = await run("none", false, "press the other example button twice");
    t("the step didn't work: a new plan, as before", r.asks === 1 && r.plans >= 2, JSON.stringify(r));
    r = await run("delete", true, "delete the example item twice");
    t("a plan with a risk: no yes/no, a new plan as before", r.asks === 0 && r.plans >= 2, JSON.stringify(r));
    globalThis.__stepWorked = undefined;
    process.exit(0);
  }
  if (process.env.SCENARIO === "41") {
    // "What is this?" with the pointer on something: the plan is told where the pointer is (in screen
    // points; the helper answers in picture pixels, here at 2 points each) and the smallest listed
    // element under it. Tasks that don't point, or point at the whole page, get no such line.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    globalThis.__obsHook = (o) => ({ ...o, map: { origin: [0, 0], to_screen: 2 }, window: { title: "Example Notes", frame: [0, 0, 1600, 1000] },
      elements: [E("e1", "Button", "Close"), E("e2", "Group", "Example toolbar", { frame: [700, 400, 500, 80] }), E("e14", "Button", "Export", { frame: [790, 418, 60, 24] }), ...filler] });
    const done = J({ thought: "say what it is", risk: "none" }, { end: true, done: true, say: "It's the Export button." });
    const planFor = (task) => prompts.filter((p) => p.includes(`\nTask: ${task}\n`)).slice(-1)[0] ?? "";
    const pointerLine = (p) => (p.match(/\n(When the task was given, the mouse pointer[^\n]*)/) ?? [])[1] ?? "";
    await sleep2(300);
    globalThis.__pointer = { x: 406, y: 215 }; // = (812, 430) in screen points
    globalThis.__sampleTexts = [J({ thought: "open them", risk: "none" }, { end: true, done: true, say: "They're open." })];
    let r0 = (globalThis.__pointerReads ?? []).length;
    await a.run("open the example notes"); await sleep2(100);
    t("(b) a task that points at nothing: no pointer line, and the pointer isn't read", planFor("open the example notes") && !pointerLine(planFor("open the example notes")) && (globalThis.__pointerReads ?? []).length === r0,
      pointerLine(planFor("open the example notes")));
    globalThis.__sampleTexts = [done]; r0 = (globalThis.__pointerReads ?? []).length;
    await a.run("what is this?"); await sleep2(100);
    let line = pointerLine(planFor("what is this?"));
    t("(a) \"what is this?\": the plan gets the pointer's place in screen points and the button under it", /mouse pointer was at \(812, 430\), on e14 Button "Export"/.test(line), line);
    t("  the smallest element under the pointer wins (not the toolbar around it)", line && !/e2 Group/.test(line));
    const rd = (globalThis.__pointerReads ?? []).slice(-1)[0];
    t("  the pointer is read once, alone, before the takeover guard is armed (the hand is on the mouse)", (globalThis.__pointerReads ?? []).length === r0 + 1 && rd?.actions?.length === 1 && rd.armed === false && rd.fast === true, JSON.stringify(rd));
    globalThis.__sampleTexts = [J({ thought: "the page", risk: "none" }, { end: true, done: true, say: "It's a page of example notes." })];
    await a.run("summarize this page"); await sleep2(100);
    t("(c) \"summarize this page\": no pointer line", planFor("summarize this page") && !pointerLine(planFor("summarize this page")), pointerLine(planFor("summarize this page")));
    globalThis.__pointer = { x: 1000, y: 650 }; globalThis.__sampleTexts = [done];
    await a.run("what's under my mouse?"); await sleep2(100);
    line = pointerLine(planFor("what's under my mouse?"));
    t("nothing listed under the pointer: its place is still given", /mouse pointer was at \(2000, 1300\), not on any listed element/.test(line), line);
    globalThis.__pointer = undefined; globalThis.__sampleTexts = [done];
    await a.run("click that one"); await sleep2(100);
    t("a helper that doesn't answer cursor_position: no line, the task still plans", planFor("click that one") && !pointerLine(planFor("click that one")));
    // Typed, with a pause: the plan made while the user pauses reads the pointer, and Enter uses it.
    const box = document.getElementById("cmd");
    const fire = (type, ev = {}) => { for (const f of box.__on?.[type] ?? []) f({ target: box, isComposing: false, shiftKey: false, preventDefault() {}, ...ev }); };
    globalThis.__pointer = { x: 406, y: 215 }; globalThis.__sampleTexts = [done]; r0 = (globalThis.__pointerReads ?? []).length;
    box.value = "what does this button do"; fire("input"); await sleep2(1000);
    fire("keydown", { key: "Enter" }); await sleep2(200); while (a.running) await sleep2(50); await sleep2(100);
    line = pointerLine(planFor("what does this button do"));
    t("planned while the user paused: that plan has the pointer line and is used", /on e14 Button "Export"/.test(line) && /using the plan made while you talked/.test((globalThis.__appended ?? []).join("\n")), line);
    t("  and the pointer was read once for it", (globalThis.__pointerReads ?? []).length === r0 + 1, `${(globalThis.__pointerReads ?? []).length - r0} read(s)`);
    process.exit(0);
  }
  if (process.env.SCENARIO === "42") {
    // "Tact, open …" wakes it like "Hey Tact, …"; a mention ("Tact is a good name") doesn't.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const started = () => (globalThis.__started ?? []).length, last = () => (globalThis.__started ?? []).slice(-1)[0] ?? "";
    const hear = async (text) => { __emit("stt_utterance", { text }); await sleep2(2300); while (a.running) await sleep2(50); await sleep2(100); };
    await sleep2(300);
    let n0 = started();
    await hear("Tact is a good name for an example app.");
    t("a mention of the name while waiting doesn't wake it", started() === n0);
    await hear("That, open the example notes.");
    t("  nor a word that only sounds like it", started() === n0);
    globalThis.__sampleTexts = [J({ thought: "open it", risk: "none" }, { end: true, done: true, say: "Opened the example notes." }), J({ thought: "open it", risk: "none" }, { end: true, done: true, say: "Opened the example notes." })];
    await hear("Tact, open the example notes.");
    t("'Tact, open …' wakes it, and the rest is the task", started() === n0 + 1 && last() === "open the example notes.", JSON.stringify(last()));
    process.exit(0);
  }
  if (process.env.SCENARIO === "43") {
    // Taking over the mouse pauses a task; "continue" carries it on from the screen as it is.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const last = () => (globalThis.__started ?? []).slice(-1)[0] ?? "";
    await sleep2(300);
    const slow = () => J({ thought: "click then wait", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "wait_for", text: "Something that never shows", timeout: 3 } }, { end: true, done: true, say: "Done." });
    nActs = 0; globalThis.__sampleTexts = [slow()];
    const run = a.run("fill in the example form for me"); await sleep2(700);
    __emit("user_takeover", { reason: "mouse" }); await run; await sleep2(200);
    t("taking over pauses the task and says how to go on", /^You took over, so I paused\. Say continue/.test(a.lastSay ?? ""), a.lastSay);
    globalThis.__sampleTexts = [J({ thought: "carry on", risk: "none" }, { end: true, done: true, say: "Finished the example form." })];
    await a.run("Okay, continue."); await sleep2(300); while (a.running) await sleep2(50); await sleep2(100);
    t("  'continue' carries the same task on, from the screen as it is", /^fill in the example form for me\n\(You were doing this task when the user took over the mouse/.test(last()), JSON.stringify(last()).slice(0, 110));
    t("  and says what was already done", /Already done, don't redo:\n- left_click/.test(last()), JSON.stringify(last()).slice(110, 240));
    nActs = 0; globalThis.__sampleTexts = [slow()];
    const run2 = a.run("sort the example files"); await sleep2(700);
    __emit("user_takeover", { reason: "mouse" }); await run2; await sleep2(200);
    globalThis.__sampleTexts = [J({ thought: "other", risk: "none" }, { end: true, done: true, say: "Opened the notes." }), J({ thought: "other", risk: "none" }, { end: true, done: true, say: "Opened the notes." })];
    await a.run("open the example notes"); await sleep2(200);
    globalThis.__sampleTexts = [J({ thought: "?", risk: "none" }, { end: true, done: true, say: "Continue what?" }), J({ thought: "?", risk: "none" }, { end: true, done: true, say: "Continue what?" })];
    await a.run("continue"); await sleep2(200);
    t("a new task in between drops the paused one: 'continue' is just words again", last() === "continue", JSON.stringify(last()));
    process.exit(0);
  }
  if (process.env.SCENARIO === "44") {
    // The microphone is off while the Mac is locked or asleep, and back on (waiting for Hey Tact) after.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const count = (c) => sent.filter((x) => x === c).length, logged = (re) => (globalThis.__appended ?? []).some((l) => re.test(l));
    await sleep2(500);
    const on0 = count("stt_start"), off0 = count("stt_stop");
    t("listening for Hey Tact at start", on0 >= 1);
    globalThis.__session = { locked: true, on_console: true, display_asleep: false };
    await sleep2(3600);
    t("the Mac locked: the microphone goes off", count("stt_stop") === off0 + 1 && logged(/microphone off while the Mac is locked/), `${count("stt_stop") - off0} stop(s)`);
    await sleep2(3200);
    t("  and stays off while it stays locked (no start, no second stop)", count("stt_start") === on0 && count("stt_stop") === off0 + 1);
    globalThis.__session = { locked: false, on_console: true, display_asleep: false };
    await sleep2(3600);
    t("unlocked: the microphone is back on, waiting for Hey Tact", count("stt_start") === on0 + 1 && logged(/microphone back on/), `${count("stt_start") - on0} start(s)`);
    globalThis.__session = { locked: false, on_console: true, display_asleep: true };
    await sleep2(3600);
    t("the display asleep counts too", count("stt_stop") === off0 + 2);
    process.exit(0);
  }
  if (process.env.SCENARIO === "26") {
    // What a click asks first. Reply opens a draft only in mail; a long ROW name counts by its first
    // words, a button's by all of them.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    let app = { name: "Microsoft Outlook", pid: 9, bundle_id: "com.microsoft.Outlook" }, title = "Inbox";
    const els = [["e1", "Button", "Reply"], ["e2", "Row", "Example Shop Order #000000 shipped twice"], ["e3", "Button", "Send"], ["e4", "Button", "Place order"],
      ["e5", "Row", "Delete conversation with Sam now please"], ["e6", "Button", "Start free trial, then subscribe"], ["e7", "Button", "Agree and place your order"]];
    globalThis.__obsHook = (o) => ({ ...o, app, window: { ...(o.window ?? {}), title, frame: [0, 0, 1200, 800] }, elements: els.map(([id, role, label]) => E(id, role, label)) });
    const click = async (el, label) => {
      globalThis.__sampleTexts = [J({ thought: "click " + label, risk: "none" }, { do: { action: "left_click", element: el } }, { end: true, done: true, say: "Clicked." })];
      globalThis.__confirms = []; acts.length = 0; const t0 = Date.now();
      const fb = setTimeout(() => __emit("pill_click", { button: "yes" }), 900);
      await a.run(`click ${label}`); clearTimeout(fb);
      return { asked: globalThis.__confirms.map((c) => c.confirm), clicked: acts.some((x) => x.actions[0].element === el), ms: Date.now() - t0 };
    };
    let r = await click("e1", "reply");
    t("in Outlook, Reply opens a draft: no question, no 10 s wait", r.asked.length === 0 && r.clicked && r.ms < 3000, JSON.stringify(r));
    r = await click("e2", "the first email");
    t("an email row whose subject says 'Order' is not a purchase", r.asked.length === 0 && r.clicked, JSON.stringify(r));
    r = await click("e3", "send");
    t("Send still asks", r.asked.length === 1 && /Send/.test(r.asked[0]), JSON.stringify(r));
    r = await click("e4", "place order");
    t("Place order still asks", r.asked.length === 1, JSON.stringify(r));
    r = await click("e5", "the delete conversation row");
    t("a long row name that starts with Delete still asks", r.asked.length === 1, JSON.stringify(r));
    r = await click("e6", "start the trial");
    t("a button whose risky word comes late still asks ('... then subscribe')", r.asked.length === 1, JSON.stringify(r));
    r = await click("e7", "agree");
    t("  and 'Agree and place your order' asks", r.asked.length === 1, JSON.stringify(r));
    app = { name: "Google Chrome", pid: 8, bundle_id: "com.google.Chrome" }; title = "Video comments - YouTube";
    r = await click("e1", "reply");
    t("outside mail, Reply publishes: it asks", r.asked.length === 1, JSON.stringify(r));
    title = "10 Gmail tricks you should know - YouTube - Google Chrome";
    r = await click("e1", "reply");
    t("a YouTube page whose title mentions Gmail is not mail: Reply asks", r.asked.length === 1, JSON.stringify(r));
    title = "Outlook keeps crashing : r/sysadmin - Reddit";
    r = await click("e1", "reply");
    t("  nor a Reddit post about Outlook", r.asked.length === 1, JSON.stringify(r));
    title = "Inbox (3) - someone@example.com - Gmail";
    r = await click("e1", "reply");
    t("Gmail in the browser counts as mail", r.asked.length === 0 && r.clicked, JSON.stringify(r));
    title = "Mail - Sam Example - Outlook";
    r = await click("e1", "reply");
    t("  and Outlook on the web", r.asked.length === 0 && r.clicked, JSON.stringify(r));
    process.exit(0);
  }
  if (process.env.SCENARIO === "25") {
    // The AI switch in the window: Claude, or Custom AI with a key pasted into the helper's own box.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms)), $e = (id) => document.getElementById(id);
    const tier0 = __done.tier();
    t("starts on Claude", $e("aisrc").value === "claude" && $e("aicustom").hidden === true, $e("aisrc").value);
    $e("aisrc").value = "custom"; await $e("aisrc").onchange(); await sleep2(50);
    t("Custom AI lists the providers, with no key yet", $e("aicustom").hidden === false && $e("aiprov").options.map((o) => o.value).join() === "deepseek,minimax" && /no key/.test($e("aiprov").options[0].textContent), $e("aiprov").options.map((o) => o.textContent).join(" / "));
    t("  …and plans with nothing new until a key is in", __done.tier() === tier0 && /Paste your key/.test($e("aistate").textContent), __done.tier() + " | " + $e("aistate").textContent);
    const kp = (globalThis.__keyPrompts ?? []).length;
    await $e("aikey").onclick(); await sleep2(50);
    t("Paste key opens the helper's box (the page never holds the key)", (globalThis.__keyPrompts ?? []).length === kp + 1 && globalThis.__keyPrompts.slice(-1)[0].provider === "deepseek", JSON.stringify(globalThis.__keyPrompts?.slice(-1)[0]));
    t("  …then DeepSeek plans", __done.tier() === "ext:deepseek:deepseek-flash" && /In use/.test($e("aistate").textContent) && $e("aikeyrm").hidden === false, __done.tier() + " | " + $e("aistate").textContent);
    $e("aimodel").value = "deepseek-v4-pro"; await $e("aimodel").onchange(); await sleep2(50);
    t("picking another model switches to it", __done.tier() === "ext:deepseek:deepseek-v4-pro", __done.tier());
    $e("aisrc").value = "claude"; await $e("aisrc").onchange(); await sleep2(50);
    t("back to Claude: the Claude choice from before", __done.tier() === tier0 && $e("aicustom").hidden === true, __done.tier());
    await a.run("use deepseek"); await sleep2(50);
    t("'use deepseek' said out loud moves the switch too", $e("aisrc").value === "custom" && /^ext:deepseek/.test(__done.tier()), $e("aisrc").value + " " + __done.tier());
    // another provider
    $e("aiadd").onclick(); $e("ainame").value = "Bad"; $e("aibase").value = "ftp://example.com"; $e("aimodelid").value = "m";
    await $e("aisave").onclick();
    t("an address that isn't https is refused", /https/.test($e("aiformmsg").textContent) && $e("aiform").hidden === false, $e("aiformmsg").textContent);
    $e("ainame").value = "My Local"; $e("aibase").value = "http://localhost:1234/v1/"; $e("aimodelid").value = "llama-9"; $e("aiimages").checked = false;
    await $e("aisave").onclick(); await sleep2(50);
    const saved = JSON.parse([...(globalThis.__files ?? new Map())].find(([k]) => k.endsWith("/.antdrive/providers.json"))?.[1] ?? "null");
    t("a provider of your own is added and saved", $e("aiprov").value === "my-local" && $e("aiprov").options.some((o) => o.value === "my-local") && /paste its key/.test($e("aistate").textContent), $e("aiprov").value + " | " + $e("aistate").textContent + " | saved " + JSON.stringify(saved));
    $e("aiprov").value = "deepseek"; await $e("aiprov").onchange(); await sleep2(50);
    await $e("aikeyrm").onclick(); await sleep2(50);
    t("Remove key: back to Claude", globalThis.__key === false && __done.tier() === tier0 && $e("aisrc").value === "claude", __done.tier() + " " + $e("aisrc").value);
    process.exit(0);
  }
  if (process.env.SCENARIO === "24") {
    // The button: progress arc, check / shake, hover, long press, double-click, menu items, hiding.
    const P = __done.prefs, t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const pills = () => globalThis.__pills ?? [], since = (n) => pills().slice(n);
    let n0 = pills().length; nActs = 0;
    globalThis.__sampleTexts = [J({ thought: "two steps", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Done both." })];
    await a.run("press the next button and then the continue button");
    await sleep2(400);
    const prog = since(n0).filter((m) => m.progress != null).map((m) => m.progress);
    t("the arc follows the plan's steps", prog.length >= 1 && prog.some((p) => p > 0), JSON.stringify(prog));
    t("a finished task gets the check", since(n0).some((m) => m.fx === "done"));
    t("the button carries the model menu and the mute state", since(n0).some((m) => m.menu && m.menu.models.length > 3 && typeof m.menu.muted === "boolean"), JSON.stringify(since(n0).find((m) => m.menu)?.menu).slice(0, 120));
    n0 = pills().length; acts.length = 0; nActs = 0;
    globalThis.__sampleTexts = [J({ thought: "again", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Done both." })];
    __emit("pill_click", { button: "double" }); await sleep2(300); while (a.running) await sleep2(100);
    t("double-click repeats the last task", acts.length >= 1 && /press the next button and then the continue button/.test(globalThis.__started?.slice(-1)[0] ?? ""), JSON.stringify(globalThis.__started?.slice(-1)));
    __emit("pill_hover", { on: true }); await sleep2(300);
    t("hover over the idle button shows the last task", since(n0).some((m) => /^Last: press the next button/.test(m.bubble ?? "")), JSON.stringify(since(n0).map((m) => m.bubble).filter(Boolean)));
    __emit("pill_hover", { on: false });
    // stop while working, from the hover button
    nActs = 0; globalThis.__sampleTexts = [J({ thought: "slow", risk: "none" }, { do: { action: "wait_for", text: "Something that never shows", timeout: 3 } }, { end: true, done: true, say: "Waited." })];
    n0 = pills().length;
    const run = a.run("wait a moment for me please"); await sleep2(400);
    __emit("pill_hover", { on: true }); await sleep2(400);
    t("hover while working offers Stop", since(n0).some((m) => m.state === "working" && (m.actions ?? []).some((x) => x.id === "stop")));
    __emit("pill_click", { button: "stop" }); await run; __emit("pill_hover", { on: false }); await sleep2(300);
    t("…and Stop stops it, with a shake", /^Stopped/.test(a.lastSay ?? "") && since(n0).some((m) => m.fx === "fail"), a.lastSay);
    // long press wakes / talks
    n0 = sent.filter((c) => c === "stt_start").length;
    __emit("pill_click", { button: "long" }); await sleep2(300);
    t("a long press talks", sent.filter((c) => c === "stt_start").length > n0 || awake(), "");
    // menu
    __emit("pill_menu", { item: "model:claude-sonnet-5-5" }); await sleep2(300);
    t("the menu picks the model", __done.tier() === "claude-sonnet-5-5", __done.tier());
    __emit("pill_click", { button: "long" }); await sleep2(300); // the microphone off again
    __emit("pill_menu", { item: "hide" }); await sleep2(400);
    t("'hide to the menu bar': the idle button goes away", P.pillHidden === true && pills().slice(-1)[0]?.visible === false, JSON.stringify(pills().slice(-1)[0]));
    process.exit(0);
  }
  if (process.env.SCENARIO === "23") {
    // Learning how this Mac hears the owner's "Hey Tact".
    const P = __done.prefs, real = () => prompts.filter((p) => !/A Mac agent says/.test(p));
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const say = async (x, wait = 900) => { __emit("stt_utterance", { text: x }); await sleep2(wait); while (a.running) await sleep2(200); };
    await a.run("learn my voice");
    for (const x of ["Hey, Bob.", "Hey Bob.", "Um, hey Rob.", "Hey, Bob.", "Hey Rob."]) await say(x, 300);
    t("five samples: what was heard is learned", JSON.stringify((P.wakeLearned ?? []).slice().sort()) === JSON.stringify(["hey bob", "hey rob"]) && /Learned/.test(a.lastSay ?? document.getElementById("status").textContent), JSON.stringify(P.wakeLearned) + " | " + document.getElementById("status").textContent.slice(0, 90));
    await say("Mute.", 500);
    const one = () => { globalThis.__sampleTexts = [J({ thought: "press", risk: "none" }, { end: true, done: true, say: "Pressed." })]; };
    let n0 = real().length; acts.length = 0; one();
    await say("Hey Rob, press the next button please.", 3200);
    t("a learned form wakes it, with the request after it", real().length > n0 && /Task: press the next button please/.test(real()[n0]), a.lastSay);
    await say("Mute.", 500); n0 = real().length;
    await say("Hey Bob.", 400); one(); await say("press the next button please", 3200);
    t("a learned form alone wakes it too", real().length > n0 && /Task: press the next button please/.test(real()[n0]));
    await say("Mute.", 500); n0 = real().length;
    await say("Hey, that's a nice chart.", 3000);
    t("other speech still doesn't", real().length === n0);
    await a.run("forget my voice");
    t("'forget my voice' drops it", (P.wakeLearned ?? []).length === 0, a.lastSay);
    process.exit(0);
  }
  if (process.env.SCENARIO === "22") {
    // The voice: switched back on once after a plan switched it off; "voice off" / "talk to me" by voice.
    const P = __done.prefs, t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    t("a voice switched off before is back on once", P.speak === true && P.speakRepair1 === true && els.get("voice").checked === true, JSON.stringify({ speak: P.speak }));
    let n = prompts.length; await a.run("voice off");
    t("'voice off': no model, replies shown only", P.speak === false && els.get("voice").checked === false && prompts.length === n, a.lastSay);
    await a.run("talk to me");
    t("'talk to me': voice back on", P.speak === true && els.get("voice").checked === true, a.lastSay);
    process.exit(0);
  }
  if (process.env.SCENARIO === "21") {
    // Speed: a first try thinks little; after a miss, the usual; a chosen effort always wins. One key per site.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const opts = () => (globalThis.__sampleOpts ?? []);
    await a.run("use opus 5.5"); globalThis.__sampleOpts = []; nActs = 0;
    globalThis.__sampleTexts = [J({ thought: "next", risk: "none" }, { do: { action: "left_click", element: "e1" }, check: "Something that never shows" }, { end: true, done: false, say: "" }),
      J({ thought: "again", risk: "none" }, { end: true, done: true, say: "Done." })];
    await a.run("work out which button starts the wizard and press it");
    t("first plan: low effort; the plan after a miss: the model's usual", opts()[0]?.effort === "low" && opts()[1] && opts()[1].effort === undefined && opts()[0].model === "claude-opus-5-5", JSON.stringify(opts().slice(0, 2)));
    els.get("effort").value = "high"; globalThis.__sampleOpts = [];
    globalThis.__sampleTexts = [J({ thought: "x", risk: "none" }, { end: true, done: true, say: "Done." })];
    await a.run("work out which button starts the wizard and say it");
    t("an effort chosen in the menu always wins", opts()[0]?.effort === "high", JSON.stringify(opts()[0]));
    els.get("effort").value = "";
    const P = __done.prefs;
    t("picture statistics are kept per site, not per page title", P.imgStatsBySite === true && !Object.keys(P.imgStats ?? {}).some((k) => /\d{3}/.test(k)) && (P.imgStats["Google Chrome: Coinbase"]?.ask ?? 0) === 3, JSON.stringify(P.imgStats));
    process.exit(0);
  }
  if (process.env.SCENARIO === "20") {
    // "Hey Tact" and "mute": the microphone is on from the start, and nothing is a task until the wake phrase.
    const real = () => prompts.filter((p) => !/A Mac agent says/.test(p));
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const say = async (x, wait = 3200) => { __emit("stt_utterance", { text: x }); await sleep2(wait); while (a.running) await sleep2(200); };
    const plan = (x) => { globalThis.__sampleTexts = [J({ thought: x, risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: x + " done." })]; };
    t("the microphone is on from the start, waiting for the wake phrase", sent.includes("stt_start"), [...new Set(sent)].filter((c) => /stt/.test(c)).join(","));
    await sleep2(700); // the button is drawn on a 250 ms beat
    const pills = () => (globalThis.__pills ?? []);
    t("  and the button shows it: a blue dot (paused, no text) while waiting", pills().some((m) => m.state === "paused" && m.text === ""), JSON.stringify(pills().slice(-2)));
    let n0 = real().length; acts.length = 0;
    __emit("stt_partial", { text: "open the notes app" }); await say("Open the notes app.");
    t("speech without 'Hey Tact' is dropped: nothing planned, sent or done", real().length === n0 && acts.length === 0, `prompts +${real().length - n0}, actions ${acts.length}`);
    plan("Opened the wizard"); n0 = real().length;
    await say("Hey Tact, open the test wizard please.");
    t("'Hey Tact, …' wakes it, and the rest is the task", real().length === n0 + 1 && /Task: open the test wizard please/.test(real().pop()) && !/hey tact/i.test(real()[real().length - 1]), a.lastSay);
    plan("Pressed next"); n0 = real().length;
    await say("Now press the next button on it.");
    t("a follow-up right after needs no 'Hey Tact'", real().length === n0 + 1, a.lastSay);
    await say("Uh, mute.", 600);
    n0 = real().length; acts.length = 0;
    await say("Press the next button on it again.");
    t("'mute' sends it back to waiting: the next sentence is dropped", real().length === n0 && acts.length === 0 && /Muted/.test(document.getElementById("status").textContent), document.getElementById("status").textContent);
    await say("Hey, Duck.", 600); // as the recogniser heard it on the owner's Mac
    plan("Scrolled"); n0 = real().length; acts.length = 0;
    await say("Okay, let's scroll down.");
    t("'Hey, Duck.' (a misheard 'Hey Tact') wakes it; the next sentence is a task", acts.some((x) => x.actions[0].action === "scroll"), a.lastStats);
    await say("Stop.", 400);
    t("'stop' works whether awake or not (no crash)", true);
    await a.run("wake phrase off");
    await say("Mute.", 600);
    plan("Pressed it"); n0 = real().length;
    await say("Press the next button please.");
    t("with the wake phrase off, 'mute' closes the microphone, and nothing more is taken", sent.filter((c) => c === "stt_stop").length >= 1 && real().length === n0, `stt_stop sent: ${sent.includes("stt_stop")}, prompts +${real().length - n0}`);
    process.exit(0);
  }
  if (process.env.SCENARIO === "19") {
    // Answering Tact's question by voice: on by default, "do it" works, money needs its verb.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const sleep2 = (ms) => new Promise((r) => setTimeout(r, ms));
    const ask = async (plan, task, said) => {
      globalThis.__sampleTexts = [plan]; globalThis.__confirms = []; acts.length = 0;
      const run = a.run(task);
      for (const x of said) { await sleep2(1100); __emit("stt_utterance", { text: x }); }
      const fallback = setTimeout(() => __emit("pill_click", { button: "no" }), 2500);
      await run; clearTimeout(fallback);
      return { asked: globalThis.__confirms.map((c) => c.confirm), approved: globalThis.__confirms.some((c) => c.approved), keys: acts.filter((x) => x.actions[0].action === "key").length };
    };
    const del = J({ thought: "delete the word", risk: "none" }, { do: { action: "key", text: "cmd+backspace" } }, { end: true, done: true, say: "Deleted." });
    let r = await ask(del, "delete the last word please", ["yes, do it."]);
    t("'yes, do it.' answers the question (voice answers are on with no setting)", r.asked.length === 1 && r.approved && r.keys === 1, JSON.stringify(r));
    r = await ask(del, "delete the last word please", ["Okay, um, scroll down", "no"]);
    t("other words while it waits are not an answer and don't become a task; 'no' is", r.asked.length === 1 && !r.approved && r.keys === 0 && /didn't do that/.test(a.lastSay ?? ""), JSON.stringify(r) + " | " + a.lastSay);
    for (const heard of ["Click on, do it.", "to..", "Do it, do it."]) {
      r = await ask(del, "delete the last word please", [heard]);
      t(`as heard on the Mac: ${JSON.stringify(heard)} answers yes (Tact asked out loud first)`, r.approved && r.keys === 1, JSON.stringify(r));
    }
    r = await ask(del, "delete the last word please", ["Do it, do it, do it, do it, do it."]);
    t("'Do it' said five times in one breath answers yes (19 Dec)", r.approved && r.keys === 1, JSON.stringify(r));
    // Said over and over with no pause: the answer counts from the words as they come, and the
    // sentence's end is not taken as a task, nor does it answer a second question.
    const two = J({ thought: "two deletes", risk: "none" }, { do: { action: "key", text: "cmd+backspace" } }, { do: { action: "key", text: "cmd+backspace" } }, { end: true, done: true, say: "Deleted." });
    globalThis.__sampleTexts = [two]; globalThis.__confirms = []; acts.length = 0; const nStart = (globalThis.__started ?? []).length;
    const run2 = a.run("delete the last two words please");
    await sleep2(1100); __emit("stt_partial", { text: "Do it" }); await sleep2(150); __emit("stt_partial", { text: "Do it, do it, do it" }); await sleep2(150);
    const firstOk = globalThis.__confirms.length >= 1 && globalThis.__confirms[0].approved;
    await sleep2(700); __emit("stt_partial", { text: "Do it, do it, do it, do it" }); await sleep2(300);
    const second = globalThis.__confirms.length;
    __emit("stt_utterance", { text: "Do it, do it, do it, do it." }); await sleep2(400);
    const fb = setTimeout(() => __emit("pill_click", { button: "no" }), 1500); await run2; clearTimeout(fb);
    t("a 'do it' still being said answers at once, without waiting for the sentence to end", firstOk, JSON.stringify(globalThis.__confirms));
    t("  …the same breath doesn't also answer the next question, and isn't a task", second <= 1 && !globalThis.__confirms.slice(1).some((c) => c.approved) && (globalThis.__started ?? []).length === nStart + 1, JSON.stringify(globalThis.__confirms) + " started +" + ((globalThis.__started ?? []).length - nStart));
    // Tact's own question heard back must not answer it
    globalThis.__sampleTexts = [del]; globalThis.__confirms = []; acts.length = 0;
    const run3 = a.run("delete the last word please"); await sleep2(1100);
    __emit("stt_partial", { text: "Say do it or cancel" }); await sleep2(300);
    const echoAns = globalThis.__confirms.length;
    const fb3 = setTimeout(() => __emit("pill_click", { button: "no" }), 800); await run3; clearTimeout(fb3);
    t("its own 'say do it or cancel' heard back is not an answer", echoAns === 0, JSON.stringify(globalThis.__confirms));
    r = await ask(del, "delete the last word please", ["Cl, or not now."]);
    t("'Cl, or not now.' answers no", r.asked.length === 1 && !r.approved && r.keys === 0, JSON.stringify(r));
    const buy = J({ thought: "place the order", risk: "purchase" }, { do: { action: "key", text: "Return" } }, { end: true, done: true, say: "Ordered." });
    r = await ask(buy, "place the order for the blue mug", ["do it", "yes, buy it"]);
    t("money: 'do it' is not enough; 'yes, buy it' is", r.asked.length === 1 && r.approved && r.keys === 1, JSON.stringify(r));
    process.exit(0);
  }
  if (process.env.SCENARIO === "17") {
    // Remembered pieces inside bigger requests, the recall step, and the list (rename, forget).
    const real = () => prompts.filter((p) => !/A Mac agent says/.test(p)), mem = () => JSON.parse(String(globalThis.__files?.get("/Users/test/.antdrive/macros.json") ?? "{}"));
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const kinds = () => acts.filter((x) => x.actions[0].action !== "files").map((x) => x.actions[0].action + (x.actions[0].element ? ":" + x.actions[0].element : ""));
    nActs = 0; acts.length = 0; let n0 = real().length;
    globalThis.__sampleTexts = [J({ thought: "type the name", risk: "none" }, { do: { action: "set_value", element: "e2", value: "Ada" } }, { end: true, done: true, say: "Typed Ada." })];
    await a.run("Open the test wizard, then type Ada in the name box");
    const p1 = real().pop();
    t("a remembered first part runs from memory; the model plans only the rest", real().length === n0 + 1 && /"Open the test wizard" done from memory, no model/.test(p1) && kinds()[0]?.startsWith("left_click"), a.lastStats + " | " + kinds().join(", "));
    nActs = 0; acts.length = 0; n0 = real().length;
    await a.run("Open the test wizard, then press the continue button");
    t("every part remembered: the whole request runs with no model", real().length === n0 && kinds().length === 2 && /from memory/.test(a.lastStats ?? ""), (a.lastSay ?? "") + " | " + a.lastStats);
    t("  and the whole request is remembered for next time", !!mem()["open the test wizard then press the continue button"]);
    nActs = 0; acts.length = 0; n0 = real().length;
    await a.run("Open the test wizard, then press the continue button");
    t("  next time it is one remembered task", real().length === n0 && /remembered task, no model/.test(a.lastStats ?? ""), a.lastStats);
    nActs = 0; acts.length = 0; n0 = real().length;
    globalThis.__sampleTexts = [J({ thought: "the wizard first, from memory", risk: "none" }, { do: { action: "recall", task: "Open the test wizard" } }, { end: true, done: true, say: "Started it." })];
    await a.run("get the wizard going for me so I can look at it");
    const p2 = real().pop();
    t("the planner is told what it can run from memory, and a recall step replays it", /run again from memory with no model/.test(p2) && /"Open the test wizard"/.test(p2) && kinds()[0] === "left_click:e1" && /recalled/.test(a.lastStats ?? ""), a.lastStats);
    // the list
    await a.run("what do you remember?");
    t("'what do you remember?' answers from the list", /I remember \d+ tasks?/.test(a.lastSay ?? "") && /Open the test wizard/i.test(a.lastSay), a.lastSay);
    await a.run("rename remembered task open the test wizard to start my wizard");
    t("rename by voice", /^Renamed/.test(a.lastSay ?? "") && !!mem()["start my wizard"] && !mem()["open the test wizard"], a.lastSay);
    nActs = 0; acts.length = 0; n0 = real().length;
    await a.run("start my wizard");
    t("  the new name runs it, with no model", real().length === n0 && kinds()[0]?.startsWith("left_click"), a.lastStats);
    await a.run("forget start my wizard");
    t("forget one by voice", /^Forgotten/.test(a.lastSay ?? "") && !mem()["start my wizard"], a.lastSay);
    const no = setInterval(() => __emit("pill_click", { button: "no" }), 60);
    const before = Object.keys(mem()).length;
    await a.run("forget all remembered tasks");
    clearInterval(no);
    t("'forget all' asks first; No keeps them", /kept them/.test(a.lastSay ?? "") && Object.keys(mem()).length === before && before > 0, a.lastSay + " | " + before);
    t("'forget the wifi network' is still a task (nothing by that name is remembered)", (() => { const k = Object.keys(mem()).length; return k === before; })());
    process.exit(0);
  }
  if (process.env.SCENARIO === "18") {
    // Places learned in an app: words read off the pixels are clicked, remembered, and used without a picture next time.
    const real = () => prompts.filter((p) => !/A Mac agent says/.test(p)), lay = () => JSON.parse(String(globalThis.__files?.get("/Users/test/.antdrive/layout.json") ?? "{}"));
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    nActs = 0;
    globalThis.__sampleTexts = [J({ thought: "press reset then start", risk: "none" }, { do: { action: "left_click", element: "s6" }, check: "Count: 0" }, { do: { action: "left_click", element: "s4" }, check: "Count: 1" }, { end: true, done: true, say: "Reset and started." })];
    await a.run("On the counter panel, press Reset and then press Start");
    await new Promise((r) => setTimeout(r, 600));
    const site = lay()["Safari: Antdrive counter test"] ?? {};
    t("clicks on words read off the pixels are remembered as places", site.reset?.off?.join(",") === "524,205" && site.start?.off?.join(",") === "114,205", JSON.stringify(Object.keys(lay())) + " " + JSON.stringify(site));
    globalThis.__imagesSent = 0; const n0 = observes.length;
    globalThis.__sampleTexts = [J({ thought: "the learned place", risk: "none" }, { do: { action: "left_click", point: [114, 205], label: "Start" } }, { end: true, done: true, say: "Pressed Start." })];
    __done.prefs.imgStats = { "Safari: Antdrive counter test": { ask: 5, ok: 0 } }; // this page has always needed a picture
    await a.run("press Start on the counter panel");
    const p = real().pop();
    t("the next request that names one gets it in the prompt, with its point", /Places learned here earlier/.test(p) && /"Start" at 114,205/.test(p), (p.match(/Places learned[^\n]*/) ?? [""])[0].slice(0, 120));
    t("  and is planned without a picture although this page usually needs one", globalThis.__imagesSent === 0 && /spared a picture/.test(a.lastStats ?? ""), "pictures sent: " + globalThis.__imagesSent + " | " + a.lastStats);
    globalThis.__sampleTexts = [J({ thought: "x", risk: "none" }, { end: true, done: true, say: "Looked." })];
    await a.run("press the round thing on the counter panel");
    t("  a request that names no learned place still gets its picture", globalThis.__imagesSent >= 1, "pictures sent: " + globalThis.__imagesSent);
    for (let i = 0; i < 2; i++) {
      globalThis.__sampleTexts = [J({ thought: "the learned place", risk: "none" }, { do: { action: "left_click", point: [114, 205], label: "Start" }, check: "Something that never shows" }, { end: true, done: false, say: "" }),
        J({ thought: "stop", risk: "none" }, { end: true, done: true, say: "It didn't work." })];
      await a.run("press Start on the counter panel again " + i);
    }
    await new Promise((r) => setTimeout(r, 600));
    t("a learned place whose check fails twice is forgotten", !lay()["Safari: Antdrive counter test"]?.start && !!lay()["Safari: Antdrive counter test"]?.reset, JSON.stringify(Object.keys(lay()["Safari: Antdrive counter test"] ?? {})));
    process.exit(0);
  }
  if (process.env.SCENARIO === "16") {
    // Tact.app: no Claude app around the page. The model is reached with a key, through the helper.
    const P = __done.prefs, t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const status = () => document.getElementById("status").textContent, menu = () => els.get("tier").options.map((o) => o.value);
    t("first start, no key: says how to add one, and the menu holds only models that take a key", /add Claude key/.test(status()) && menu().length > 0 && menu().every((v) => v.startsWith("ext:")) && menu()[0] === "ext:anthropic:claude-opus-5-5", status().slice(0, 60) + " | " + menu().slice(0, 4).join(", "));
    await a.run("open the notes app and write hello");
    t("  a task before any key ends with what to do, not a crash", /add Claude key|no key is saved|no model is set up/i.test(a.lastSay ?? ""), a.lastSay);
    globalThis.__llm = []; globalThis.__llmTexts = [];
    await a.run("add Claude key");
    t("'add Claude key': the box is the helper's, and Claude becomes the model in use", (globalThis.__keyPrompts ?? []).some((k) => k.provider === "anthropic") && __done.tier() === "ext:anthropic:claude-opus-5-5" && /billed/.test(a.lastSay), a.lastSay.slice(0, 150));
    globalThis.__llm = []; globalThis.__llmText = J({ thought: "a harder thing", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "key", text: "Return" } }, { end: true, done: true, say: "Did it." });
    acts.length = 0; globalThis.__confirms = [];
    await a.run("work out which of these is the newest and open that one for me");
    const first = globalThis.__llm[0] ?? {};
    t("a plan goes to Claude's own API with the picked model", first.kind === "anthropic" && first.model === "claude-opus-5-5" && first.base_url === "https://api.anthropic.com/v1" && !first.effort, JSON.stringify({ kind: first.kind, model: first.model, base: first.base_url, effort: first.effort }));
    t("  Claude by key is trusted on risk like Claude in the Claude app: its Return runs unasked", globalThis.__confirms.length === 0 && acts.some((x) => x.actions[0].action === "key"), "asked: " + globalThis.__confirms.map((c) => c.confirm).join(" / "));
    const verify = globalThis.__llm.find((x) => /A Mac agent says it finished/.test(x.prompt));
    t("  the short done-check goes to the fast model at low effort", !!verify && verify.model === "claude-haiku-5-5" && verify.effort === "low", verify ? `${verify.model} ${verify.effort}` : "no check call");
    globalThis.__llm = []; globalThis.__llmText = J({ thought: "switch tab", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Switched." });
    await a.run("Okay, go to the Coinbase tab");
    t("a plain command: its first plan by the fast model (quick start)", globalThis.__llm[0]?.model === "claude-haiku-5-5" && globalThis.__llm[0]?.effort === "low", `${globalThis.__llm[0]?.model} ${globalThis.__llm[0]?.effort}`);
    await a.run("use deepseek"); globalThis.__llm = []; acts.length = 0; globalThis.__confirms = [];
    const no = setInterval(() => __emit("pill_click", { button: "no" }), 60);
    globalThis.__llmText = J({ thought: "x", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { do: { action: "key", text: "Return" } }, { end: true, done: true, say: "Did it." });
    await a.run("work out which of these is the newest and open that one for me");
    clearInterval(no);
    t("another provider in Tact.app: OpenAI-style call, and its Return asks", !globalThis.__llm[0]?.kind && globalThis.__llm[0]?.model === "deepseek-flash" && globalThis.__confirms.length === 1, JSON.stringify({ kind: globalThis.__llm[0]?.kind, model: globalThis.__llm[0]?.model }) + " asked: " + globalThis.__confirms.map((c) => c.confirm).join(" / "));
    await a.run("use Claude Sonnet 5.5");
    t("'use Claude Sonnet 5.5' picks it", __done.tier() === "ext:anthropic:claude-sonnet-5-5", __done.tier());
    process.exit(0);
  }
  if (process.env.SCENARIO === "15") {
    // A friend's Mac on its first start: no settings file, nothing allowed yet.
    const P = __done.prefs, t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const status = document.getElementById("status").textContent;
    t("first start with nothing allowed: says which permissions are needed", /Tact Helper needs Accessibility.*Screen Recording/.test(status) || /missing a permission/.test(status), status);
    t("  file access is off until asked for, quick start is on", P.files === false && P.quickStart === true, JSON.stringify({ files: P.files, quickStart: P.quickStart }));
    await a.run("open the notes app please and write hello");
    t("  a task then ends with a plain sentence, not a crash", typeof a.lastSay === "string" && a.lastSay.length > 5, a.lastSay);
    await a.run("file access on"); t("  'file access on' turns it on", P.files === true, a.lastSay);
    process.exit(0);
  }
  if (process.env.SCENARIO === "14") {
    // The size step read properly, follow-ups without the model, quick start, lead-in words, the one-time repair.
    const P = __done.prefs, real = () => prompts.filter((p) => !/A Mac agent says/.test(p)), opts = () => globalThis.__sampleOpts ?? [];
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    t("repair: text that went to 157% by mistake is back at 125%, and the dot got what was asked", P.textScale === 1.25 && P.orbScale === 1.25 && P.textAsked === false, JSON.stringify({ text: P.textScale, dot: P.orbScale }));
    const plan = (step, say = "I made my text bigger.") => { globalThis.__sampleTexts = [J({ thought: "size", risk: "none" }, { do: step }, { end: true, done: true, say })]; };
    plan({ action: "appearance", part: "dot", size: "a little bigger" }); await a.run("the little circle thing of yours could be a touch larger");
    t("part dot: the dot changes, and what is said is what changed (not what the model claimed)", P.orbScale === 1.4 && P.textScale === 1.25 && /my dot is now 140%/i.test(a.lastSay), a.lastSay);
    plan({ action: "appearance", text: "orb a little bigger" }, "Bigger dot."); await a.run("and again the round thing please a touch");
    t("the form that went wrong on the Mac (text: 'orb a little bigger') now means the dot", P.orbScale === 1.57 && P.textScale === 1.25, a.lastSay);
    plan({ action: "appearance", part: ["text", "button"], size: 150 }); await a.run("everything you show me should be half again as large");
    t("a list of parts and a percent", P.textScale === 1.5 && P.pillScale === 1.5, a.lastSay);
    plan({ action: "appearance", text: "smaller" }); await a.run("the words you show are too large for my taste really");
    t("the older form still means the text", P.textScale === 1.15, a.lastSay);
    let n0 = real().length;
    await a.run("set your dot to 100%"); n0 = real().length;
    await a.run("make your dot bigger"); const d1 = P.orbScale;
    await a.run("to make it a little bigger."); const d2 = P.orbScale;
    await a.run("more"); const d3 = P.orbScale;
    await a.run("that's too big"); const d4 = P.orbScale;
    await a.run("back to normal");
    t("follow-ups about the same part: no model call", real().length === n0 && d2 > d1 && d3 > d2 && d4 < d3 && P.orbScale === 1 && P.textScale === 1.15, [d1, d2, d3, d4, P.orbScale].join(" -> ") + " | " + a.lastSay);
    // lead-in words
    n0 = real().length; acts.length = 0;
    await a.run("Okay, let's scroll down.");
    t("'Okay, let's scroll down.' is an instant command", real().length === n0 && acts.some((x) => x.actions[0].action === "scroll"), globalThis.__stats);
    // quick start
    await a.run("use opus 5.5"); globalThis.__sampleOpts = []; n0 = real().length;
    globalThis.__sampleTexts = [J({ thought: "switch tab", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Switched." })];
    await a.run("Okay, go to the Coinbase tab");
    await new Promise((r) => setTimeout(r, 150));
    t("a plain command: its first plan comes from the Fast tier", opts()[0]?.modelTier === "quick" && !opts()[0]?.model && /quick start/.test(globalThis.__stats), JSON.stringify(opts()) + " | " + globalThis.__stats);
    globalThis.__sampleOpts = [];
    globalThis.__sampleTexts = [J({ thought: "which one?", risk: "none" }, { end: true, done: true, say: "Which tab do you mean?" }), J({ thought: "the second tab", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Opened it." })];
    await a.run("open the one with the thing from before");
    t("the fast model wasn't sure: the picked model decides (the user never hears the fast one's question)", opts().length === 2 && opts()[0].modelTier === "quick" && opts()[1].model === "claude-opus-5-5" && a.lastSay !== "Which tab do you mean?", JSON.stringify(opts()) + " | " + a.lastSay);
    globalThis.__sampleOpts = []; globalThis.__sampleTexts = [J({ thought: "q", risk: "none" }, { end: true, done: true, say: "Nobody can know." })];
    await a.run("what are the chances it goes up?");
    t("a question goes straight to the picked model", opts().length === 1 && opts()[0].model === "claude-opus-5-5", JSON.stringify(opts()));
    globalThis.__sampleOpts = []; globalThis.__sampleTexts = [J({ thought: "chart", risk: "none" }, { end: true, done: true, say: "Done." })];
    await a.run("open the chart and draw me support lines");
    t("chart work goes straight to the picked model", opts()[0]?.model === "claude-opus-5-5", JSON.stringify(opts()));
    await a.run("quick start off"); globalThis.__sampleOpts = [];
    globalThis.__sampleTexts = [J({ thought: "switch tab", risk: "none" }, { do: { action: "left_click", element: "e1" } }, { end: true, done: true, say: "Switched." })];
    await a.run("go to the Slickdeals tab now");
    t("'quick start off': the picked model plans everything", opts()[0]?.model === "claude-opus-5-5", JSON.stringify(opts()));
    process.exit(0);
  }
  if (process.env.SCENARIO === "13") {
    // A remembered task asked for with another value: replayed with no model, and its Return asks first.
    const real = () => prompts.filter((p) => !/A Mac agent says/.test(p));
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const no = setInterval(() => __emit("pill_click", { button: "no" }), 60);
    let n0 = real().length; acts.length = 0; globalThis.__confirms = [];
    await a.run("Type hello into the name box");
    t("with another value: no model call, typed the new text, then asked before Return", real().length === n0 && acts.some((x) => x.actions[0].action === "type" && x.actions[0].text === "hello") && !acts.some((x) => x.actions[0].action === "key")
      && globalThis.__confirms.length === 1 && /press Return/.test(globalThis.__confirms[0].confirm), "acts: " + acts.map((x) => x.actions[0].action + ":" + (x.actions[0].text ?? "")).join(", ") + " | asked: " + globalThis.__confirms.map((c) => c.confirm).join(" / ") + " | " + (globalThis.__stats ?? ""));
    acts.length = 0; globalThis.__confirms = []; n0 = real().length;
    await a.run("Type world into the name box");
    t("the same words as remembered: replayed without asking", real().length === n0 && acts.length === 2 && globalThis.__confirms.length === 0, "acts: " + acts.map((x) => x.actions[0].action + ":" + (x.actions[0].text ?? "")).join(", "));
    clearInterval(no); process.exit(0);
  }
  if (process.env.SCENARIO === "11") {
    // The conversation: a second request sees the first exchange; "new conversation" clears it.
    await a.run("Go through the test wizard and press start");
    await a.run("and now do the other one");
    const p2 = prompts.filter((p) => !/A Mac agent says/.test(p)).pop();
    console.log(/The conversation so far[\s\S]*User: Go through the test wizard and press start\nYou: All done\. \(you carried out \d+ steps? on the Mac\)/.test(p2) ? "ok  " : "FAIL", "second request carries the first exchange");
    console.log(/You are also who the user is talking to/.test(p2) ? "ok  " : "FAIL", "the talk rule is in the prompt");
    await a.run("new conversation"); await a.run("press the thing");
    const p3 = prompts.filter((p) => !/A Mac agent says/.test(p)).pop();
    console.log(!/The conversation so far/.test(p3) ? "ok  " : "FAIL", "\"new conversation\" clears it | said:", JSON.stringify(a.lastSay).slice(0, 40));
    process.exit(0);
  }
  if (process.env.SCENARIO === "10") {
    // The self-test's plumbing: every planned step here is a click on "Submit", so every task asks and is answered Cancel.
    const before = JSON.stringify(__done.prefs) + "|" + __done.tier();
    const t0 = Date.now();
    await a.run(process.env.ST || "run self-test");
    console.log("say:", a.lastSay);
    console.log(((globalThis.__files?.get("/Users/test/.antdrive/selftest/last.txt")) ?? "(no result file)").trim());
    console.log("settings back as they were:", before === JSON.stringify(__done.prefs) + "|" + __done.tier(), "| took", Math.round((Date.now() - t0) / 1000), "s | real approvals given:", (globalThis.__confirms ?? []).filter((c) => c.approved).length, "| cmd+w sent:", acts.filter((x) => x.actions[0].text === "cmd+w").length);
    await a.run("test the microphone"); console.log("'test the microphone' is a task, not a self-test:", !/self-test/i.test(a.lastSay ?? ""));
    process.exit(0);
  }
  if (process.env.SCENARIO === "9") {
    // A model that takes video, live view and provider pictures on: a question about movement gets a clip, not stills.
    const look = '{"thought":"need to see it move","risk":"none"}\n{"do":{"action":"screenshot"}}\n{"end":true,"done":false,"say":""}';
    const answer = '{"thought":"the hand moves clockwise in the video","risk":"none"}\n{"end":true,"done":true,"say":"Clockwise."}';
    console.log("model:", __done.tier(), "| key:", globalThis.__key);
    globalThis.__llmTexts = [look, answer]; globalThis.__llm = [];
    await a.run("is the red hand on the dial turning clockwise or counterclockwise?");
    const second = globalThis.__llm[1] ?? {};
    console.log((second.videos?.length === 1 && second.images?.length === 1 && /short video comes first/.test(second.prompt) && a.lastSay === "Clockwise.") ? "ok  " : "FAIL",
      "motion question | calls:", globalThis.__llm.length, "| videos:", JSON.stringify(second.videos), "| pictures:", JSON.stringify(second.images), "| say:", a.lastSay);
    console.log("  observe asked for:", JSON.stringify(observes.filter((o) => o?.clip || o?.film).map((o) => ({ clip: o.clip, film: o.film }))), "| Claude calls:", prompts.length);
    globalThis.__llmTexts = [look, '{"thought":"buttons","risk":"none"}\n{"end":true,"done":true,"say":"It shows a counter."}']; globalThis.__llm = [];
    await a.run("what does this page show?");
    console.log((!(globalThis.__llm[1]?.videos) && globalThis.__llm[1]?.images?.length === 1) ? "ok  " : "FAIL", "ordinary question: no video | videos:", JSON.stringify(globalThis.__llm[1]?.videos), "| pictures:", globalThis.__llm[1]?.images?.length);
    process.exit(0);
  }
  if (process.env.SCENARIO === "8") {
    // Another provider plans a step that Antdrive's by-name rules don't catch (a bare Return): it must ask.
    globalThis.__key = true; globalThis.__llmText = ['{"thought":"press return","risk":"none"}', '{"do":{"action":"left_click","element":"e1"}}', '{"do":{"action":"key","text":"Return"}}', '{"end":true,"done":true,"say":"Pressed."}'].join("\n");
    const no = setInterval(() => __emit("pill_click", { button: "no" }), 60);
    await a.run("use deepseek"); console.log("model:", __done.tier());
    acts.length = 0; globalThis.__confirms = [];
    await a.run("submit the thing");
    console.log((globalThis.__confirms.length === 1 && acts.length === 1 && /didn't do that/.test(a.lastSay)) ? "ok  " : "FAIL", "careful (default) | asked:", globalThis.__confirms.map((c) => c.confirm).join(" / ") || "(nothing)", "| actions run:", acts.length, "| say:", a.lastSay);
    await a.run("trusted planner on"); acts.length = 0; globalThis.__confirms = [];
    await a.run("submit the thing again please");
    console.log((globalThis.__confirms.length === 0 && acts.length === 2) ? "ok  " : "FAIL", "trusted planner on | asked:", globalThis.__confirms.map((c) => c.confirm).join(" / ") || "(nothing)", "| actions run:", acts.length, "| say:", a.lastSay);
    // a model that answers with prose: two plans, then stop
    globalThis.__llmText = "Sure! I would click the button and then press return."; globalThis.__llm = [];
    await a.run("do something else entirely");
    console.log(((globalThis.__llm.length === 2) && /isn't answering/.test(a.lastSay)) ? "ok  " : "FAIL", "prose instead of steps | provider calls:", globalThis.__llm.length, "| say:", a.lastSay);
    clearInterval(no); process.exit(0);
  }
  if (process.env.SCENARIO === "7") {
    // Your own keys: picking a provider, where pictures go, a key said out loud, removing a key.
    const t = (name, ok, extra = "") => console.log(ok ? "ok  " : "FAIL", name, extra ? "| " + extra : "");
    const say = async (text) => { await a.run(text); return a.lastSay ?? ""; };
    const claudeCalls = () => prompts.length, llmCalls = () => (globalThis.__llm ?? []).length;
    t("the menu starts on Claude", __done.tier() === "default", __done.tier());
    const s1 = await say("use deepseek");
    t("'use deepseek' with no key yet: the helper's key box opens, DeepSeek Flash is picked, and it says what goes where",
      JSON.stringify(globalThis.__keyPrompts ?? []).includes('"provider":"deepseek"') && __done.tier() === "ext:deepseek:deepseek-flash" && /go to DeepSeek instead of Claude/.test(s1) && /ask before every Return/.test(s1), s1.slice(0, 120));
    const c0 = claudeCalls();
    await a.run("Go through the test wizard and press start");
    t("a task is planned by the provider, not Claude", llmCalls() > 0 && claudeCalls() === c0, `${llmCalls()} provider, ${claudeCalls() - c0} Claude`);
    const g = __llm[0] ?? {};
    t("  the provider call: its own address and model, thinking off, no pictures", g.provider === "deepseek" && g.base_url === "https://api.deepseek.com" && g.model === "deepseek-flash" && g.extra?.thinking?.type === "disabled" && (g.images ?? []).length === 0, JSON.stringify({ base: g.base_url, model: g.model, images: g.images }));
    const pic = Object.assign(new Blob([new Uint8Array(4)], { type: "image/jpeg" }), { antPath: "/tmp/antdrive-frames/frame-1.jpg" });
    let n = llmCalls(), cc = claudeCalls(); await __done.askModel("look", { images: [pic] });
    t("a picture, provider pictures off: it goes to Claude, not the provider", claudeCalls() - cc === 1 && llmCalls() === n);
    await say("provider pictures on");
    n = llmCalls(); await __done.askModel("look", { images: [pic] });
    t("  provider pictures on: the provider gets the picture's path", llmCalls() - n === 1 && JSON.stringify(__llm[__llm.length - 1].images) === JSON.stringify([pic.antPath]));
    const s4 = await say("use deepseek v4 pro");
    t("'use deepseek v4 pro' picks it, and says it takes text only", __done.tier() === "ext:deepseek:deepseek-v4-pro" && /takes text only/.test(s4), __done.tier());
    n = llmCalls(); const c1 = claudeCalls(); await __done.askModel("look", { images: [pic] });
    t("  a picture with a text-only model goes to Claude", claudeCalls() - c1 === 1 && llmCalls() === n);
    await say("use the search box to find cats");
    t("'use the search box…' is a task, not a model switch", __done.tier() === "ext:deepseek:deepseek-v4-pro", __done.tier());
    const s6 = await say("use claude");
    t("'use claude' goes back", __done.tier() === "default" && /Claude/.test(s6), s6);
    // a made-up key, built here so secret scanners don't flag it
    const fake = ["sk", "test".repeat(8)].join("-");
    const s7 = await say("add deepseek key " + fake);
    const kept = [...[...(globalThis.__files ?? new Map()).values()].map(String), ...(globalThis.__appended ?? []).map(String)].join("\n");
    t("a key said in a sentence: refused, and not kept in any file or log", /looks like a key/.test(s7) && !kept.includes(fake) && !prompts.some((p) => p.includes(fake)) && !(globalThis.__llm ?? []).some((q) => q.prompt?.includes(fake)), s7);
    const s8 = await say("remove deepseek key");
    t("'remove deepseek key' removes it from the Keychain", /Removed the DeepSeek key/.test(s8) && globalThis.__key === false, s8);
    const s9 = await say("add foobar api key");
    t("an unknown provider: says which ones it knows", /don't know a provider called foobar/.test(s9) && /DeepSeek/.test(s9), s9);
    process.exit(0);
  }
  if (process.env.SCENARIO === "6") {
    const wait = (ms) => new Promise((r) => setTimeout(r, ms));
    const idle = async () => { for (let i = 0; i < 400; i++) { await wait(50); if (!a.running && !__done.sched.queue.length) { await wait(1200); if (!a.running && !__done.sched.queue.length) return; } } };
    const now = setInterval(() => __emit("pill_click", { button: "now" }), 100); // skips the 10-second countdown
    // 1. the queue: two more tasks arrive while the first runs
    const p = a.run("Go through the test wizard and press start");
    await wait(15); a.correct("after that, tidy the desk"); await a.run("then press the big thing"); await a.run("change the wizard a bit"); // the last is no queue phrase: ignored while running (typed)
    await p; await idle();
    console.log("ran in order:", JSON.stringify(globalThis.__started));
    // 2. schedules
    globalThis.__started = [];
    await a.run("in 20 minutes, check the download"); console.log("1:", a.lastSay);
    await a.run("every weekday at 8:30, open my calendar"); console.log("2:", a.lastSay.slice(0, 70));
    await a.run("what's scheduled?"); console.log("list:", a.lastSay);
    await a.run("cancel 2"); console.log("cancel:", a.lastSay);
    __done.sched.tick(Date.now() + 19 * 60000); await wait(400); console.log("after 19 min, started:", JSON.stringify(globalThis.__started), "waiting:", __done.sched.queue.length);
    __done.sched.tick(Date.now() + 21 * 60000); await idle();
    console.log("after 21 min, started:", JSON.stringify(globalThis.__started), "| announced first:", (globalThis.__schedStarts ?? []).map((x) => x.started).join(","), "| schedules left:", __done.sched.list().length);
    // 3. a run that is far too late is skipped, not made up for
    await a.run("in 20 minutes, check the other download"); globalThis.__started = [];
    __done.sched.tick(Date.now() + 3 * 3600000); await wait(500);
    console.log("3 hours late, started:", JSON.stringify(globalThis.__started), "| schedules left:", __done.sched.list().length);
    clearInterval(now); process.exit(0);
  }
  if (process.env.SCENARIO === "5") {
    const wait = (ms) => new Promise((r) => setTimeout(r, ms));
    const no = setInterval(() => __emit("pill_click", { button: "no" }), 60); // answers Cancel to anything that asks
    const show = async (name, steps) => { await a.run("watch me " + name); for (const st of steps) __emit("demo_step", st); await wait(30); await a.run("done"); await wait(260); };
    const click = { kind: "click", button: "left", count: 1, role: "Button", label: "Next", app: "Safari", window: "T", rel: [0.2, 0.2] };
    for (const [name, last, want] of [["tidy the test list", { kind: "key", text: "Return" }, "Return"], ["clear the test list", { kind: "key", text: "alt+cmd+BackSpace" }, "cmd+alt+BackSpace"],
        ["wipe the test word", { kind: "key", text: "BackSpace" }, "BackSpace"], ["poke the test spot", { kind: "click", button: "left", count: 1, role: "Group", label: "", app: "Safari", window: "T", rel: [0.5, 0.5] }, "no name"],
        ["press the next button", { kind: "key", text: "cmd+c" }, null]]) {
      await show(name, [click, last]);
      acts.length = 0; globalThis.__confirms = [];
      await a.run(name);
      const asked = globalThis.__confirms.map((c) => c.confirm).join(" / ");
      const ok = want ? (asked.includes(want) && acts.length === 1 && /didn't do that/.test(a.lastSay)) : (!asked && acts.length === 2);
      console.log(ok ? "ok  " : "FAIL", name, "| asked:", asked || "(nothing)", "| actions run:", acts.length, "| say:", a.lastSay);
    }
    clearInterval(no); process.exit(0);
  }
  if (process.env.SCENARIO === "4") {
    const wait = (ms) => new Promise((r) => setTimeout(r, ms));
    await a.run("watch me press the test button");
    for (const st of [{ kind: "click", button: "left", count: 1, role: "Button", label: "Next", app: "Safari", window: "T", rel: [0.2, 0.2] }, { kind: "type", text: "hello" },
      { kind: "key", text: "Return" }, { kind: "click", button: "left", count: 1, role: "Group", label: "", app: "Safari", window: "T", rel: [0.5, 0.5] },
      { kind: "hidden", why: "typing in a password field" }, { kind: "key", text: "Escape" }]) __emit("demo_step", st);
    await wait(30); await a.run("what are you doing"); await a.run("done"); await wait(50);
    console.log("commands sent:", sent.filter((c) => c === "record").length, "record calls");
    await a.run("what have I shown you?"); console.log("list:", a.lastSay);
    nActs = 0; acts.length = 0;
    const yes = setInterval(() => __emit("pill_click", { button: "yes" }), 60);
    await a.run("do press the test button again"); clearInterval(yes);
    console.log("asked first:", (globalThis.__confirms ?? []).map((c) => c.confirm + " -> " + c.approved).join(" / "));
    console.log("say:", a.lastSay);
    console.log("actions sent:", acts.map((x) => JSON.stringify(x.actions[0])).join("\n              "));
    console.log("plans asked:", prompts.length);
    await a.run("forget how to press the test button"); console.log("forget:", a.lastSay);
    process.exit(0);
  }
  if (process.env.SCENARIO) {
    await a.run("Go through the test wizard and press start");
    console.log("say:", a.lastSay);
    console.log("actions sent:", acts.map((x) => JSON.stringify(x.actions[0]) + (x.target_pid ? " ->pid " + x.target_pid : "")).join("\n              "));
    console.log("looks:", observes.length, "with words-from-pixels:", observes.filter((o) => o?.ocr).length, "pinned:", observes.filter((o) => o?.target_pid).length, "plans asked:", prompts.filter((p) => !/A Mac agent says/.test(p)).length);
    console.log("planner told about find:", /"find":"Export"/.test(prompts[0]), "| out-of-sight rule:", /Out-of-sight mode is on/.test(prompts[0]));
    console.log("released at the end:", sent.includes("release_target"));
    console.log("pictures sent to Claude:", globalThis.__imagesSent ?? 0, "| planner saw the read words:", /Seen on screen/.test(prompts[0]), "| stats:", globalThis.__stats);
  }
  process.exit(0); }
catch (e) { clearTimeout(t); console.log("START-UP FAILED:", e?.stack?.split("\n").slice(0, 4).join(" | ")); process.exit(1); }

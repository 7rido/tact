// A stand-in for Google's chrome-devtools-mcp (stdio MCP), for tests/chrome_probe.py: two made-up tabs,
// a made-up sign-up form (name, email, password, one-time code, a city field in an embedded frame,
// a terms box, Create account) and a link to another site. It answers in the real server's text
// formats (read from version 1.17.0) and writes every call it gets, and its own command line, to
// $TMPDIR/chrome-standin-calls.jsonl so the probe can check what the helper asked for.
import fs from "node:fs";
import path from "node:path";
import readline from "node:readline";

const LOG = path.join(process.env.TMPDIR || "/tmp", "chrome-standin-calls.jsonl");
const rec = (o) => fs.appendFileSync(LOG, JSON.stringify(o) + "\n");
rec({ argv: process.argv.slice(2), env: Object.keys(process.env).sort() });

const pages = [
  { id: 1, title: "Other tab: SECRET-TAB-TITLE", url: "https://private.example.org/inbox" },
  { id: 2, title: "Example sign-up", url: "https://signup.example.com/join" },
];
// uid -> field. type/ac are what the page's DOM would say; value is what the user (or a fill) put there.
const f = {
  "1_4": { role: "textbox", name: "Full name", type: "text", ac: "name", value: "" },
  "1_7": { role: "textbox", name: "Email", type: "email", ac: "email", value: "old@example.com" },
  "1_10": { role: "textbox", name: "Choose a secret", type: "password", ac: "new-password", value: "" },
  "1_13": { role: "textbox", name: "Code from your phone", type: "text", ac: "one-time-code", value: "" },
  "1_15": { role: "checkbox", name: "I agree to the terms", checked: false },
  "1_19": { role: "textbox", name: "City", type: "text", ac: "address-level2", value: "", frame: true },
};
let moved = false;
const q = (s) => JSON.stringify(s);
function snapshot() {
  if (moved) return `## Latest page snapshot\nuid=2_0 RootWebArea "Elsewhere" url="https://elsewhere.example.net/"\n  uid=2_1 heading "Somewhere else" level="1"\n`;
  const fl = (u, ind) => {
    const x = f[u];
    if (x.role === "checkbox") return `${ind}uid=${u} checkbox ${q(x.name)}${x.checked ? " checked" : ""}\n`;
    return `${ind}uid=${u} textbox ${q(x.name)}${x.value ? ` value=${q(x.value)}` : ""}\n`;
  };
  return "## Latest page snapshot\n" +
    `uid=1_0 RootWebArea "Example sign-up" url="https://signup.example.com/join"\n` +
    `  uid=1_1 heading "Join the Example Club" level="1"\n  uid=1_2 form\n` +
    `    uid=1_3 "Full name "\n` + fl("1_4", "    ") + `    uid=1_6 "Email "\n` + fl("1_7", "    ") +
    `    uid=1_9 "Choose a secret "\n` + fl("1_10", "    ") + `    uid=1_12 "Code "\n` + fl("1_13", "    ") + fl("1_15", "    ") +
    `    uid=1_16 button "Create account"\n    uid=1_17 link "Go elsewhere"\n` +
    `  uid=1_18 Iframe "extra"\n    uid=1_20 RootWebArea url="https://signup.example.com/frame"\n      uid=1_21 "City "\n` + fl("1_19", "      ");
}
const text = (t, isError = false) => ({ content: [{ type: "text", text: t }], ...(isError ? { isError: true } : {}) });
function call(name, a) {
  if (name === "list_pages") return text("## Pages\n" + pages.map((p) => `${p.id}: ${p.title} (${p.url})${p.id === 1 ? " [selected]" : ""}`).join("\n"));
  if (a.pageId !== 2) return text("No such page in this test", true);
  if (name === "take_snapshot") return text(snapshot());
  if (name === "evaluate_script") {
    const els = (a.args ?? []).map((u) => f[u]);
    if (els.some((x) => !x)) return text("Error: no such element", true);
    if (new Set(els.map((x) => !!x.frame)).size > 1) return text("Error: Elements from different frames can't be evaluated together.", true);
    return text("Script ran on page and returned:\n```json\n" + JSON.stringify(els.map((x) => ({ tag: "input", type: x.type ?? "checkbox", ac: x.ac ?? "", name: "", id: "" }))) + "\n```");
  }
  if (name === "fill_form") {
    for (const { uid, value } of a.elements) { const x = f[uid]; if (!x) return text("no such element", true); if (x.role === "checkbox") x.checked = value === "true"; else x.value = value; }
    return text("Successfully filled out the form");
  }
  if (name === "click") { if (a.uid === "1_17") moved = true; return text("Successfully clicked on the element"); }
  return text(`tool ${name} is not in this stand-in`, true);
}
const rl = readline.createInterface({ input: process.stdin });
const out = (o) => process.stdout.write(JSON.stringify(o) + "\n");
rl.on("line", (l) => {
  let m; try { m = JSON.parse(l); } catch { return; }
  rec({ method: m.method, name: m.params?.name, args: m.params?.arguments });
  if (m.id == null) return;
  if (m.method === "initialize") return out({ jsonrpc: "2.0", id: m.id, result: { protocolVersion: "2025-06-18", capabilities: { tools: {} }, serverInfo: { name: "chrome_devtools", version: "1.17.0" } } });
  if (m.method === "tools/call") return out({ jsonrpc: "2.0", id: m.id, result: call(m.params.name, m.params.arguments ?? {}) });
  out({ jsonrpc: "2.0", id: m.id, error: { code: -32601, message: "not here" } });
});
rl.on("close", () => process.exit(0));

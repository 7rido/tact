// maskSecrets / maskSecretList, cut out of the page: what screen text is masked before it goes to the
// model, and what ordinary text must stay as it is. Every "secret" here is made up and built from
// pieces, so secret scanners don't flag this file.
import fs from "node:fs";
const app = fs.readFileSync(new URL("../app/index.html", import.meta.url), "utf8");
const grab = (re) => app.match(re)[0];
eval(grab(/const SECRET_KEY_SRC = [^\n]*\n/) + grab(/const MASKS = [^\n]*\n/) + grab(/const PEM_BEGIN = [^\n]*\n/) + grab(/function cardNumber[\s\S]*?\n}\n/) +
  grab(/function maskCards[\s\S]*?\n}\n/) + grab(/function maskSecrets[\s\S]*?\n}\n/) + grab(/function maskSecretList[\s\S]*?\n}\n/) + grab(/const SECRET_RE = [^\n]*\n/) +
  ";globalThis.maskSecrets = maskSecrets; globalThis.maskSecretList = maskSecretList; globalThis.SECRET_RE = SECRET_RE;");
let bad = 0;
const c = (x, want) => { const g = maskSecrets(x), again = maskSecrets(g); const ok = g === want && again === g; if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", JSON.stringify(x).slice(0, 90), "->", JSON.stringify(g).slice(0, 90)); };
const same = (x) => c(x, x);
const K = "[hidden key]", T = "[hidden token]", P = "[hidden private key]", C = "[hidden card number]";
const rnd = "aB3dE5gH7jK9mN1pQ2rS4tU6vW8xY0zA"; // 32 made-up letters and digits
// API keys, by their exact prefixes
c("key: " + "sk-ant-" + "x".repeat(40), "key: " + K);
c("sk-ant-api03-" + rnd + rnd + "-" + rnd + " done", K + " done");
c("OPENAI_API_KEY=" + "sk-proj-" + rnd + rnd, "OPENAI_API_KEY=" + K);
c(["sk", "test"].join("-") + "-" + "test".repeat(8), K);
c(["sk", "live", rnd].join("_"), K);
c("token " + "ghp_" + rnd + "abcd", "token " + K);
c("github_pat_" + rnd + "_" + rnd, K);
c("AWS " + "AKIA" + "ABCDEFGH23456789" + " in us-east-1", "AWS " + K + " in us-east-1");
c(["xoxb", "1234567890", "0987654321", "AbCdEfGhIjKl"].join("-"), K);
c("maps " + "AIza" + "Sy" + rnd + "a", "maps " + K);
// tokens and private keys
const jwt = ["eyJ" + "hbGciOiJIUzI1NiJ9", "eyJ" + "zdWIiOiIxMjM0NSJ9", "c2lnbmF0dXJlLXZhbHVlLWhlcmU"].join(".");
c("Bearer " + jwt, "Bearer " + T);
c("cut short: " + jwt.split(".").slice(0, 2).join(".").slice(0, 34), "cut short: " + T);
const pemLines = ["-----BEGIN " + "PRIVATE KEY-----", "MIIEvQIBADANBgkqhkiG9w0BAQEFAASC", "Zm9vYmFyYmF6cXV4", "-----END " + "PRIVATE KEY-----"];
c("before\n" + pemLines.join("\n") + "\nafter", "before\n" + P + "\nafter");
c(pemLines.slice(0, 3).join("\n"), P); // no END line: hidden to the end
c(("-----BEGIN " + "OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjE=\n-----END " + "OPENSSH PRIVATE KEY-----"), P);
// card numbers: network prefix, length and Luhn
c("Card 4242 4242 4242 4242 exp 12/30", "Card " + C + " exp 12/30");
c("4242-4242-4242-4242", C);
c("4242424242424242", C);
c("Amex 3782 822463 10005", "Amex " + C);
c("MC 5555 5555 5555 4444.", "MC " + C + ".");
c("Card 1: 4242 4242 4242 4242", "Card 1: " + C);
c("4242 4242 4242 4242 123", C + " 123");
c("Total 25 4242 4242 4242 4242", "Total 25 " + C);
c("CVC 123 · 4000 0566 5566 5556 · Visa debit", "CVC 123 · " + C + " · Visa debit");
c("Visa 4242 4242 4242 4242 25.00", "Visa " + C + " 25.00");      // next to an amount
c("12.50 4242 4242 4242 4242", "12.50 " + C);
c("4242\u00a04242\u00a04242\u00a04242", C);                     // no-break spaces
c("4242  4242  4242  4242 (read off the pixels)", C + " (read off the pixels)");
// ordinary text that must stay
same("4242 4242 4242 4241");                 // fails Luhn
same("Order 1234 5678 9012 3456");           // starts with 1: no card network
same("Order #1000000000009");                // passes Luhn, but no network starts with 1
same("Ref 9999 9999 9999 9995");            // passes Luhn, card-like groups, but no network starts with 9
same("Built 20261219123456");               // a time stamp that passes Luhn: no 14-digit network starts with 20
same("Call +1 (415) 555-0100 or +44 20 7946 0958");
same("Sent 1734567890123 ms after start");
same("Total $4,242,424.24 and 4242424242424242.50"); // prices / decimals
same("4242 42424 2424242");                  // odd grouping
same("4242 4242-4242 4242");                 // mixed separators
same("commit 9fceb02d0ae598e95dc970b74767f19372d61af8 key fix");
same("pip install sk-learn-tutorial-notebook");
same("desk-lamp-with-wireless-charging-pad");
same("xoxo-gossip-girl-fan-page");
same("AKIA is not a key on its own; nor is AIza");
same("eyJ alone, and a.b.c");
same("Version 3.14.159 · build 4502 · 2026-12-19 14:05:33");
same("Hidden files: [hidden key] is a literal here");
same("");
{ const big = "lorem 1234 5678 sk-abc eyJ 4242 ".repeat(40000) + "sk-ant-" + "x".repeat(40), t0 = Date.now(), g = maskSecrets(big), ms = Date.now() - t0;
  const ok = g.length === 20000 && ms < 500; if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", `very long text is cut to 20,000 characters and masked quickly (${ms} ms)`); }
// a private key across several lines of a list (lines read off the pixels)
const L = maskSecretList(["Settings", ...pemLines, "Saved", "4242 4242 4242 4242"]);
const lok = JSON.stringify(L) === JSON.stringify(["Settings", P, P, P, P, "Saved", C]);
if (!lok) bad++; console.log(lok ? "ok  " : "FAIL", "a private key over several lines is hidden line by line ->", JSON.stringify(L));
const L2 = maskSecretList(["-----BEGIN " + "RSA PRIVATE KEY-----", "MIIEowIBAAKCAQEA", "(cut off)"]);
const l2ok = L2.every((x) => x === P);
if (!l2ok) bad++; console.log(l2ok ? "ok  " : "FAIL", "a BEGIN line with no END hides the rest of the list ->", JSON.stringify(L2));
// SECRET_RE (keys said or typed to Tact) knows the same prefixes, and still its older ones
for (const x of ["ghp_" + rnd + "abcd", "AKIA" + "ABCDEFGH23456789", "sk-" + "a".repeat(20), "a".repeat(44) + " is my token"]) { const ok = SECRET_RE.test(x); if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", "SECRET_RE flags", JSON.stringify(x.slice(0, 24) + "…")); }
for (const x of ["open safari", "type 4242 into the box", "order 1234 5678"]) { const ok = !SECRET_RE.test(x); if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", "SECRET_RE leaves", JSON.stringify(x)); }
console.log(bad ? bad + " FAILED" : "all ok");
process.exit(bad ? 1 : 0);

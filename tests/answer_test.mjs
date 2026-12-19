import fs from "node:fs";
const app = fs.readFileSync(new URL("../app/index.html", import.meta.url), "utf8");
const grab = (re) => app.match(re)[0];
eval(grab(/const ANS_NO = [^\n]*\n/) + grab(/const ANS_YES_ANY = [^\n]*\n/) + grab(/const ANS_YES_WORDS = [^\n]*\n/) + grab(/function collapseRepeats[\s\S]*?\n}\n/) + grab(/function readAnswer[\s\S]*?\n}\n/) + ";globalThis.readAnswer = readAnswer;");
const norm = (x) => String(x).toLowerCase().replace(/[^a-z' ]/g, " ").replace(/\s+/g, " ").trim();
let bad = 0; const c = (x, want, money = false) => { const g = readAnswer(norm(x), money); if (g !== want) bad++; console.log(g === want ? "ok  " : "FAIL", JSON.stringify(x), money ? "(money)" : "", "->", g); };
// as heard on the owner's Mac
for (const x of ["Do it, do it, do it, do it, do it.", "Go ahead, go ahead, go ahead, go ahead.", "Do it.", "Yeah, do it.", "Do it, do it.", "Click on, do it.", "do.", "to..", "yes", "Okay.", "yeah okay", "go ahead", "allow it", "Sure, go for it."]) c(x, "yes");
for (const x of ["Cancel, cancel, cancel, cancel, cancel, cancel.", "Cancel.", "no", "Cl, or not now.", "don't do it", "Wait.", "No, don't.", "never mind", "stop"]) c(x, "no");
for (const x of ["Okay, um, scroll down", "what is the weather", "I'm sick of our coworkers thinking they're smarter than us", "open safari", "open safari open safari and then do the thing with the files"]) c(x, null);
c("yes, pay it", "yes", true); c("do it", null, true); c("no don't buy it", "no", true);
console.log(bad ? bad + " FAILED" : "all ok");

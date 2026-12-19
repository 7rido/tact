const WAKE_NAMES = "tact|tacked|tack|tak|tackt|takt|tacit|tagged|taxed|tax|tactic|tucked|tuck|duck|ducked|dact|tech|deck|tact's|doug|dug|dag|dog|tag|dock|duct";
const WAKE_ALONE = "that|tat|tap|dad|dak|tight|text|top|touched|tough|doc|dot";
const WAKE_RE = new RegExp(`^(?:(?:hey|hi|hello|okay|ok|yo|oi|a)[\\s,.!]+)(?:(?:${WAKE_NAMES})\\b[\\s,.!?…:;-]*(.*)|(?:${WAKE_ALONE})[\\s,.!?…]*()$)`, "i");
const wakeRest = (m) => (m[1] ?? m[2] ?? "").trim();
// "Uh, mute." is "mute": sounds and little words at the start are dropped before the voice commands are matched.
const LEADING_FILLERS = /^(?:(?:uh+|um+|er+|erm|hmm+|so|oh|well|and|yeah|ok|okay|alright|now|just)[\s,.!…]+)+/i;
const LEADING_SOUNDS = /^(?:(?:uh+|um+|er+|erm|hmm+|oh|so|well|and)[\s,.!…]+)+/i; // (keeps "okay", which can start "Okay Tact")
const MUTE_RE = /^(?:(?:hey|ok|okay)[\s,]+tact[\s,.!]*)?(?:please\s+)?(?:mute|mute yourself|unmute me|be quiet|quiet|hush|shh+|go to sleep|sleep|stop listening|pause listening|that'?s all|that is all|bye tact|goodbye tact)(?:[\s,]+(?:please|now|for now|tact))*[\s.!]*$/i;
const UNMUTE_RE = /^(?:(?:hey|ok|okay)[\s,]+tact[\s,.!]*)?(?:unmute|wake up|start listening|listen)(?:[\s,]+(?:please|now|tact))*[\s.!]*$/i;
let bad = 0; const c = (x, want, rest) => { const bare = x.replace(LEADING_FILLERS, "").trim(); const m = x.replace(LEADING_SOUNDS, "").trim().match(WAKE_RE); const ok = want === "mute" ? MUTE_RE.test(bare) : want ? !!m && wakeRest(m) === rest : !m; if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", JSON.stringify(x), "->", want === "mute" ? MUTE_RE.test(bare) : m ? JSON.stringify(wakeRest(m)) : "no wake"); };
c("Hey Tact.", true, ""); c("Hey, Duck.", true, ""); c("Hey, that.", true, ""); c("Hey Tact, open Safari.", true, "open Safari."); c("Hey duck open the notes app", true, "open the notes app");
c("Okay Tact scroll down", true, "scroll down"); c("Uh, hey Tact.", true, "");
c("Hey, that's a nice chart.", false); c("Hey, can you hear me?", false); c("Hey that looks good", false); c("Open Safari", false);
c("Hey, Doug.", true, ""); c("Hey Doug, what is the weather", true, "what is the weather"); c("Uh, mute.", "mute"); c("Mute.", "mute"); c("Okay, be quiet.", "mute"); c("go to sleep please", "mute");
console.log(bad ? bad + " FAILED" : "all ok");

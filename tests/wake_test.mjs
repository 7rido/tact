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
const DIRECT_RE = /^(?:tact|takt|tackt)(?:\s*,\s*|\s+(?=(?:please|can|could|would|will|open|close|quit|click|press|go|show|scroll|make|type|write|find|search|look|play|pause|stop|mute|turn|set|put|move|take|tell|what|what's|whats|where|how|why|who|read|start|send|reply|delete|copy|paste|save|zoom|switch|help|check|run|do|give|bring|let's|lets|undo|summarize|explain)\b))(.+)$/i;
// "Tact, open Safari" wakes it by name; a mention or a sound-alike first word doesn't.
const d = (x, rest) => { const m = x.replace(LEADING_SOUNDS, "").trim().match(DIRECT_RE); const got = m ? m[1].trim() : null; if (got !== rest) { bad++; console.log("FAIL by name:", JSON.stringify(x), "->", JSON.stringify(got)); } };
d("Tact, open Safari.", "open Safari."); d("tact open the downloads folder", "open the downloads folder"); d("Um, Tact, what time is it?", "what time is it?");
d("Tact can you scroll down", "can you scroll down"); d("Takt, the blue one.", "the blue one.");
d("Tact is a good name for it.", null); d("Tact and I were talking.", null); d("tactful people say less", null); d("the Tact app crashed", null);
d("Tactics matter here.", null); d("Tact.", null); d("That, open Safari.", null); d("Duck, open Safari.", null);
console.log(bad ? bad + " FAILED" : "all ok");

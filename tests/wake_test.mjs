const WAKE_NAMES = "tact|tacked|tack|tak|tackt|takt|tacit|tagged|taxed|tax|tactic|tucked|tuck|duck|ducked|dact|tech|deck|tact's|doug|dug|dag|dog|tag|dock|duct";
const WAKE_ALONE = "that|tat|tap|dad|dak|tight|text|top|touched|tough|doc|dot";
const REQUEST_WORDS = "please|can|could|would|will|open|close|quit|click|press|go|show|scroll|make|type|write|find|search|look|play|pause|stop|mute|turn|set|put|move|take|tell|what|what's|whats|where|how|why|who|read|start|send|reply|delete|copy|paste|save|zoom|switch|help|check|run|do|give|bring|let's|lets|undo|summarize|explain";
const WAKE_STRONG = "tact|tacked|tackt|takt|tact's";
const WAKE_SOFT = WAKE_NAMES.split("|").filter((n) => !WAKE_STRONG.split("|").includes(n)).join("|");
const SOFT_REQUEST = `(?:(?:can|could|would|will)\\s+you\\b|(?!(?:can|could|would|will)\\b)(?:${REQUEST_WORDS})(?![\\w'-]))`;
const WAKE_RE = new RegExp(`^(?:(?:hey|hi|hello|yo|oi)[\\s,.!]+(?:(?:${WAKE_NAMES})\\b[\\s,.!?…:;-]*(.*)|(?:${WAKE_ALONE})[\\s,.!?…]*()$)` +
  `|(?:okay|ok|a)[\\s,.!]+(?:(?:${WAKE_STRONG})\\b[\\s,.!?…:;-]*(.*)|(?:${WAKE_SOFT})(?:[\\s,.!?…]*()$|\\b[\\s,.!?…:;-]*(${SOFT_REQUEST}.*))|(?:${WAKE_ALONE})[\\s,.!?…]*()$))`, "i");
const wakeRest = (m) => (m.slice(1).find((x) => x != null) ?? "").trim();
// "Uh, mute." is "mute": sounds and little words at the start are dropped before the voice commands are matched.
const LEADING_FILLERS = /^(?:(?:uh+|um+|er+|erm|hmm+|so|oh|well|and|yeah|ok|okay|alright|now|just)[\s,.!…]+)+/i;
const LEADING_SOUNDS = /^(?:(?:uh+|um+|er+|erm|hmm+|oh|so|well|and)[\s,.!…]+)+/i; // (keeps "okay", which can start "Okay Tact")
const MUTE_RE = /^(?:(?:(?:hey|ok|okay)[\s,]+)?tact[\s,.!]*)?(?:please\s+)?(?:mute|mute yourself|unmute me|be quiet|quiet|hush|shh+|go to sleep|sleep|stop listening|pause listening|that'?s all|that is all|bye tact|goodbye tact)(?:[\s,]+(?:please|now|for now|tact))*[\s.!]*$/i;
const UNMUTE_RE = /^(?:(?:(?:hey|ok|okay)[\s,]+)?tact[\s,.!]*)?(?:unmute|wake up|start listening|listen)(?:[\s,]+(?:please|now|tact))*[\s.!]*$/i;
let bad = 0; const c = (x, want, rest) => { const bare = x.replace(LEADING_FILLERS, "").trim(); const m = x.replace(LEADING_SOUNDS, "").trim().match(WAKE_RE); const ok = want === "mute" ? MUTE_RE.test(bare) : want ? !!m && wakeRest(m) === rest : !m; if (!ok) bad++; console.log(ok ? "ok  " : "FAIL", JSON.stringify(x), "->", want === "mute" ? MUTE_RE.test(bare) : m ? JSON.stringify(wakeRest(m)) : "no wake"); };
c("Hey Tact.", true, ""); c("Hey, Duck.", true, ""); c("Hey, that.", true, ""); c("Hey Tact, open Safari.", true, "open Safari."); c("Hey duck open the notes app", true, "open the notes app");
c("Okay Tact scroll down", true, "scroll down"); c("Uh, hey Tact.", true, "");
c("Hey, that's a nice chart.", false); c("Hey, can you hear me?", false); c("Hey that looks good", false); c("Open Safari", false);
c("Hey, Doug.", true, ""); c("Hey Doug, what is the weather", true, "what is the weather"); c("Uh, mute.", "mute"); c("Mute.", "mute"); c("Okay, be quiet.", "mute"); c("go to sleep please", "mute");
const DIRECT_RE = new RegExp(`^(?:tact|takt|tackt)(?:\\s*,\\s*|\\s+(?=(?:${REQUEST_WORDS})\\b))(.+)$`, "i");
// "Tact, open Safari" wakes it by name; a mention or a sound-alike first word doesn't.
const d = (x, rest) => { const m = x.replace(LEADING_SOUNDS, "").trim().match(DIRECT_RE); const got = m ? m[1].trim() : null; if (got !== rest) { bad++; console.log("FAIL by name:", JSON.stringify(x), "->", JSON.stringify(got)); } };
d("Tact, open Safari.", "open Safari."); d("tact open the downloads folder", "open the downloads folder"); d("Um, Tact, what time is it?", "what time is it?");
d("Tact can you scroll down", "can you scroll down"); d("Takt, the blue one.", "the blue one.");
d("Tact is a good name for it.", null); d("Tact and I were talking.", null); d("tactful people say less", null); d("the Tact app crashed", null);
d("Tactics matter here.", null); d("Tact.", null); d("That, open Safari.", null); d("Duck, open Safari.", null);
// After "a" or "okay", a sound-alike wakes it only alone or followed by a request; "hey" and "hi" are as before.
c("a dog ran across the road", false); c("Okay, tech support said to restart it", false); c("A deck of cards", false);
c("Okay, tag the photo you like", false); c("A tax refund is coming", false); c("A dog can run fast.", false); c("Okay, tech start-up news.", false);
c("Okay, duck, open Safari.", true, "open Safari."); c("A duck can you scroll down", true, "can you scroll down"); c("Okay, Doug.", true, "");
c("A tact, open Safari.", true, "open Safari."); c("Okay tact the blue one", true, "the blue one"); c("Hey dog, the blue one", true, "the blue one"); c("Hi tech, what time is it?", true, "what time is it?");
// The wake phrase after something said before it: only the name's own spellings (or a learned wake, not copied here).
const WAKE_LATE_RE = /^(?:(?:hey|hi|hello|okay|ok|yo|oi|a)[\s,.!]+)(?:tact|takt|tackt)\b[\s,.!?…:;-]*(.*)$/i;
const learnedWake = () => null; // (none learned in this test)
function lateWake(text) {
  const t = String(text ?? "").trim();
  const tails = [t.replace(LEADING_FILLERS, "")];
  for (const m of t.matchAll(/[.!?;]+\s+/g)) tails.push(t.slice(m.index + m[0].length));
  // "… and then hey Tact, open Notes": the wake phrase in the middle of other talk (a video playing, someone
  // in the room) with no sentence end before it. Only "hey/okay" with the name's own spellings.
  for (const m of t.matchAll(/(?<=[\s,])(?:hey|hi|hello|okay|ok)[\s,.!]+(?:tact|takt|tackt)\b/gi)) tails.push(t.slice(m.index));
  for (const x of tails) for (const y of [x.replace(LEADING_SOUNDS, "").trim(), x.replace(LEADING_FILLERS, "").trim()]) {
    if (!y) continue;
    const m = y.match(WAKE_LATE_RE); if (m) return m[1].trim();
    const l = learnedWake(y); if (l != null) return l;
  }
  return null;
}
const L = (x, rest) => { const w = x.replace(LEADING_SOUNDS, "").trim().match(WAKE_RE), got = w ? null : lateWake(x); if (got !== rest) { bad++; console.log("FAIL late wake:", JSON.stringify(x), "->", JSON.stringify(got)); } };
L("That was funny. Hey Tact, open Safari.", "open Safari."); L("Sorry. Hey Tact, open Safari.", "open Safari."); L("Okay so hey Tact open Safari", "open Safari");
L("Wow! Okay Takt, the blue one.", "the blue one."); L("Right; hey tact.", "");
// The wake phrase in the middle of other talk, with no sentence end before it (a video playing in the room).
L("and the markets fell again today okay so hey tact open notes", "open notes"); L("they talked for an hour, hey Tact, scroll down", "scroll down");
L("he waved and said hey there to the class", null); L("the tact app is a good name", null);
// "Tact, go to sleep" and "Tact, wake up": the name alone in front of the voice commands (22 Dec).
for (const [x, want] of [["Tact go to sleep.", "mute"], ["Tact, go to sleep", "mute"], ["Hey Tact, go to sleep.", "mute"], ["Tact, wake up.", "unmute"], ["Tact wake up", "unmute"], ["Hey Tact, wake up.", "unmute"], ["Okay Tact, listen.", "unmute"], ["Tact is asleep", null]]) {
  const bare = x.replace(LEADING_FILLERS, "").trim(), got = MUTE_RE.test(bare) ? "mute" : UNMUTE_RE.test(bare) ? "unmute" : null;
  if (got !== want) { bad++; console.log("FAIL", JSON.stringify(x), "->", got); } else console.log("ok  ", JSON.stringify(x), "->", got);
}
L("That was funny. Hey duck, open Safari.", null); L("Okay so a dog ran across the road", null); L("I said open Safari. Then close it.", null); L("Hey there, Tact is a good name.", null);
// "Stop" as the whole thing; while a task runs, the strong words stop it as soon as they are heard.
const STOP_LEAD = "(?:(?:okay|ok|no|nope|please|uh+|um+|er+|erm|hmm+|oh|so|well|and|yeah|alright|hey|tact|now|just)[\\s,.!…]+)*(?:please\\s+)?";
const STOP_TAIL = "(?:[\\s,.!…]+(?:now|please|it|tact|right now|a (?:second|sec|minute|moment)))*[\\s.!?…]*$";
const STOP_ANY = "stop|cancel|abort|halt|pause|wait|hold on|never ?mind";
const STOP_RE = new RegExp(`^${STOP_LEAD}(?:${STOP_ANY})(?:[\\s,.!…]+(?:${STOP_ANY}))*${STOP_TAIL}`, "i");
const STOP_START_RE = new RegExp(`^${STOP_LEAD}(?:stop|cancel|abort|halt)\\b(?!-)(?![\\s,.!…]+(?:button|sign|icon|key|watch|symbol|bar|light)s?\\b)`, "i");
const isStop = (t, running = false) => { const x = String(t ?? "").trim(); return STOP_RE.test(x) || (running && STOP_START_RE.test(x)); };
const S = (x, want, now = false) => { if (isStop(x, now) !== want) { bad++; console.log("FAIL stop:", JSON.stringify(x), now ? "(a task running)" : "", "->", !want); } };
for (const x of ["Stop.", "stop", "Okay, stop.", "Please stop.", "No, stop!", "Wait.", "Hold on.", "Never mind.", "Nevermind", "Cancel.", "Abort!", "Halt.", "Pause.", "Uh, stop.", "Stop it.", "Stop now, Tact.", "Okay please stop", "Stop, stop, stop!", "Wait a second.", "Hold on a sec"]) S(x, true);
for (const x of ["Stop the music.", "Stop sharing.", "Don't stop.", "I can't stop.", "Click the stop button.", "Press stop.", "The stop sign.", "A stop.", "No.", "Okay.", "Stopwatch", "Wait for the page to load.", "Pause the video.", "stopping"]) S(x, false);
// While a task runs, a sentence that starts with a strong stop word stops it too; "wait …" with more words, and what to click, don't.
for (const x of ["Stop the music.", "stop typing", "Stop doing that.", "Stop, that's the wrong window.", "No, stop typing", "Okay cancel that", "Abort the upload", "stop the", "Please stop scrolling"]) S(x, true, true);
for (const x of ["Click the stop button.", "Stop button.", "the stop sign", "Stop-motion video", "Stopwatch", "Don't stop.", "Wait, the blue one.", "Hold on, use the other tab.", "Never mind the title", "Pause the video.", "No, the other one."]) S(x, false, true);
// A short answer to Tact's open question isn't dropped as a filler (the page also checks the question is open and recent).
const SHORT_ANSWER = /^(?:(?:yes|yeah|yep|okay|ok|right|sure)[\s.,!?…]*)+(?:please[\s.,!?…]*)?$/i;
for (const x of ["Yes.", "Yeah.", "Yep!", "Okay.", "OK", "Right.", "Sure.", "Yes please.", "Yeah, sure.", "Okay, yes please"]) if (!SHORT_ANSWER.test(x)) { bad++; console.log("FAIL short answer:", JSON.stringify(x)); }
for (const x of ["Um.", "So.", "Like", "Yes, open it.", "Okay so", "and"]) if (SHORT_ANSWER.test(x)) { bad++; console.log("FAIL not a short answer:", JSON.stringify(x)); }
console.log(bad ? bad + " FAILED" : "all ok");

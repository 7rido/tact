const titleCase = (s) => s.replace(/\b\w/g, (c) => c.toUpperCase());
const WEEKDAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"];
const TIME_SRC = "(\\d{1,2})(?:[:.](\\d{2}))?\\s*(a\\.?m\\.?|p\\.?m\\.?)?|noon|midday|midnight";
const NUM_WORDS = { a: 1, an: 1, one: 1, two: 2, three: 3, four: 4, five: 5, ten: 10, fifteen: 15, twenty: 20, thirty: 30, "half an": 0.5 };
// "9", "8:30", "5 pm", "noon" -> { h, m, fixed }: fixed is false when 1-12 was said with no am or pm.
function parseClock(text) {
  const t = String(text ?? "").trim().toLowerCase();
  if (/^(noon|midday)$/.test(t)) return { h: 12, m: 0, fixed: true };
  if (t === "midnight") return { h: 0, m: 0, fixed: true };
  const m = t.match(/^(\d{1,2})(?:[:.](\d{2}))?\s*(a\.?m\.?|p\.?m\.?)?$/);
  if (!m) return null;
  let h = Number(m[1]); const min = Number(m[2] ?? 0), ap = (m[3] ?? "").replace(/\./g, "");
  if (h > 23 || min > 59 || (ap && (h < 1 || h > 12))) return null;
  if (ap === "pm" && h < 12) h += 12;
  if (ap === "am" && h === 12) h = 0;
  return { h, m: min, fixed: !!ap || h === 0 || h > 12 };
}
const clockText = (h, m) => new Date(2000, 0, 1, h, m).toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
// The next time a schedule is due after `from` (ms).
function nextRun(sc, from = Date.now()) {
  if (sc.kind === "interval") return from + sc.every * 60000;
  if (sc.kind === "once") return sc.at;
  const d = new Date(from);
  for (let i = 0; i < 9; i++) {
    const c = new Date(d.getFullYear(), d.getMonth(), d.getDate() + i, sc.h, sc.m, 0, 0);
    if (c.getTime() > from && (!sc.days || sc.days.includes(c.getDay()))) return c.getTime();
  }
  return from + 86400000;
}
// A sentence that starts with a time -> a schedule, or null when it isn't one.
function parseSchedule(text, now = new Date()) {
  const t = String(text ?? "").trim().replace(/^(?:please\s+)?(?:schedule(?: this)?[:,]?\s+)?/i, "");
  const T = TIME_SRC, sep = "[,:]?\\s+(?:to\\s+)?";
  let m;
  // in 20 minutes, ...
  if ((m = t.match(new RegExp(`^in\\s+(\\d+(?:\\.\\d+)?|half an|an?|one|two|three|four|five|ten|fifteen|twenty|thirty)\\s+(minute|min|hour|hr)s?${sep}(.{3,})$`, "i")))) {
    const n = NUM_WORDS[m[1].toLowerCase()] ?? Number(m[1]); const mins = /^h/i.test(m[2]) ? n * 60 : n;
    if (!(mins >= 0.5 && mins <= 7 * 24 * 60)) return null;
    const at = now.getTime() + Math.round(mins * 60000);
    return { kind: "once", at, task: m[3].trim(), label: `once, at ${clockText(new Date(at).getHours(), new Date(at).getMinutes())}` };
  }
  // every 30 minutes, ... / every hour, ... / every 2 hours ...
  if ((m = t.match(new RegExp(`^every\\s+(?:(\\d+)\\s+)?(minute|min|hour|hr)s?${sep}(.{3,})$`, "i")))) {
    const every = (m[1] ? Number(m[1]) : 1) * (/^h/i.test(m[2]) ? 60 : 1);
    if (!(every >= 5 && every <= 24 * 60)) return { error: "I can repeat a task every 5 minutes at the most often, and once a day at the least: say every 5 minutes or more." };
    return { kind: "interval", every, task: m[3].trim(), label: every % 60 === 0 ? `every ${every === 60 ? "hour" : every / 60 + " hours"}` : `every ${every} minutes` };
  }
  // every day / weekday / morning / monday and thursday [at 9] ...   |   daily at 9 ...
  const dayWord = "day|morning|afternoon|evening|night|weekday|week day|weekend|" + WEEKDAYS.map((d) => d + "s?").join("|");
  if ((m = t.match(new RegExp(`^(?:(?:every|each)\\s+((?:${dayWord})(?:(?:\\s*,\\s*|\\s+and\\s+)(?:${WEEKDAYS.map((d) => d + "s?").join("|")}))*)|(daily|weekdays))(?:\\s+at\\s+(${T}))?${sep}(.{3,})$`, "i")))) {
    const words = (m[1] ?? m[2]).toLowerCase(), named = WEEKDAYS.map((d, i) => (new RegExp(`\\b${d}s?\\b`).test(words) ? i : -1)).filter((i) => i >= 0);
    const days = named.length ? named : /weekday|week day/.test(words) ? [1, 2, 3, 4, 5] : /weekend/.test(words) ? [0, 6] : null;
    const def = /afternoon/.test(words) ? { h: 14, m: 0 } : /evening/.test(words) ? { h: 18, m: 0 } : /night/.test(words) ? { h: 21, m: 0 } : { h: 9, m: 0 };
    let c = m[3] ? parseClock(m[3]) : { ...def, fixed: true };
    if (!c) return null;
    // "every evening at 6" means 18:00; a bare "at 5" for something that repeats is taken as the working day (7 to 6).
    if (!c.fixed && ((/afternoon|evening|night/.test(words) && c.h < 12) || (!/morning/.test(words) && c.h >= 1 && c.h <= 6))) c = { ...c, h: c.h + 12 };
    const who = days ? (days.length === 5 && !named.length ? "every weekday" : days.length === 2 && !named.length ? "every weekend day" : "every " + days.map((i) => titleCase(WEEKDAYS[i])).join(" and ")) : "every day";
    return { kind: "daily", h: c.h, m: c.m, days, task: m[m.length - 1].trim(), label: `${who} at ${clockText(c.h, c.m)}` };
  }
  // at 5 pm, ... | today at 5, ... | tomorrow [morning] [at 9], ...
  if ((m = t.match(new RegExp(`^(?:(today|tonight|tomorrow(?:\\s+(?:morning|afternoon|evening))?)\\s+)?at\\s+(${T})${sep}(.{3,})$`, "i")))
      || (m = t.match(new RegExp(`^(tomorrow(?:\\s+(?:morning|afternoon|evening))?)()${sep}(.{3,})$`, "i")))) {
    const day = (m[1] ?? "").toLowerCase(), tomorrow = /tomorrow/.test(day);
    let c = m[2] ? parseClock(m[2]) : /afternoon/.test(day) ? { h: 14, m: 0, fixed: true } : /evening/.test(day) ? { h: 18, m: 0, fixed: true } : { h: 9, m: 0, fixed: true };
    if (!c) return null;
    const mk = (h) => new Date(now.getFullYear(), now.getMonth(), now.getDate() + (tomorrow ? 1 : 0), h, c.m, 0, 0).getTime();
    let at = mk(c.h);
    if (!c.fixed) { // "at 5" with no am or pm: afternoon when the words say so, else whichever comes next
      if (/afternoon|evening|tonight/.test(day)) at = mk(c.h + 12);
      else if (!tomorrow) at = [mk(c.h), mk(c.h + 12)].find((x) => x > now.getTime()) ?? mk(c.h >= 1 && c.h <= 6 ? c.h + 12 : c.h) + 86400000;
      else if (c.h >= 1 && c.h <= 6) at = mk(c.h + 12);
    }
    if (at <= now.getTime()) { if (tomorrow || /today|tonight/.test(day)) return { error: "That time has already passed." }; at += 86400000; }
    const when = new Date(at), sameDay = when.toDateString() === now.toDateString();
    return { kind: "once", at, task: m[m.length - 1].trim(), label: `once, ${sameDay ? "today" : "tomorrow"} at ${clockText(when.getHours(), when.getMinutes())}` };
  }
  return null;
}

const now = new Date(2026, 11, 18, 15, 0, 0); // Friday 18 Dec 2026, 3:00 PM
const fmt = (ms) => new Date(ms).toLocaleString("en-US", { weekday: "short", hour: "numeric", minute: "2-digit" });
let bad = 0;
const t = (text, wantLabel, wantTask, wantNext) => {
  const r = parseSchedule(text, now);
  const next = r && !r.error ? fmt(nextRun({ ...r }, now.getTime())) : null;
  const ok = wantLabel === null ? r === null : (r && (r.error ? wantLabel === "ERROR" : r.label === wantLabel && r.task === wantTask && (!wantNext || next === wantNext)));
  if (!ok) bad++;
  console.log(ok ? "ok  " : "FAIL", JSON.stringify(text), "->", r ? (r.error ?? `${r.label} | ${r.task} | next ${next}`) : null);
};
t("in 20 minutes, check the download", "once, at 3:20 PM", "check the download", "Fri 3:20 PM");
t("in an hour open Mail", "once, at 4:00 PM", "open Mail", "Fri 4:00 PM");
t("every weekday at 8:30, open my calendar", "every weekday at 8:30 AM", "open my calendar", "Mon 8:30 AM");
t("every day at 5 open the report", "every day at 5:00 PM", "open the report", "Fri 5:00 PM");
t("every morning at 9 to tidy my downloads", "every day at 9:00 AM", "tidy my downloads", "Sat 9:00 AM");
t("every evening at 6, close everything", "every day at 6:00 PM", "close everything", "Fri 6:00 PM");
t("every monday and thursday at 10 am open the planning doc", "every Monday and Thursday at 10:00 AM", "open the planning doc", "Mon 10:00 AM");
t("daily at 14:15 run the export", "every day at 2:15 PM", "run the export", "Sat 2:15 PM");
t("every 30 minutes, check the build page", "every 30 minutes", "check the build page", "Fri 3:30 PM");
t("every hour check my mail", "every hour", "check my mail", "Fri 4:00 PM");
t("every 2 minutes click refresh", "ERROR");
t("at 5 pm, open the report", "once, today at 5:00 PM", "open the report", "Fri 5:00 PM");
t("at 9, open the report", "once, today at 9:00 PM", "open the report", "Fri 9:00 PM");
t("at 2 open the report", "once, tomorrow at 2:00 PM", "open the report", "Sat 2:00 PM");
t("tomorrow at 9, open my calendar", "once, tomorrow at 9:00 AM", "open my calendar", "Sat 9:00 AM");
t("tomorrow morning open my calendar", "once, tomorrow at 9:00 AM", "open my calendar", "Sat 9:00 AM");
t("today at 2 pm open it", "ERROR");
t("schedule every friday at noon, open the timesheet", "every Friday at 12:00 PM", "open the timesheet", "Fri 12:00 PM");
for (const plain of ["open Safari and go to apple.com", "create an event every monday at 10", "every file in this folder should be renamed", "at the top of the page click Sign in",
  "in Finder, rename notes-old.txt to notes-new.txt", "tomorrow", "set a timer", "in 5 minutes", "every day", "at 5 pm"]) t(plain, null);
console.log(bad ? bad + " FAILED" : "all ok");

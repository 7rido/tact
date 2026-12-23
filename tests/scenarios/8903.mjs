// "search YouTube for lo-fi", "look up cats on Wikipedia", "google best pizza": the site's own results
// page opens at once, with no model and no question; the query (the user's own words only) is encoded
// into the address. Longer requests still go to the planner, and an address the model makes up still
// asks. (Idea from skyfall, MIT, written anew.) Everything is made up.
export default async ({ a, t, sleep, J, E, filler, acts, prompts }) => {
  await sleep(300);
  globalThis.__obsHook = (o) => ({ ...o, elements: [E("e1", "Button", "Toolbar"), ...filler] });
  const DONE = J({ thought: "nothing to do", risk: "none" }, { end: true, done: true, say: "Planned." });
  const run = async (task, plan = DONE) => {
    globalThis.__sampleTexts = [plan, DONE, DONE]; globalThis.__confirms = []; acts.length = 0; const p0 = prompts.length;
    const no = setInterval(() => __emit("pill_click", { button: "no" }), 250);
    await a.run(task); clearInterval(no); await sleep(150);
    return { planned: prompts.length - p0, asked: globalThis.__confirms.map((c) => c.confirm), say: a.lastSay,
      urls: acts.map((x) => x.actions?.[0]).filter((x) => x?.action === "open_url").map((x) => x.url) };
  };
  const CASES = [
    ["search YouTube for lo-fi", "https://www.youtube.com/results?search_query=lo-fi"],
    ["look up cats on Wikipedia", "https://en.wikipedia.org/w/index.php?search=cats"],
    ["search Amazon for usb c cable", "https://www.amazon.com/s?k=usb+c+cable"],
    ["google best pizza", "https://www.google.com/search?q=best+pizza"],
    ["search for example toolkit on GitHub", "https://github.com/search?q=example+toolkit"],
    ["can you search reddit for example garden tips", "https://www.reddit.com/search/?q=example+garden+tips"],
    ["find coffee shops on Maps", "https://www.google.com/maps/search/coffee%20shops"],
    ["search duck duck go for salt & pepper", "https://duckduckgo.com/?q=salt+%26+pepper"],
    ["well, find tea shops on Maps", "https://www.google.com/maps/search/tea%20shops"],
    ["let's search duck duck go for example tea", "https://duckduckgo.com/?q=example+tea"],
  ];
  for (const [task, url] of CASES) {
    const r = await run(task);
    t(`"${task}": opens the results page at once, no model, no question`, r.planned === 0 && r.asked.length === 0 && r.urls.length === 1 && r.urls[0] === url, JSON.stringify(r));
  }
  let r = await run("search YouTube for lo-fi and play the first video");
  t("  a longer request ('… and play the first video') goes to the planner", r.planned > 0 && r.urls.length === 0, JSON.stringify(r));
  r = await run("search google drive for the example report");
  t("  'search google drive for …' isn't a Google search", r.planned > 0 && r.urls.length === 0, JSON.stringify(r));
  r = await run("find the login button on GitHub");
  t("  'find the login button on GitHub' is about the screen: the planner", r.planned > 0 && r.urls.length === 0, JSON.stringify(r));
  r = await run("look up this on YouTube");
  t("  a query that points at the screen goes to the planner", r.planned > 0 && r.urls.length === 0, JSON.stringify(r));
  r = await run("find a recipe for example soup", J({ thought: "open", risk: "none" }, { do: { action: "open_url", url: "https://www.google.com/maps/search/example%20soup" } }, { end: true, done: true, say: "Opened." }));
  t("  an address the model made, not from the user's words, still asks", r.asked.some((q) => /^open https:\/\/www\.google\.com\/maps/.test(q)) && r.urls.length === 0, JSON.stringify(r));
};

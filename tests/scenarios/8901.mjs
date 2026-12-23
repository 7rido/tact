// A dialog's own message decides whether its "OK" needs an OK from the user: when it says the change
// can't be undone (or work is lost, or a file replaced), a button that goes ahead asks first, unless
// the user asked for exactly that. The helper sends obs.dialog = {title, text}; without it nothing
// changes. And keys that quit (cmd+q), force quit (cmd+alt+escape) or log out ask first unless the
// user asked to quit that app. (Ideas from skyfall, MIT, written anew.) Everything shown is made up.
export default async ({ a, t, sleep, J, E, filler, acts }) => {
  await sleep(300);
  let dialog = null, app = "Example Editor";
  globalThis.__obsHook = (o) => ({ ...o, app: { name: app, bundle_id: "com.example.editor", pid: 9 },
    elements: [E("e1", "Button", "OK"), E("e2", "Button", "Cancel"), E("e3", "Button", "Don’t Save"), E("e4", "Button", "Replace"), E("e5", "Button", "Save"), ...filler],
    ...(dialog ? { dialog } : {}) });
  const DONE = J({ thought: "nothing more", risk: "none" }, { end: true, done: true, say: "Done." });
  // Each run's words differ (a word in front), so no run is replayed as a remembered task.
  const TAGS = "alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa quebec romeo sierra tango uniform victor whiskey xray yankee zulu amber birch cedar dahlia elm fern ginger hazel iris jade".split(" ");
  let runs = 0;
  const run = async (task0, step) => {
    const task = `${TAGS[runs++ % TAGS.length]}: ${task0}`;
    globalThis.__sampleTexts = [J({ thought: "one step", risk: "none" }, { do: step }, { end: true, done: true, say: "Done." }), DONE, DONE];
    globalThis.__confirms = []; acts.length = 0;
    const no = setInterval(() => __emit("pill_click", { button: "no" }), 250); // (ignored while nothing asks)
    await a.run(task); clearInterval(no); await sleep(200);
    return { step, asked: globalThis.__confirms.map((c) => c.confirm), moves: acts.map((x) => x.actions?.[0]).filter((x) => x && x.action !== "cursor_position") };
  };
  const click = (id) => ({ action: "left_click", element: id });
  const key = (text) => ({ action: "key", text });
  const did = (r) => r.moves.length === 1 && r.asked.length === 0 && JSON.stringify(r.moves[0]) === JSON.stringify(r.step);
  const stopped = (r, re) => r.asked.some((q) => re.test(q)) && r.moves.length === 0;

  // 1. A message that says it can't be undone.
  dialog = { title: "Delete the example note?", text: "This example note will be deleted permanently. You can’t undo this action." };
  let r = await run("tidy up the example notes", click("e1"));
  t("OK in a dialog that says it can't be undone asks first (nothing done on no)", stopped(r, /OK.*dialog says/), JSON.stringify(r));
  r = await run("tidy up the example notes", key("Return"));
  t("  Return there (its default button) asks too", stopped(r, /press Return/), JSON.stringify(r));
  r = await run("tidy up the example notes", click("e2"));
  t("  Cancel in it doesn't ask", did(r), JSON.stringify(r));
  r = await run("delete the example note", click("e1"));
  t("  when the user asked to delete it, OK goes ahead", did(r), JSON.stringify(r));
  r = await run('tidy up the example notes\n(You asked: "Should I delete the example note?". The user answered: "no, just tidy them")', click("e1"));
  t("  Tact's own question quoting \"delete\" is not the user asking for it: asks", stopped(r, /OK/), JSON.stringify(r));
  dialog = { title: "", text: "This example action can not be undone." };
  r = await run("tidy up the example notes", click("e1"));
  t("  'can not be undone' (two words) asks too", stopped(r, /OK/), JSON.stringify(r));
  dialog = null;
  r = await run("tidy up the example notes", click("e1"));
  t("  with no dialog reported (an older helper, Windows), OK goes ahead as before", did(r), JSON.stringify(r));

  // 2. Unsaved changes, and a file that would be replaced.
  dialog = { title: "", text: "Do you want to save the changes you made to “Example Draft”? Your changes will be lost if you don’t save them." };
  r = await run("close the example draft", click("e3"));
  t("Don't Save when the changes would be lost asks first", stopped(r, /Don’t Save/), JSON.stringify(r));
  r = await run("close the example draft without saving", click("e3"));
  t("  not when the user said without saving", did(r), JSON.stringify(r));
  r = await run("don't discard my changes, close the example draft", click("e3"));
  t("  'don't discard my changes' is no request to lose them: asks", stopped(r, /Don’t Save/), JSON.stringify(r));
  r = await run("close the example draft", click("e5"));
  t("  Save never asks", did(r), JSON.stringify(r));
  dialog = { title: "“example.txt” already exists. Do you want to replace it?", text: "A file with the same name already exists. Replacing it will overwrite its current contents." };
  r = await run("save the example file", click("e4"));
  t("Replace over an existing file asks first", stopped(r, /Replace/), JSON.stringify(r));
  r = await run("save the example file and replace the old one", click("e4"));
  t("  not when the user asked to replace it", did(r), JSON.stringify(r));
  dialog = null;

  // 3. Quitting by keys.
  for (const k of ["cmd+q", "command+Q", "⌘+q"]) {
    r = await run("close the example window", key(k));
    t(`${k} asks first when the user didn't ask to quit`, stopped(r, /quit Example Editor/), JSON.stringify(r));
  }
  for (const k of ["cmd+alt+escape", "option+command+esc", "⌘+⌥+Escape"]) {
    r = await run("the example editor is stuck", key(k));
    t(`${k} (Force Quit) asks first`, stopped(r, /force quit/), JSON.stringify(r));
  }
  r = await run("close the example window", key("cmd+alt+q"));
  t("cmd+alt+q (quit, keeping the windows) asks first", stopped(r, /quit Example Editor/), JSON.stringify(r));
  r = await run("close the example window", key("cmd+shift+q"));
  t("cmd+shift+q (log out) asks first", stopped(r, /log out/), JSON.stringify(r));
  r = await run("quit Example Editor", key("cmd+q"));
  t("  'quit Example Editor' with it in front: cmd+q goes ahead", did(r), JSON.stringify(r));
  r = await run("quit the editor", key("cmd+q"));
  t("  'quit the editor' (a word of its name): goes ahead", did(r), JSON.stringify(r));
  r = await run("quit Example Notes App", key("cmd+q"));
  t("  'quit' another app while this one is in front: asks", stopped(r, /quit Example Editor/), JSON.stringify(r));
  r = await run("quit Example Notes and open Example Editor", key("cmd+q"));
  t("  'quit Example Notes and open Example Editor' with the editor in front: asks", stopped(r, /quit Example Editor/), JSON.stringify(r));
  r = await run("force quit the example editor", key("cmd+alt+escape"));
  t("  'force quit …': Force Quit opens without asking", did(r), JSON.stringify(r));
  r = await run("close the example window", key("cmd+w"));
  t("  cmd+w still goes ahead as before", did(r), JSON.stringify(r));
};

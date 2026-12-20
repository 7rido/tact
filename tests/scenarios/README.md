# Smoke scenarios in their own files

`tests/smoke.mjs` runs Tact's page against stand-ins. A new scenario goes here as `<number>.mjs`
(pick the next number not used in `smoke.mjs` or this folder), so pull requests that add one don't
edit the same lines. `tests/run_smoke.sh` finds it by itself; give it a line in the `setup` table there
only if it needs settings other than the default.

```js
// tests/scenarios/50.mjs
export default async ({ a, t, sleep, J, acts, prompts }) => {
  globalThis.__sampleTexts = [J({ thought: "x", risk: "none" }, { end: true, done: true, say: "Done." })];
  await a.run("a made-up task");
  t("it planned once", prompts.length > 0);
};
```

`ctx` has: `a` (the agent), `t(name, ok, extra)`, `sleep(ms)`, `J` (plan lines), `E` (a stand-in
element), `filler`, `el` (stand-in elements by id), `emit(event, data)` (a helper event), `sent`
(commands sent to the helper), `acts`, `observes`, `prompts`, and `nActs` (read and set). Everything
on `globalThis` (`__sampleTexts`, `__obsHook`, `__started`, `__appended`, `__confirms` …) works as in
`smoke.mjs`. Use made-up tasks and data only.

// The hands settings reach the helper: the user keeps their pointer (off unless they turn it on, since
// menus that open on hover close once the pointer goes back) and typing in chunks (on unless they ask
// for one letter at a time). Sent at start and when changed, and remembered.
export default async ({ t, sleep, el }) => {
  await sleep(300);
  const S = () => (globalThis.__settings ?? []).filter((s) => "cursor_speed" in s);
  const first = S()[0];
  t("at start the helper is told: the pointer is not kept, typing goes in chunks", first?.keep_pointer === false && first?.type_chunks === true, JSON.stringify(first));
  t("  both boxes start unticked", el("keepptr").checked === false && el("typeslow").checked === false);
  el("keepptr").checked = true; await el("keepptr").onchange({ target: el("keepptr") });
  el("typeslow").checked = true; await el("typeslow").onchange({ target: el("typeslow") });
  await sleep(100);
  const last = S().at(-1);
  t("ticked, the helper keeps the user's pointer and types one letter at a time", last?.keep_pointer === true && last?.type_chunks === false, JSON.stringify(last));
  const saved = [...(globalThis.__files ?? new Map()).entries()].find(([k]) => k.endsWith("prefs.json"))?.[1];
  const p = saved ? JSON.parse(saved) : {};
  t("  and both are remembered", p.keepPointer === true && p.typeOneByOne === true, saved);
  el("keepptr").checked = false; await el("keepptr").onchange({ target: el("keepptr") });
  await sleep(50);
  t("unticked again, the pointer is the helper's to move as before", S().at(-1)?.keep_pointer === false, JSON.stringify(S().at(-1)));
};

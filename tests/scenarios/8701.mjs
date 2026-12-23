// The helper opens the microphone again by itself (it went quiet, or another one was chosen) and says
// when the Mac's own microphone hears nothing at all. The page follows: echo cancellation that went off
// mutes replies while listening, it coming back on stops that, and "no sound at all" is said, not hidden.
export default async ({ a, t, sleep, J, sent, emit }) => {
  const logged = (re) => (globalThis.__appended ?? []).some((l) => re.test(l));
  const mutes = () => sent.filter((c) => c === "stt_mute").length;
  const reply = async () => {
    globalThis.__sampleTexts = [J({ thought: "nothing to do", risk: "none" }, { end: true, done: true, say: "Done." })];
    await a.run("a made-up task"); await sleep(300);
  };
  await sleep(400);
  t("the microphone is on (waiting for Hey Tact)", sent.includes("stt_start"));
  let m0 = mutes();
  await reply();
  t("with echo cancellation, a reply doesn't mute the microphone", mutes() === m0, `${mutes() - m0} mute(s)`);

  emit("stt_state", { state: "listening", aec: false, restarted: "device_changed", continuous: true }); await sleep(100);
  t("opened again on another microphone: logged", logged(/microphone: opened again \(another microphone was chosen\)/));
  t("  without echo cancellation now: logged", logged(/echo cancellation off/));
  m0 = mutes();
  await reply();
  t("  and a reply now mutes the microphone while it is spoken", mutes() > m0, `${mutes() - m0} mute(s)`);

  emit("stt_state", { state: "no_input", why: "silent" }); await sleep(100);
  const status = document.getElementById("status")?.textContent ?? "";
  t("a microphone that hears nothing at all is said in the status line", /hears nothing at all/.test(status), status);
  t("  and in the log", logged(/hears nothing at all/));

  emit("stt_state", { state: "listening", aec: true }); await sleep(100);
  const after = document.getElementById("status")?.textContent ?? "";
  t("sound again: the status line no longer says it hears nothing", !/hears nothing/.test(after) && /sound again/.test(after), after);
  t("echo cancellation back on: logged", logged(/echo cancellation back on/));
  m0 = mutes();
  await reply();
  t("  and replies no longer mute the microphone", mutes() === m0, `${mutes() - m0} mute(s)`);
};

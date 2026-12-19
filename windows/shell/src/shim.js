// Generated from the Mac shim (antdrive-helper-swift/Sources/TactApp/Shim.swift) by build.sh; see shell/src/main.rs.
(() => {
  const replies = new Map(); let nextReply = 1;
  // WebView2's postMessage is one way: each call carries a number, and the app answers with __tact.reply.
  const post = (op, a) => new Promise((resolve, reject) => { const r = nextReply++; replies.set(r, { resolve, reject }); window.ipc.postMessage(JSON.stringify({ op, a: a ?? {}, r })); });
  const listeners = new Map();   // "p<id>" -> { stdout: [fn], stderr: [fn], exit: [fn], close: [fn], error: [fn] }
  const callbacks = new Map();   // menu items, shortcuts and the menu bar item: number -> function
  let nextCallback = 1, nextProcess = 1;
  // Called by the app. Everything it passes arrives as arguments, never as script text.
  window.__tact = Object.freeze({
    reply(r, ok, v) { const p = replies.get(r); if (!p) return; replies.delete(r); if (ok) p.resolve(v); else p.reject(new Error(String(v))); },
    emit(id, kind, a, b) { for (const f of (listeners.get(id)?.[kind] ?? []).slice()) { try { f(a, b); } catch (e) { console.error(e); } } if (kind === "exit") { for (const f of (listeners.get(id)?.close ?? []).slice()) { try { f(a, b); } catch (e) { console.error(e); } } listeners.delete(id); } },
    fire(n, item) { const f = callbacks.get(n); if (f) { try { f(item ?? {}); } catch (e) { console.error(e); } } },
  });
  const toBase64 = (u8) => { let s = ""; for (let i = 0; i < u8.length; i += 0x8000) s += String.fromCharCode.apply(null, u8.subarray(i, i + 0x8000)); return btoa(s); };
  const fromBase64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
  const payload = (d, enc) => typeof d === "string" ? { data: d, enc: enc ?? "utf8" } : { data: toBase64(d instanceof Uint8Array ? d : new Uint8Array(d)), enc: "base64" };
  const template = (items) => (items ?? []).map((it) => {
    const o = { label: it.label ?? "", type: it.type ?? "normal", checked: !!it.checked, enabled: it.enabled !== false, href: it.href ?? null };
    if (typeof it.click === "function") { o.cb = nextCallback++; callbacks.set(o.cb, it.click); }
    if (Array.isArray(it.submenu)) o.submenu = template(it.submenu);
    return o;
  });
  const PERMS = ["notifications", "shortcuts", "menu-bar", "full-access"];
  // "overlay" (a transparent window drawn over the screen) isn't offered here: the helper draws the floating button itself.
  const permState = (n) => n === "overlay" ? "unavailable" : "granted";
  const allPerms = () => Object.fromEntries([...PERMS, "overlay"].map((n) => [n, permState(n)]));
  const desktop = Object.freeze({
    standalone: true,
    install: Object.freeze({ state: async () => "installed", request: async () => "installed", open: async () => "opened" }),
    permissions: Object.freeze({ state: async (n) => (n ? permState(n) : allPerms()), request: async () => allPerms(), manage: async () => {} }),
    os: Object.freeze({ homedir: () => post("os.homedir"), platform: async () => "win32", arch: async () => "x64" }),
    fs: Object.freeze({
      readFile: async (path, enc) => { const r = await post("fs.readFile", { path, enc: enc ?? "base64" }); return enc ? r : fromBase64(r); },
      writeFile: (path, d, enc) => post("fs.writeFile", { path, ...payload(d, enc), append: false }),
      appendFile: (path, d, enc) => post("fs.writeFile", { path, ...payload(d, enc), append: true }),
      mkdir: (path, o) => post("fs.mkdir", { path, recursive: !!o?.recursive }),
      readdir: (path) => post("fs.readdir", { path }),
      exists: (path) => post("fs.exists", { path }),
    }),
    childProcess: Object.freeze({
      spawn(command, args, options) {
        const id = "p" + nextProcess++;
        const L = { stdout: [], stderr: [], exit: [], close: [], error: [] };
        listeners.set(id, L);
        const started = post("proc.spawn", { id, command: String(command), args: (args ?? []).map(String), env: options?.env ?? null, cwd: options?.cwd ?? null });
        started.catch((e) => { for (const f of L.error.slice()) { try { f(e); } catch {} } listeners.delete(id); });
        const on = (list) => ({ on(ev, f) { if (ev === "data") list.push(f); } });
        return {
          pid: started.then((r) => r?.pid ?? null, () => null),
          stdout: on(L.stdout), stderr: on(L.stderr),
          stdin: { write: (d) => started.then(() => post("proc.write", { id, data: String(d) })), end: () => started.then(() => post("proc.end", { id })) },
          on(ev, f) { (L[ev] ??= []).push(f); },
          kill: (signal) => started.then(() => post("proc.kill", { id, signal: signal ?? "SIGTERM" })),
        };
      },
    }),
    window: Object.freeze({
      show: () => post("window.show"), hide: () => post("window.hide"),
      getBounds: () => post("window.getBounds"), setBounds: (b) => post("window.setBounds", b ?? {}),
      place: (p) => post("window.place", p ?? {}),
      // The window is this app's own: options are remembered and echoed, and never reload the page.
      setOptions: async (o) => { await post("window.setOptions", o ?? {}); return { applied: "now", reloading: false, options: o ?? {} }; },
      getOptions: async () => { const o = await post("window.getOptions"); return { options: o, applied: o }; },
      setIgnoreMouseEvents: (ignore) => post("window.setIgnoreMouseEvents", { ignore: !!ignore }),
      setVisibleOnAllWorkspaces: (visible) => post("window.setVisibleOnAllWorkspaces", { visible: !!visible }),
    }),
    Menu: Object.freeze({ popup: (t) => post("menu.popup", { items: template(t) }), setApplicationMenu: async () => {} }),
    app: Object.freeze({ dock: Object.freeze({ setIcon: (png) => post("dock.setIcon", { png: String(png) }), setBadge: async () => false, setProgress: async () => false, setMenu: async () => false }) }),
    globalShortcut: Object.freeze({
      register: (accelerator, f) => { const cb = nextCallback++; callbacks.set(cb, f); return post("shortcut.register", { accelerator: String(accelerator), cb }); },
      unregister: (accelerator) => post("shortcut.unregister", { accelerator: String(accelerator) }),
      unregisterAll: () => post("shortcut.unregister", {}),
    }),
    notification: Object.freeze({ show: (o) => post("notification.show", { body: String(o?.body ?? "").slice(0, 300) }) }),
    tray: Object.freeze({
      set: (o) => { let cb = null; if (typeof o?.click === "function") { cb = nextCallback++; callbacks.set(cb, o.click); } return post("tray.set", { title: o?.title ?? "", toolTip: o?.toolTip ?? "", menu: o?.menu ? template(o.menu) : null, cb }); },
      remove: () => post("tray.remove"),
    }),
    // For a test run: a task to start once the page is up (never set in a normal launch).
    startupTask: () => post("test.task"),
  });
  const claude = Object.freeze({ use: async (name) => (name === "desktop" ? desktop : null) });
  Object.defineProperty(window, "claude", { value: claude, writable: false, configurable: false });
})();

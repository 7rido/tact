"""Drives the Windows floating button (shell/src/pill.html) with real mouse input in Chromium (the
engine WebView2 is built on) and checks what it sends Tact.exe for each gesture, as the Mac's
Pill.swift does: click, double-click, two slow clicks, long press, right-click (menu), drag, a
button, and dwell-to-click (fills and clicks; never clicks once its button is gone; not restarted by
the page's updates). Needs Python Playwright."""
import json, sys
from playwright.sync_api import sync_playwright
ROOT = __file__.rsplit("/tests/", 1)[0]
src = open(ROOT + "/shell/src/pill.html").read().replace('<script>\n"use strict";', '<script>window.__log=[];window.ipc={postMessage:(m)=>{const o=JSON.parse(m); if(o.ev!=="layout") window.__log.push(o); else {const r=document.getElementById("root"); Object.assign(r.style,{right:"auto",bottom:"auto",width:o.w+"px",height:o.h+"px"});}}};</script><script>\n"use strict";')
bad = 0
def expect(name, got, want):
    global bad
    ok = got == want; bad += 0 if ok else 1
    print("ok  " if ok else "FAIL", name.ljust(12), json.dumps(got) if not ok else "")
clicks = lambda log: [m["data"]["button"] if m["ev"] == "pill_click" else m["ev"] for m in log]
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 500, "height": 200})
    pg.set_content(src)
    pg.evaluate('P.update({ state: "working", text: "Step 2: clicking Continue" })')
    box = pg.locator('#pill').bounding_box(); cx, cy = box["x"] + 30, box["y"] + box["height"] / 2
    def step(fn, wait=700):
        pg.evaluate('window.__log = []'); fn(); pg.wait_for_timeout(wait); return pg.evaluate('window.__log')
    expect("first click", clicks(step(lambda: pg.mouse.click(cx, cy))), ["left"])
    expect("click", clicks(step(lambda: pg.mouse.click(cx, cy))), ["left"])
    expect("double", clicks(step(lambda: pg.mouse.dblclick(cx, cy))), ["double"])
    def slow(): pg.mouse.click(cx, cy); pg.wait_for_timeout(650); pg.mouse.click(cx, cy)
    expect("two slow", clicks(step(slow)), ["left", "left"])
    def long(): pg.mouse.move(cx, cy); pg.mouse.down(); pg.wait_for_timeout(700); pg.mouse.up()
    expect("long press", clicks(step(long)), ["long"])
    expect("right-click", clicks(step(lambda: pg.mouse.click(cx, cy, button="right"))), ["right", "menu"])
    def drag(): pg.mouse.move(cx, cy); pg.mouse.down(); pg.mouse.move(cx + 20, cy + 5, steps=4); pg.mouse.up()
    d = step(drag)
    expect("drag", (clicks(d)[-1], round(sum(m.get("dx", 0) for m in d)), "left" in clicks(d)), ("dragend", 20, False))
    ask = 'P.update({ state: "confirm", text: "Needs your OK", actions: [{ id: "no", title: "Cancel" }, { id: "yes", title: "Do it" }] })'
    pg.evaluate(ask); pg.wait_for_timeout(300)
    y = pg.locator('.btn.primary').bounding_box()
    expect("Do it", clicks(step(lambda: pg.mouse.click(y["x"] + y["width"] / 2, y["y"] + y["height"] / 2))), ["yes"])
    pg.evaluate('P.settings({ dwellMs: 600 })'); pg.wait_for_timeout(300)
    def dwell(): pg.mouse.move(1, 1); pg.mouse.move(y["x"] + 10, y["y"] + 8)
    expect("dwell", clicks(step(dwell, 900)), ["yes"])
    pg.mouse.move(1, 1); pg.wait_for_timeout(100)
    def cut(): pg.mouse.move(y["x"] + 10, y["y"] + 8); pg.wait_for_timeout(250); pg.evaluate('P.update({ state: "working", text: "Working" })')
    expect("dwell cut", clicks(step(cut, 900)), [])
    cd = lambda t: f'P.update({{ state: "countdown", text: "{t}", actions: [{{ id: "cancel", title: "Cancel" }}, {{ id: "now", title: "Now" }}] }})'
    pg.evaluate(cd("In 3 s")); pg.wait_for_timeout(200)
    n = pg.locator('.btn.primary').bounding_box()
    def kept():
        pg.mouse.move(1, 1); pg.mouse.move(n["x"] + 10, n["y"] + 8)
        for t in ["In 2 s", "In 1 s"]: pg.wait_for_timeout(250); pg.evaluate(cd(t))
    expect("dwell kept", clicks(step(kept, 500)), ["now"])
    b.close()
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)

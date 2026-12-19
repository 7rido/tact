"""Draws the guide marks with the Windows overlay (shell/src/overlay.html) in headless Chrome and puts
them next to the Mac helper's own drawing of the same scene (its ANTDRIVE_DRAW_SNAPSHOT picture).
Usage: overlay_compare.py <scene.json> <mac.png> <out dir> [settings.json] [name]. Positions are
screen points, top-left; settings are the page's (overlay_color, overlay_text_size, high_contrast)."""
import json, subprocess, sys, os
from PIL import Image
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
scene, mac, out = json.load(open(sys.argv[1])), sys.argv[2], sys.argv[3]
st = json.load(open(sys.argv[4])) if len(sys.argv) > 4 else {}
name = sys.argv[5] if len(sys.argv) > 5 else "compare"
looks = {"reduceMotion": True, **({"color": st["overlay_color"]} if "overlay_color" in st else {}),
         **({"textSize": st["overlay_text_size"]} if "overlay_text_size" in st else {}),
         **({"highContrast": st["high_contrast"]} if "high_contrast" in st else {})}
CH = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
def to_item(it):  # what overlay.rs sends: a rect for every item ("at"/"to" is a 28 px box around the point)
    r = it.get("frame") or [it.get("at", it.get("to"))[0] - 14, it.get("at", it.get("to"))[1] - 14, 28, 28]
    return {k: v for k, v in {"shape": it["shape"], "rect": r, "from": it.get("from"), "text": it.get("text"), "step": it.get("step")}.items() if v is not None}
src = open(ROOT + "/shell/src/overlay.html").read()
src = src.replace('<script>\n"use strict";', '<script>window.ipc={postMessage:()=>{}};</script><script>\n"use strict";')
src = src.replace("html, body { margin: 0; background: transparent;", "html, body { margin: 0; background: rgb(237,237,237);")
src = src.replace('send({ ev: "ready" });', 'send({ ev: "ready" }); O.settings(%s); O.draw(%s, 0, true);' % (json.dumps(looks), json.dumps([to_item(i) for i in scene])))
open(out + "/win.html", "w").write(src)
m = Image.open(mac); w, h = m.size[0] // 2, m.size[1] // 2
subprocess.run([CH, "--headless=new", "--user-data-dir=" + os.path.join(out, "chrome-profile"), "--no-first-run", "--use-mock-keychain", "--password-store=basic", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=2", f"--window-size={w},{h}",
                "--virtual-time-budget=800", f"--screenshot={out}/win.png", f"file://{out}/win.html"], capture_output=True)
box = (0, 0, 2100, 1000) if name == "compare" else (0, 0) + m.size
bg = Image.new("RGBA", m.size, (237, 237, 237, 255)); bg.alpha_composite(m.convert("RGBA"))  # the Mac picture is see-through
a, b = bg.convert("RGB").crop(box), Image.open(out + "/win.png").convert("RGB").crop(box)
both = Image.new("RGB", (a.width, a.height * 2 + 20), (40, 40, 40)); both.paste(a, (0, 0)); both.paste(b, (0, a.height + 20))
both.resize((both.width // 2, both.height // 2)).save(f"{out}/{name}.png"); print(f"{out}/{name}.png")

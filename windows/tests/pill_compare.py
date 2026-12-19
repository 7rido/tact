"""Draws the Windows floating button (shell/src/pill.html) in headless Chrome in the same five states
as the Mac button's pictures (app/images at the top of the repository, made by tests/tools/shots.py there: scale 1.4,
text 1.25, orb 1.2, on a dark backdrop, at 2x) and puts them side by side: out/compare.png."""
import json, os, subprocess, sys
from PIL import Image, ImageDraw
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
MAC = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "app", "images")  # the Mac's pictures, at the top of the repository
CH = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
STATES = [("1-waiting", {"state": "paused", "text": ""}, None, 1500),
          ("2-listening", {"state": "listening", "text": "Open Safari"}, 0.7, 1500),
          ("3-working", {"state": "working", "text": "Step 2: clicking Continue", "progress": 0.5}, None, 1500),
          ("4-asking", {"state": "confirm", "text": "Needs your OK", "actions": [{"id": "no", "title": "Cancel"}, {"id": "yes", "title": "Do it"}],
                        "bubble": "Move \"notes.txt\" to the Trash? Say do it, or cancel.", "bubble_ms": 0}, None, 1500),
          ("5-done", {"state": "done", "text": "Done", "fx": "done", "bubble": "The weather in Paris: 12 degrees and cloudy.", "bubble_ms": 0}, None, 500)]
src = open(ROOT + "/shell/src/pill.html").read()
# Stands in for Tact.exe: the window takes the size the button asks for (#root plays the window).
src = src.replace('<script>\n"use strict";', '<script>window.ipc={postMessage:(m)=>{const o=JSON.parse(m); if(o.ev==="layout"&&o.w){const r=document.getElementById("root"); Object.assign(r.style,{right:"auto",bottom:"auto",width:o.w+"px",height:o.h+"px"});}}};</script><script>\n"use strict";')
src = src.replace('html, body { margin: 0; background: transparent;', 'html, body { margin: 0; background: rgb(43,48,61);')
rows = []
for name, msg, lv, budget in STATES:
    js = f"P.settings({{scale:1.4,textScale:1.25,orbScale:1.2,reduceMotion:false}}); P.update({json.dumps(msg)});" + (f"P.level({lv});" if lv else "")
    open(f"{OUT}/{name}.html", "w").write(src.replace("</script></body>", js + "\n</script></body>"))
    subprocess.run([CH, "--headless=new", "--user-data-dir=" + os.path.join(OUT, "chrome-profile"), "--no-first-run", "--use-mock-keychain", "--password-store=basic", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=2", "--window-size=420,200",
                    f"--virtual-time-budget={budget}", f"--screenshot={OUT}/{name}.png", f"file://{OUT}/{name}.html"], capture_output=True)
    b = Image.open(f"{OUT}/{name}.png").convert("RGB"); bg = (43, 48, 61); px = b.load(); W, H = b.size
    pts = [(x, y) for x in range(0, W, 2) for y in range(0, H, 2) if sum(abs(px[x, y][i] - bg[i]) for i in range(3)) > 12]
    if pts: b = b.crop((max(0, min(p[0] for p in pts) - 28), max(0, min(p[1] for p in pts) - 28), min(W, max(p[0] for p in pts) + 28), min(H, max(p[1] for p in pts) + 28)))
    rows.append((name, Image.open(f"{MAC}/{name}.png").convert("RGB"), b))
W = max(a.width + b.width for _, a, b in rows) + 60; H = sum(max(a.height, b.height) + 30 for _, a, b in rows)
out = Image.new("RGB", (W, H), (20, 20, 20)); d = ImageDraw.Draw(out); y = 0
for n, a, b in rows:
    d.text((5, y + 2), n + "   left: Mac   right: Windows", fill=(200, 200, 200)); y += 16
    out.paste(a, (0, y)); out.paste(b, (a.width + 40, y)); y += max(a.height, b.height) + 14
out.save(f"{OUT}/compare.png"); print(f"{OUT}/compare.png")

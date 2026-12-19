"""Reads awkward PDFs through the built helper (stand-in backend, scratch home) and checks that every
line on its standard output is still JSON: the PDF library prints notes, which must never reach the
page. Usage: pdf_stdout_check.py <helper> <scratch dir>"""
import json, os, shutil, subprocess, sys, time
exe, work = sys.argv[1], sys.argv[2]
shutil.rmtree(work, ignore_errors=True); home = work + "/home"; os.makedirs(home + "/pdfs")

def pdf(objs, extra_trailer=b"", broken_xref=False):
    out = b"%PDF-1.4\n"; offs = []
    for i, o in enumerate(objs, 1): offs.append(len(out)); out += b"%d 0 obj\n" % i + o + b"\nendobj\n"
    x = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1) + b"".join(b"%010d 00000 n \n" % (o + (37 if broken_xref else 0)) for o in offs)
    return out + b"trailer\n<< /Size %d /Root 1 0 R %s>>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, extra_trailer, x)
def stream(s): return b"<< /Length %d >>\nstream\n" % len(s) + s + b"\nendstream"
page = lambda font: [b"<< /Type /Catalog /Pages 2 0 R >>", b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
    stream(b"BT /F1 18 Tf 20 100 Td (Grey heron) Tj ET"), font]
# A font that isn't one of the 14 core fonts and has no widths: the library prints "no widths and not core font".
odd = page(b"<< /Type /Font /Subtype /Type1 /BaseFont /MadeUpFont /Encoding << /Differences [72 /notaglyphname] >> >>")
many = [b"<< /Type /Catalog /Pages 2 0 R >>", b"<< /Type /Pages /Kids [%s] /Count 300 >>" % b" ".join(b"%d 0 R" % (4 + i * 2) for i in range(300)),
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
for i in range(300):
    many += [b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 200] /Contents %d 0 R /Resources << /Font << /F1 3 0 R >> >> >>" % (5 + i * 2),
             stream(b"BT /F1 12 Tf 20 100 Td (Page %d of the long one) Tj ET" % (i + 1))]
files = {"odd-font.pdf": pdf(odd), "broken-xref.pdf": pdf(page(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"), broken_xref=True),
         "300-pages.pdf": pdf(many), "garbage.pdf": os.urandom(5000), "cut-off.pdf": pdf(odd)[:300],
         "plain.pdf": open(os.path.dirname(os.path.abspath(__file__)) + "/fixtures/hello.pdf", "rb").read()}
for n, b in files.items(): open(f"{home}/pdfs/{n}", "wb").write(b)

env = dict(os.environ, TACT_TEST_HOME=home, TACT_TEST_TRASH=work + "/bin")
p = subprocess.Popen([exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, bufsize=1, env=env)
lines = [p.stdout.readline()]
bad = 0
def t(name, ok, extra=""):
    global bad; bad += 0 if ok else 1; print("ok  " if ok else "FAIL", name, ("| " + str(extra)[:200]) if extra != "" else "")
def call(i, x):
    p.stdin.write(json.dumps({"id": i, "cmd": "act", "args": {"actions": [x], "settle_ms": 0}}) + "\n"); p.stdin.flush()
    while True:
        l = p.stdout.readline(); lines.append(l)
        try: m = json.loads(l)
        except Exception: return None
        if m.get("id") == i: return m["result"]["results"][0]
res = {}
for i, n in enumerate(files, 1):
    t0 = time.time(); res[n] = (call(i, {"action": "files", "op": "read", "path": f"~/pdfs/{n}"}), time.time() - t0)
    print(f"     {n}: {'ok' if (res[n][0] or {}).get('ok') else (res[n][0] or {}).get('error')} in {res[n][1]:.2f}s")
f = call(99, {"action": "files", "op": "find", "text": "heron", "in": "~/pdfs"})
p.stdin.write(json.dumps({"id": 100, "cmd": "shutdown"}) + "\n"); p.stdin.flush()
try: lines += p.stdout.readlines()
except Exception: pass
p.wait(5)
notjson = [l for l in lines if l.strip() and not l.strip().startswith("{")]
t("every line the helper wrote is JSON (none of the PDF library's notes got through)", not notjson, notjson[:3])
t("a plain PDF reads", res["plain.pdf"][0]["ok"] and "Blue heron" in res["plain.pdf"][0]["output"]["text"], res["plain.pdf"][0])
t("the odd-font PDF answers (text or a plain refusal)", res["odd-font.pdf"][0] is not None, res["odd-font.pdf"][0])
t("garbage and a cut-off file are refused plainly", not res["garbage.pdf"][0]["ok"] and not res["cut-off.pdf"][0]["ok"], (res["garbage.pdf"][0], res["cut-off.pdf"][0]))
long = res["300-pages.pdf"][0]
t("300 pages: only the first 40 come back, within 8 s", long["ok"] and "Page 40 of" in long["output"]["text"] and "Page 41 of" not in long["output"]["text"] and res["300-pages.pdf"][1] < 9, (long.get("error"), res["300-pages.pdf"][1]))
t("find by words looks inside PDFs too", f and f["ok"] and any(i["name"] == "plain.pdf" for i in f["output"]["items"]), f)
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)

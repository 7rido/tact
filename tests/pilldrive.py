# Runs an Antdrive task and answers the floating button: argv[2] is a list like "no" or "yes,undo".
import subprocess, threading, time, json, os, sys, re
LOG=os.path.expanduser("~/Library/Logs/Antdrive/actions-"+time.strftime("%Y-%m-%d",time.gmtime())+".jsonl")
S=os.path.dirname(os.path.abspath(__file__))
p=subprocess.Popen([os.path.expanduser("~/.antdrive/bin/antdrive-helper")],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,bufsize=1,env=dict(os.environ,ANTDRIVE_NO_REFOCUS="1"))
res={};n=[0]
def rd():
    for l in p.stdout:
        o=json.loads(l)
        if "id" in o: res[o["id"]]=o
threading.Thread(target=rd,daemon=True).start()
def call(cmd,args=None):
    n[0]+=1;i=n[0];o={"id":i,"cmd":cmd}
    if args is not None:o["args"]=args
    p.stdin.write(json.dumps(o)+"\n");p.stdin.flush()
    while i not in res: time.sleep(0.005)
    return res[i]
call("settings",{"cursor_speed":0,"click_effects":False})
o=call("observe",{"max_side":1512,"max_elements":1})["result"]; ts=o["image"]["to_screen"]
def click(x,y): return call("act",{"actions":[{"action":"left_click","coordinate":[round(x/ts),round(y/ts)]}]})["result"]["results"][0]
def find(pid,role,title):
    for l in subprocess.run([S+"/axfind",pid,role],capture_output=True,text=True).stdout.splitlines():
        parts=l.split(None,5)
        if len(parts)==6 and parts[5].split("|")[0]==title and int(parts[3])>0: return (int(parts[1])+int(parts[3])/2,int(parts[2])+int(parts[4])/2)
apid=subprocess.run(["pgrep","-f","Antdrive.app/Contents/MacOS/artifact-app"],capture_output=True,text=True).stdout.split()[0]
fx=find(apid,"AXTextField","")
for l in subprocess.run([S+"/axfind",apid,"AXTextField"],capture_output=True,text=True).stdout.splitlines():
    if "Type a task" in l: _,x,y,w,h=l.split()[:5]; fx=(int(x)+int(w)/2,int(y)+int(h)/2)
if fx is None:
    # Floating-button mode hides the panel: right-click the button, "Show Antdrive panel".
    for hp in subprocess.run(["pgrep","-f","^"+os.path.expanduser("~/.antdrive/bin/antdrive-helper")+"$"],capture_output=True,text=True).stdout.split():
        w=[l.split() for l in subprocess.run([S+"/axfind",hp,"AXWindow"],capture_output=True,text=True).stdout.splitlines() if l.startswith("AXWindow")]
        # The floating button's window is 64 pt high (76 with the large button setting) and as wide
        # as what it shows: square when idle, several hundred points while it says something.
        w=[x for x in w if x[4] in ("64","76") and int(x[3])>=int(x[4])]
        if w:
            x,y=int(w[0][1])+int(w[0][4])//2,int(w[0][2])+int(w[0][4])//2  # its left end, on the orb
            call("act",{"actions":[{"action":"right_click","coordinate":[round(x/ts),round(y/ts)]}]}); time.sleep(0.7)
            mi=[l.split() for l in subprocess.run([S+"/axfind",hp,"AXMenuItem"],capture_output=True,text=True).stdout.splitlines() if "Show Antdrive panel" in l]
            if mi: click(int(mi[0][1])+60,int(mi[0][2])+12); time.sleep(2)
            break
    for l in subprocess.run([S+"/axfind",apid,"AXTextField"],capture_output=True,text=True).stdout.splitlines():
        if "Type a task" in l: _,x,y,w_,h=l.split()[:5]; fx=(int(x)+int(w_)/2,int(y)+int(h)/2)
if fx is None:
    print("PILLDRIVE: could not find Antdrive's task field or its floating button"); call("shutdown"); sys.exit(3)
task=sys.argv[1]; plan=[x for x in (sys.argv[2] if len(sys.argv)>2 else "").split(",") if x]
size=os.path.getsize(LOG)
click(*fx); time.sleep(0.2)
call("act",{"actions":[{"action":"key","text":"cmd+a"},{"action":"type","text":task},{"action":"key","text":"Return"}]})
names={"yes":"Do it","no":"Cancel","undo":"Undo"}
t0=time.time()
while time.time()-t0<150:
    time.sleep(0.4)
    new=open(LOG,"rb").read()[size:].decode()
    if '"say"' in new and '"task"' in new: break
    if plan:
        for hp in subprocess.run(["pgrep","-f","bin/antdrive-helper$"],capture_output=True,text=True).stdout.split():
            b=find(hp,"AXButton",names[plan[0]])
            if b and plan[0]=="yes":
                # Trash/Delete steps: approve only the exact test item named in argv[3]; else Cancel.
                q=" ".join(l for l in subprocess.run([S+"/axfind",hp,"AXStaticText"],capture_output=True,text=True).stdout.splitlines() if "Needs your OK" not in l)
                if re.search(r"backspace|delete|trash",q,re.I):
                    want=sys.argv[3] if len(sys.argv)>3 else None
                    named=re.findall(r'"([^"]+)"',q)
                    print("asks:",q[-160:])
                    if not want or want not in named:
                        print("TARGET MISMATCH: cancelling (fail)"); b=find(hp,"AXButton","Cancel") or b; plan[0]="no"
            if b:
                time.sleep(1.5 if plan[0]=="undo" else 0.6)
                print(f"pressing {names[plan[0]]} at {b}:", click(*b).get("ok")); plan.pop(0); break
for l in open(LOG,"rb").read()[size:].decode().splitlines():
    e=json.loads(l)
    if "ui" in e: print("UI:", e["ui"][:200])
    elif "action" in e: print("ACT:", json.dumps(e["action"])[:120], [x.get("ok") for x in e["result"].get("results",[])])
    elif "say" in e: print("RESULT:", e["say"], "|", e["stats"][:80])
    else: print("LOG:", json.dumps(e)[:160])
call("shutdown")

import sys, os, time, subprocess, json
sys.path.insert(0, os.path.expanduser("~/AntdriveTests/tools"))
from hdrive import H, read_log
S=os.path.dirname(os.path.abspath(__file__)); PORT=47993; SEEN=S+"/mock-seen3.jsonl"; open(SEEN,"w").close()
T=os.path.expanduser("~/AntdriveTests"); LOG=T+"/.tt-clip.jsonl"
srv=subprocess.Popen([sys.executable,"-I",S+"/mockllm.py",str(PORT),SEEN])
os.environ["ANTDRIVE_TEST_KEY"]="test-key-123"
h=H()
tt=None
try:
    h.call("watch",{"on":True,"max_side":1280,"film":True})
    tt=subprocess.Popen([T+"/tools/AntdriveTestTarget", LOG, T+"/moving.html", "--top"]); time.sleep(5.0)   # a turning hand, on top for a few seconds
    o=h.call("observe",{"max_side":1280,"max_elements":1,"clip":4,"film":3})
    tt.terminate(); tt=None
    c=o.get("clip"); print("clip:", {k:v for k,v in (c or {}).items() if k!="path"}, "| film frames:", len(o["film"]))
    if c:
        print(subprocess.run([S+"/clipinfo", c["path"]],capture_output=True,text=True).stdout.strip())
        r=h.call("llm",{"rid":"v","provider":"test","base_url":f"http://127.0.0.1:{PORT}","model":"m1","prompt":"which way is the hand turning?","videos":[c["path"]],"images":[o["image"]["path"]],"video_extra":{"fps":5}})
        print("sent with a clip:", bool(r["text"]), "| server saw:", open(SEEN).read().strip()[:260])
        os.remove(c["path"])          # a recording of the real screen: not kept
    for f in o["film"]: 
        try: os.remove(f["path"])
        except OSError: pass
    try: os.remove(o["image"]["path"])
    except OSError: pass
finally:
    h.close(); srv.terminate()
    if tt: tt.terminate()
    time.sleep(0.3)
    try: os.remove(LOG)
    except OSError: pass

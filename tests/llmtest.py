import sys, os, time, subprocess, json, threading
S=os.path.dirname(os.path.abspath(__file__)); PORT=47991; SEEN=S+"/mock-seen.jsonl"
open(SEEN,"w").close()
srv=subprocess.Popen([sys.executable,"-I",S+"/mockllm.py",str(PORT),SEEN]); time.sleep(0.6)
def helper(env):
    p=subprocess.Popen([sys.argv[1]],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True,bufsize=1,env=dict(os.environ,ANTDRIVE_NO_DISCLAIM="1",**env))
    res={}; ev=[]
    def rd():
        for l in p.stdout:
            o=json.loads(l)
            (res.__setitem__(o["id"],o) if "id" in o else ev.append(o))
    threading.Thread(target=rd,daemon=True).start()
    n=[0]
    def send(cmd,args=None):
        n[0]+=1; p.stdin.write(json.dumps({"id":n[0],"cmd":cmd,"args":args or {}})+"\n"); p.stdin.flush(); return n[0]
    def call(cmd,args=None,t=20):
        i=send(cmd,args); t0=time.time()
        while i not in res and time.time()-t0<t: time.sleep(0.01)
        return res.get(i)
    return p,call,send,res,ev
base=f"http://127.0.0.1:{PORT}"
try:
    p,call,send,res,ev=helper({"ANTDRIVE_TEST_KEY":"test-key-123"})
    r=call("llm",{"rid":"a","provider":"test","base_url":base,"model":"m1","prompt":"hello planner","extra":{"thinking":{"type":"disabled"},"model":"evil"},"max_tokens":500})
    d="".join(e["data"]["text"] for e in ev if e.get("event")=="llm_delta" and e["data"]["rid"]=="a")
    print("1 stream ok:", r["ok"], "| deltas", sum(1 for e in ev if e.get("event")=="llm_delta"), "| joined == text:", d==r["result"]["text"], "| first ms", r["result"]["ms_first"], "| usage", r["result"]["usage"])
    print("  lines:", r["result"]["text"].split("\n"))
    r=call("llm",{"rid":"b","provider":"test","base_url":base,"model":"m1","prompt":"x","images":["/etc/hosts"]}); print("2 foreign file as a picture:", r["ok"], r.get("error",{}).get("message"))
    r=call("llm",{"rid":"c","provider":"test","base_url":"http://example.com","model":"m1","prompt":"x"}); print("3 plain http elsewhere:", r["ok"], r["error"]["message"])
    r=call("llm",{"rid":"d","provider":"test","base_url":base,"model":"redirect-me","prompt":"x"}); print("4 redirect:", r["ok"], r["error"]["message"])
    i=send("llm",{"rid":"e","provider":"test","base_url":base,"model":"slow","prompt":"x"}); time.sleep(0.9); call("llm_cancel",{"rid":"e"}); time.sleep(0.4); print("5 cancel:", res.get(i,{}).get("error",{}).get("code"))
    call("shutdown"); 
    p,call,send,res,ev=helper({"ANTDRIVE_TEST_KEY":"wrong"})
    r=call("llm",{"rid":"f","provider":"test","base_url":base,"model":"m1","prompt":"x"}); print("6 wrong key:", r["ok"], r["error"]["message"])
    call("shutdown")
    p,call,send,res,ev=helper({})
    r=call("llm",{"rid":"g","provider":"nokey-provider","base_url":"https://api.deepseek.com","model":"deepseek-flash","prompt":"x"}); print("7 no key saved:", r["ok"], r["error"]["message"])
    r=call("key_status",{"items":[{"provider":"deepseek","base_url":"https://api.deepseek.com"}]}); print("8 status:", r["result"])
    call("shutdown")
    print("server saw:"); [print("  ",l.strip()) for l in open(SEEN)]
finally:
    srv.terminate()

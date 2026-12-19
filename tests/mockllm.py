# A stand-in for an OpenAI-style provider on this Mac: POST /chat/completions, streamed.
import http.server, json, sys, time, threading
PORT=int(sys.argv[1]); SEEN=sys.argv[2]
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def do_POST(self):
        body=json.loads(self.rfile.read(int(self.headers.get("Content-Length","0"))) or b"{}")
        auth=self.headers.get("Authorization","")
        c=body.get("messages",[{}])[-1].get("content")
        rec={"path":self.path,"auth_ok":auth=="Bearer test-key-123","model":body.get("model"),"stream":body.get("stream"),"extra_thinking":body.get("thinking"),
             "images":sum(1 for x in c if x.get("type")=="image_url") if isinstance(c,list) else 0,"videos":[{"mime":x["video_url"]["url"][:22],"b64_chars":len(x["video_url"]["url"]),"extra":{k:v for k,v in x["video_url"].items() if k!="url"}} for x in c if x.get("type")=="video_url"] if isinstance(c,list) else [],"order":[x.get("type") for x in c] if isinstance(c,list) else ["text"],"prompt_chars":len(c if isinstance(c,str) else next(x["text"] for x in c if x["type"]=="text")),"max_tokens":body.get("max_tokens")}
        open(SEEN,"a").write(json.dumps(rec)+"\n")
        if auth!="Bearer test-key-123":
            self.send_response(401); self.send_header("Content-Type","application/json"); self.end_headers(); self.wfile.write(b'{"error":{"message":"Authentication Fails"}}'); return
        if body.get("model")=="redirect-me":
            self.send_response(302); self.send_header("Location","https://example.com/chat/completions"); self.end_headers(); return
        self.send_response(200); self.send_header("Content-Type","text/event-stream"); self.end_headers()
        lines=['{"thought":"mock plan","risk":"none"}\n','{"do":{"action":"key","text":"Down"}}\n','{"end":true,"done":true,"say":"Mock done."}']
        self.wfile.write(b": keep-alive\n\n"); self.wfile.flush()
        for l in lines:
            for i in range(0,len(l),12):
                self.wfile.write(("data: "+json.dumps({"object":"chat.completion.chunk","choices":[{"delta":{"content":l[i:i+12],"reasoning_content":None}}]})+"\n\n").encode()); self.wfile.flush(); time.sleep(0.03 if body.get("model")!="slow" else 0.4)
        self.wfile.write(("data: "+json.dumps({"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":10,"completion_tokens":20}})+"\n\ndata: [DONE]\n\n").encode()); self.wfile.flush()
http.server.ThreadingHTTPServer(("127.0.0.1",PORT),H).serve_forever()

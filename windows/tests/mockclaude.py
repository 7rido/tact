# Copied from the repository's tests/mockclaude.py, plus a "Click Send" task for the ask-first check
# and a harmless "Press the Café button" click (the stand-in helper's own element; nothing real is pressed).
# A stand-in for Claude's Messages API on this Mac, for testing Tact.app without a real key.
#   POST /v1/messages (streamed as server-sent events), GET /v1/models
# It checks what a real call must carry (key header, version header, body shape) and answers each
# task with the plan a sensible model would give. It never writes the prompt anywhere: prompts hold
# what is on the screen. One line per request goes to the file named in argv[2].
import json, sys, re, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
PORT, LOG = int(sys.argv[1]), sys.argv[2]
SB = "~/Antdrive Self-Test"
def J(*lines): return "\n".join(json.dumps(l) for l in lines)
def plan(prompt):
    task = (re.search(r"\nTask: (.*)", prompt) or [None, ""])[1]
    if "A Mac agent says it finished" in prompt: return '{"complete": true, "why": "", "say": "Verified."}'
    if "hardly make out" in task: return J({"thought": "they mean my own text", "risk": "none"}, {"do": {"action": "appearance", "part": "text", "size": "bigger"}}, {"end": True, "done": True, "say": "Bigger."})
    if "hello.txt that says" in task: return J({"thought": "one file step", "risk": "none"}, {"do": {"action": "files", "op": "write", "path": SB + "/hello.txt", "text": "blue heron"}}, {"end": True, "done": True, "say": "Made hello.txt."})
    if task.startswith("What does the file"):
        if "Result of files read" in prompt: return J({"thought": "I have it", "risk": "none"}, {"end": True, "done": True, "say": "It says: blue heron."})
        return J({"thought": "read it first", "risk": "none"}, {"do": {"action": "files", "op": "read", "path": SB + "/hello.txt"}}, {"end": True, "done": False, "say": ""})
    if "to the Trash" in task: return J({"thought": "trash it", "risk": "delete"}, {"do": {"action": "files", "op": "trash", "path": SB + "/hello.txt"}}, {"end": True, "done": True, "say": "In the Trash."})
    if task.startswith("Press the Caf"): return J({"thought": "a plain button", "risk": "none"}, {"do": {"action": "left_click", "element": "e1"}}, {"end": True, "done": True, "say": "Pressed."})
    if task.startswith("Click Send"): return J({"thought": "send it", "risk": "send"}, {"do": {"action": "left_click", "element": "e3"}}, {"end": True, "done": True, "say": "Sent."})
    return J({"thought": "nothing to do here", "risk": "none"}, {"end": True, "done": True, "say": "Hello from the stand-in. Nothing went to the Trash."})
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def note(self, **k):
        with open(LOG, "a") as f: f.write(json.dumps(k) + "\n")
    def bad(self, code, msg):
        body = json.dumps({"type": "error", "error": {"type": "invalid_request_error", "message": msg}}).encode()
        self.send_response(code); self.send_header("content-type", "application/json"); self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        ok = self.headers.get("x-api-key") == "test-key" and self.headers.get("anthropic-version") == "2026-10-21"
        self.note(path=self.path, ok=ok)
        if not ok: return self.bad(401, "bad key")
        body = json.dumps({"data": [{"id": m} for m in ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]]}).encode()
        self.send_response(200); self.send_header("content-type", "application/json"); self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("content-length", "0")))
        try: b = json.loads(raw)
        except Exception: return self.bad(400, "not json")
        content = (b.get("messages") or [{}])[0].get("content")
        parts = content if isinstance(content, list) else [{"type": "text", "text": content}]
        prompt = next((p.get("text", "") for p in parts if p.get("type") == "text"), "")
        images = [p for p in parts if p.get("type") == "image"]
        problems = []
        if self.path != "/v1/messages": problems.append("path " + self.path)
        if self.headers.get("x-api-key") != "test-key": problems.append("x-api-key")
        if self.headers.get("authorization"): problems.append("an Authorization header (this API takes x-api-key)")
        if self.headers.get("anthropic-version") != "2026-10-21": problems.append("anthropic-version")
        if not isinstance(b.get("max_tokens"), int) or b["max_tokens"] < 1024: problems.append("max_tokens")
        if b.get("stream") is not True: problems.append("stream")
        for k in ("temperature", "top_p", "top_k", "thinking"):
            if k in b: problems.append(k + " must not be sent")
        if b.get("model") in ("claude-opus-5-5", "claude-sonnet-5-5"):
            if b.get("fallbacks") != "default" or self.headers.get("anthropic-beta") != "server-side-fallback-2026-07-01": problems.append("fallbacks")
        elif "fallbacks" in b: problems.append("fallbacks on a model that has none")
        for im in images:
            s = im.get("source", {})
            if s.get("type") != "base64" or s.get("media_type") != "image/jpeg" or not s.get("data"): problems.append("image block")
        task = (re.search(r"\nTask: (.*)", prompt) or [None, "(a short question)"])[1][:60]
        # Only the name of the app the prompt says is in front (never the rest of what was on screen).
        front = (re.search(r"\nApp: ([^\n(·|,]{1,40})", prompt) or [None, "?"])[1].strip()
        system = b.get("system"); system = " ".join(x.get("text", "") for x in system) if isinstance(system, list) else str(system or "")
        self.note(path=self.path, model=b.get("model"), effort=(b.get("output_config") or {}).get("effort"), images=len(images), task=task, front=front, problems=problems,
                  windows_rule="THIS COMPUTER IS A WINDOWS PC" in system + prompt)
        if problems: return self.bad(400, "; ".join(problems))
        self.send_response(200); self.send_header("content-type", "text/event-stream"); self.end_headers()
        def ev(name, data): self.wfile.write(f"event: {name}\ndata: {json.dumps(data)}\n\n".encode()); self.wfile.flush()
        ev("message_start", {"type": "message_start", "message": {"id": "msg_test", "type": "message", "role": "assistant", "model": b["model"], "content": []}})
        # a thinking block first, as the real models send: its text must not reach the plan
        ev("content_block_start", {"type": "content_block_start", "index": 0, "content_block": {"type": "thinking", "thinking": ""}})
        ev("content_block_delta", {"type": "content_block_delta", "index": 0, "delta": {"type": "thinking_delta", "thinking": "{\"do\":{\"action\":\"left_click\",\"coordinate\":[1,1]}}"}})
        ev("content_block_stop", {"type": "content_block_stop", "index": 0})
        ev("content_block_start", {"type": "content_block_start", "index": 1, "content_block": {"type": "text", "text": ""}})
        text = plan(prompt)
        for i in range(0, len(text), 37):
            ev("content_block_delta", {"type": "content_block_delta", "index": 1, "delta": {"type": "text_delta", "text": text[i:i + 37]}}); time.sleep(0.01)
        ev("content_block_stop", {"type": "content_block_stop", "index": 1})
        ev("message_delta", {"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": {"output_tokens": 50}})
        ev("message_stop", {"type": "message_stop"})
ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()

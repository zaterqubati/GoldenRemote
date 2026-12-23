"""Host side: receives progress and evidence from the VM, takes console screenshots, stops when the test is finished."""
import http.server, os, socket, subprocess, sys, threading, time
E=os.path.abspath("evidence"); os.makedirs(E,exist_ok=True); done=threading.Event(); T=time.time(); LIMIT=int(sys.argv[1])
def say(m): print(f"[{(time.time()-T)/60:5.1f} min] {m}",flush=True)
class H(http.server.BaseHTTPRequestHandler):
    def body(s): return s.rfile.read(int(s.headers.get("Content-Length") or 0))
    def ok(s): s.send_response(200); s.send_header("Content-Length","0"); s.end_headers()
    def do_POST(s):
        m=s.body().decode("utf8","replace"); s.ok(); say("VM: "+m)
        if m=="finished": done.set()
    def do_PUT(s):
        if s.headers.get("Expect"): pass
        b=s.body(); open(os.path.join(E,os.path.basename(s.path)),"wb").write(b); s.ok()
    def log_message(s,*a): pass
H.protocol_version="HTTP/1.1"
v=http.server.ThreadingHTTPServer(("127.0.0.1",8000),H); threading.Thread(target=v.serve_forever,daemon=True).start()
def shot(n):
    try:
        c=socket.socket(socket.AF_UNIX); c.connect("/tmp/mon"); c.recv(4096); c.sendall(f"screendump /tmp/s.ppm\n".encode()); time.sleep(1.5); c.close()
        subprocess.run(["convert","/tmp/s.ppm",f"{E}/console-{n:02}.png"],capture_output=True)
    except OSError as e: say(f"screen: {e}")
q=subprocess.Popen(sys.argv[2:]); n=0
while q.poll() is None and time.time()-T<LIMIT*60 and not done.is_set():
    done.wait(180); shot(n); n+=1
say("finished" if done.is_set() else "NOT finished"); 
if q.poll() is None: q.terminate()
sys.exit(0 if done.is_set() else 1)

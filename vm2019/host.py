"""Host side: receives progress and evidence from the VM, takes console screenshots, stops when the test is finished."""
import http.server, os, socket, subprocess, sys, threading, time
E=os.path.abspath("evidence"); os.makedirs(E,exist_ok=True); done=threading.Event(); seen=threading.Event(); T=time.time(); LIMIT=int(sys.argv[1])
def say(m): print(f"[{(time.time()-T)/60:5.1f} min] {m}",flush=True)
class H(http.server.BaseHTTPRequestHandler):
    def body(s): return s.rfile.read(int(s.headers.get("Content-Length") or 0))
    def ok(s): s.send_response(200); s.send_header("Content-Length","0"); s.end_headers()
    def do_POST(s):
        m=s.body().decode("utf8","replace"); s.ok(); say("VM: "+m); seen.set()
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
# nested virtualization on shared machines sometimes freezes Windows at boot: notice it and retry with another CPU setup
CPUS=["host,hv_relaxed,hv_vapic,hv_time,hv_spinlocks=0x1fff","host","Nehalem,+x2apic,hv_relaxed,hv_vapic,hv_time,hv_spinlocks=0x1fff"]
say(next(l for l in open("/proc/cpuinfo") if "model name" in l).strip()); n=0; q=None
for cpu in CPUS:
    seen.clear(); subprocess.run(["qemu-img","create","-q","-f","qcow2","disk.qcow2","60G"],check=True); say("start VM, cpu "+cpu)
    q=subprocess.Popen(["qemu-system-x86_64","-cpu",cpu]+sys.argv[2:]); t=time.time()
    while q.poll() is None and time.time()-T<LIMIT*60 and not done.is_set() and (seen.is_set() or time.time()-t<11*60):
        done.wait(120); shot(n); n+=1
    if seen.is_set() or done.is_set() or time.time()-T>=LIMIT*60: break
    say("VM froze before our test started, retrying"); q.kill(); q.wait()
say("finished" if done.is_set() else "NOT finished")
if q.poll() is None: q.terminate()
sys.exit(0 if done.is_set() else 1)

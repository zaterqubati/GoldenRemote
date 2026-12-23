"""Golden Remote PoC client. usage: client.py port user cert [app ...]  (password in GR_PASS). No launcher UI on purpose."""
import asyncio, json, os, ssl, struct, subprocess, sys, time
HERE=os.path.dirname(os.path.abspath(__file__)); port,user,cert,*want=sys.argv[1:]
def say(**o): print(json.dumps(o,ensure_ascii=False),flush=True)
def pack(kind,b): return struct.pack("<IB",len(b)+1,ord(kind))+b
async def rd(r): n,=struct.unpack("<I",await r.readexactly(4)); b=await r.readexactly(n); return chr(b[0]),b[1:]
async def main():
    global want
    v=await asyncio.create_subprocess_exec(f"{HERE}/viewer",stdin=subprocess.PIPE,stdout=subprocess.PIPE); W=[None]; end=[0]
    async def up():
        while True:
            k,b=await rd(v.stdout)
            if W[0]: W[0].write(pack("V",k.encode()+b))
    async def cmds():
        q=asyncio.StreamReader(); await asyncio.get_running_loop().connect_read_pipe(lambda:asyncio.StreamReaderProtocol(q),sys.stdin)
        while (l:=await q.readline()):
            if W[0]: W[0].write(pack("J",json.dumps({"t":"launch","app":l.decode().strip()}).encode()))
    async def beat(w):
        while True: w.write(pack("H",struct.pack("<d",time.time()))); await asyncio.sleep(1)
    tasks=[asyncio.create_task(up()),asyncio.create_task(cmds())]
    c=ssl.create_default_context(cafile=cert); lost=None
    while not end[0]:
        hb=w=None
        try:
            r,w=await asyncio.wait_for(asyncio.open_connection("127.0.0.1",int(port),ssl=c,server_hostname="localhost"),4)
            w.write(pack("J",json.dumps({"user":user,"password":os.environ["GR_PASS"]}).encode())); hb=asyncio.create_task(beat(w)); got=0
            while True:
                k,b=await asyncio.wait_for(rd(r),4)
                if k=="V":
                    got+=len(b); v.stdin.write(struct.pack("<I",len(b))+b); await v.stdin.drain()
                elif k=="J":
                    m=json.loads(b); say(**m)
                    if m["t"] in("denied","session_end"): end[0]=1; break
                    if m["t"]=="apps":
                        W[0]=w; v.stdin.write(struct.pack("<IBI",5,ord("O"),0))
                        if lost: say(t="reconnected",after=round(time.time()-lost,2)); lost=None
                        for a in want: w.write(pack("J",json.dumps({"t":"launch","app":a}).encode()))
                        want=[]                       # never relaunch on reconnect: that is what duplicates programs
        except (OSError,asyncio.TimeoutError,asyncio.IncompleteReadError,ssl.SSLError) as e:
            if not lost: lost=time.time(); say(t="link_lost",why=type(e).__name__)
            v.stdin.write(struct.pack("<IBI",5,ord("O"),1)); await asyncio.sleep(.5)
        finally:
            W[0]=None
            if hb: hb.cancel()
            if w: w.transport.abort()
    v.terminate(); os._exit(0)
asyncio.run(main())

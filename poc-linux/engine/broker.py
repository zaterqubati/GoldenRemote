"""Golden Remote PoC broker: TLS login, per-user published apps, one isolated session per user, resume after drop."""
import asyncio, hashlib, hmac, json, os, pwd, secrets, ssl, struct, subprocess, sys, time
HERE=os.path.dirname(os.path.abspath(__file__))
CFG=json.load(open(sys.argv[1])); RUN=sys.argv[2]; SESS={}; FAILS={}; NEXT=[100]; T0=time.time()
def log(*a): print(f"{time.time()-T0:8.2f}",*a,flush=True)
def pack(kind,b): return struct.pack("<IB",len(b)+1,ord(kind))+b
def j(o): return pack("J",json.dumps(o,ensure_ascii=False).encode())
async def rd(r,limit=64<<20):
    n,=struct.unpack("<I",await r.readexactly(4))
    if not 1<=n<=limit: raise ConnectionError("bad frame")
    b=await r.readexactly(n); return chr(b[0]),b[1:]
class Session:
    def __init__(s,user):
        s.user=user; s.os=CFG["users"][user]["os_user"]; s.conn=None; s.apps=[]; s.lock=asyncio.Lock(); s.closed=False
    def as_user(s):
        p=pwd.getpwnam(s.os)
        s.env={"PATH":"/usr/bin:/bin","HOME":p.pw_dir,"USER":s.os,"DISPLAY":s.disp,"XAUTHORITY":s.auth,"LANG":"C.UTF-8"}
        return dict(user=p.pw_uid,group=p.pw_gid,extra_groups=[],env=s.env,cwd=p.pw_dir,start_new_session=True)
    async def start(s):
        s.disp=f":{NEXT[0]}"; NEXT[0]+=1; p=pwd.getpwnam(s.os)
        s.auth=f"{RUN}/{s.os}.auth"; open(s.auth,"w").close(); os.chown(s.auth,p.pw_uid,p.pw_gid); os.chmod(s.auth,0o600)
        subprocess.run(["xauth","-f",s.auth,"add",s.disp,".",secrets.token_hex(16)],check=True); os.chown(s.auth,p.pw_uid,p.pw_gid)
        s.x=await asyncio.create_subprocess_exec("Xvfb",s.disp,"-screen","0","1600x1000x24","-nolisten","tcp","-auth",s.auth,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,**s.as_user())
        for _ in range(100):
            if os.path.exists(f"/tmp/.X11-unix/X{s.disp[1:]}"): break
            await asyncio.sleep(.05)
        s.agent=await asyncio.create_subprocess_exec(f"{HERE}/agent",stdin=subprocess.PIPE,stdout=subprocess.PIPE,**s.as_user())
        k=await rd(s.agent.stdout); assert k[0]=="S"
        asyncio.create_task(s.pump()); log("session start",s.user,"os_user",s.os,"display",s.disp)
    async def pump(s):
        try:
            while True:
                k,b=await rd(s.agent.stdout); c=s.conn
                if c:                       # no client attached: output is dropped, the program keeps running
                    try: c.write(pack("V",k.encode()+b)); await c.drain()
                    except Exception: s.detach(c)
        except asyncio.IncompleteReadError: await s.stop()
    def toagent(s,k,b): s.agent.stdin.write(pack(k,b))
    def attach(s,c):
        if s.conn and s.conn is not c: log("takeover",s.user); s.conn.transport.abort()
        s.conn=c; s.toagent("R",b"\0"*4)
    def detach(s,c):
        if s.conn is c: s.conn=None; log("client lost, session kept alive",s.user)
    async def launch(s,aid):
        a=CFG["apps"][aid]
        if sum(x==aid and p.returncode is None for x,p in s.apps)>=a["max_instances"]: return "instance_limit"
        p=await asyncio.create_subprocess_exec(*a["cmd"],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,**s.as_user())
        s.apps.append((aid,p)); log("launch",aid,"user",s.user,"pid",p.pid); asyncio.create_task(s.reap(p)); return "ok"
    async def reap(s,p):
        await p.wait()
        if all(q.returncode is not None for _,q in s.apps): await s.stop()
    async def stop(s):
        if s.closed: return
        s.closed=True; SESS.pop(s.user,None); log("session end",s.user)
        for p in [*(q for _,q in s.apps),s.agent,s.x]:
            if p.returncode is None: p.terminate()
        if s.conn:
            try: s.conn.write(j({"t":"session_end"}))
            except Exception: pass
def check(u,pw):
    rec=CFG["users"].get(u); salt=bytes.fromhex(rec["salt"]) if rec else b"0"*16
    h=hashlib.scrypt(pw.encode(),salt=salt,n=16384,r=8,p=1).hex()
    return bool(rec) and hmac.compare_digest(h,rec["hash"])
async def client(r,w):
    s=None; user=None
    try:
        k,b=await asyncio.wait_for(rd(r,4096),10); m=json.loads(b); u=str(m["user"])
        f=FAILS.get(u,[0,0])
        if f[0]>=5 and time.time()<f[1]: w.write(j({"t":"denied","why":"locked"})); return
        if not await asyncio.to_thread(check,u,str(m["password"])):
            FAILS[u]=[f[0]+1,time.time()+300]; log("login denied",u); w.write(j({"t":"denied","why":"login"})); return
        FAILS.pop(u,None); user=u; allowed=CFG["users"][u]["apps"]
        w.write(j({"t":"apps","apps":[{"id":a,"name":CFG["apps"][a]["name"]} for a in allowed],"resumed":u in SESS}))
        if u in SESS: s=SESS[u]; s.attach(w); log("resumed",u)
        while True:
            k,b=await asyncio.wait_for(rd(r,65536),6)      # heartbeat every 1s; silence = dropped link
            if k=="H": w.write(pack("H",b))
            elif k=="V" and s and s.conn is w and chr(b[0]) in "MBKCF": s.toagent(chr(b[0]),b[1:])
            elif k=="J":
                m=json.loads(b)
                if m.get("t")=="launch":
                    a=m.get("app")
                    if a not in allowed: log("app refused",user,a); w.write(j({"t":"launch","app":a,"result":"forbidden"})); continue
                    if u not in SESS: s=SESS[u]=Session(u); await s.start(); s.attach(w)
                    w.write(j({"t":"launch","app":a,"result":await s.launch(a)}))
            await w.drain()
    except (asyncio.IncompleteReadError,asyncio.TimeoutError,ConnectionError,ssl.SSLError,ValueError,KeyError): pass
    finally:
        if s: s.detach(w)
        try: await asyncio.wait_for(w.drain(),1)
        except Exception: pass
        w.close()
async def main():
    c=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.minimum_version=ssl.TLSVersion.TLSv1_3; c.load_cert_chain(f"{RUN}/cert.pem",f"{RUN}/key.pem")
    async with await asyncio.start_server(client,"127.0.0.1",CFG["port"],ssl=c) as v: log("broker ready"); await v.serve_forever()
asyncio.run(main())

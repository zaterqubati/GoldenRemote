"""End-to-end proof. Every check acts on the employee's LOCAL desktop and verifies the effect on the server side."""
import asyncio, hashlib, json, os, pwd, secrets, shutil, subprocess as sp, sys, time
B=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); R="/run/gr-poc"; OUT=f"{B}/evidence"; PORT,PX=7443,7444
res=[]
def ok(n,c,d=""): res.append((n,bool(c),str(d))); print(("PASS " if c else "FAIL ")+n+(f"  [{d}]" if d!="" else ""),flush=True)
def sh(*a,**k): return sp.run(a,capture_output=True,text=True,**k)
def setup(load):
    shutil.rmtree(R,ignore_errors=True); os.makedirs(R,0o711); os.makedirs(OUT,exist_ok=True); shutil.copytree(f"{B}/demo/classes",f"{R}/apps")
    u={}; pw={}
    names={"ahmed":["invoices","reports"],"sara":["invoices"],"omar":["reports"]}
    names.update({f"load{i:02}":["invoices"] for i in range(load)})
    for n,apps in names.items():
        os_=f"gr_{n}"
        try: pwd.getpwnam(os_)
        except KeyError: sh("useradd","-m","-s","/usr/sbin/nologin",os_)
        h=pwd.getpwnam(os_).pw_dir; os.chmod(h,0o700)
        if os.path.exists(h+"/saved.txt"): os.remove(h+"/saved.txt")
        pw[n]=secrets.token_urlsafe(9); s=secrets.token_bytes(16)
        u[n]=dict(os_user=os_,salt=s.hex(),hash=hashlib.scrypt(pw[n].encode(),salt=s,n=16384,r=8,p=1).hex(),apps=apps)
    ja=lambda c:["/usr/bin/java","-Xmx96m","-XX:TieredStopAtLevel=1","-cp",f"{R}/apps",c]
    cfg=dict(port=PORT,users=u,apps={"invoices":dict(name="Demo Accounting",cmd=ja("Invoices"),max_instances=1),"reports":dict(name="Demo Reports",cmd=ja("Reports"),max_instances=2)})
    json.dump(cfg,open(f"{R}/cfg.json","w")); os.chmod(f"{R}/cfg.json",0o600)
    sh("openssl","req","-x509","-newkey","rsa:2048","-nodes","-keyout",f"{R}/key.pem","-out",f"{R}/cert.pem","-days","2","-subj","/CN=localhost","-addext","subjectAltName=DNS:localhost"); return pw
class Proxy:           # the "internet": freeze() = silent drop, packets vanish with no error
    frozen=False; bytes=0
    async def h(s,r,w):
        if s.frozen: await asyncio.sleep(30); w.close(); return
        r2,w2=await asyncio.open_connection("127.0.0.1",PORT)
        async def p(a,b,c):
            try:
                while d:=await a.read(65536):
                    if s.frozen: await asyncio.sleep(3600)
                    if c: s.bytes+=len(d)
                    b.write(d); await b.drain()
            except Exception: pass
            b.close()
        await asyncio.gather(p(r,w2,0),p(r2,w,1))
class Client:
    async def go(s,user,pw,*apps,disp=None,port=PX):
        s.user=user; s.d=disp; s.ev=[]
        if disp:
            s.x=sp.Popen(["Xvfb",disp,"-screen","0","1100x720x24","-nolisten","tcp"],stderr=sp.DEVNULL); await asyncio.sleep(.6)
            sh("convert","-size","1100x720","gradient:#2f7d6b-#143d59","-fill","white","-pointsize","20","-annotate","+20+700",f"LOCAL desktop of employee: {user}",f"{R}/{user}.png")
            # root-window wallpaper stands for the employee's own Windows desktop
            sh("display","-window","root",f"{R}/{user}.png",env={**os.environ,"DISPLAY":disp})
        s.p=await asyncio.create_subprocess_exec(sys.executable,f"{B}/engine/client.py",str(port),user,f"{R}/cert.pem",*apps,stdin=sp.PIPE,stdout=sp.PIPE,stderr=sp.DEVNULL,env={**os.environ,"GR_PASS":pw,"DISPLAY":disp or ":209"})
        async def rd():
            while l:=await s.p.stdout.readline(): s.ev.append(json.loads(l))
        asyncio.create_task(rd()); return s
    async def wait(s,f,t=25):
        e=time.time()+t
        while time.time()<e:
            for m in s.ev:
                if f(m): return m
            await asyncio.sleep(.05)
    def launch(s,a): s.p.stdin.write(a.encode()+b"\n")
    async def poke(s,*a): await asyncio.to_thread(sh,f"{B}/test/poke",*map(str,a),env={**os.environ,"DISPLAY":s.d}); await asyncio.sleep(.5)
    def wins(s):
        return int(sh(f"{B}/test/poke","count",env={**os.environ,"DISPLAY":s.d}).stdout)
    def shot(s,n): sh("import","-window","root",f"{OUT}/{n}.png",env={**os.environ,"DISPLAY":s.d})
def saved(u):
    try: return open(pwd.getpwnam("gr_"+u).pw_dir+"/saved.txt").read()
    except OSError: return ""
def procs(u,k): return [int(x) for x in sh("pgrep","-u","gr_"+u,"-f",k).stdout.split()]
async def main():
    load=int(sys.argv[1]) if len(sys.argv)>1 else 0; pw=setup(load); px=Proxy(); await asyncio.start_server(px.h,"127.0.0.1",PX)
    lg=open(f"{OUT}/broker.log","w"); br=sp.Popen([sys.executable,f"{B}/engine/broker.py",f"{R}/cfg.json",R],stdout=lg,stderr=lg); kids=[br]; await asyncio.sleep(2)
    try:
        bad=await Client().go("ahmed","wrong",disp=":209"); m=await bad.wait(lambda m:m["t"]=="denied"); ok("wrong password refused",m); kids.append(bad.x)
        a=await Client().go("ahmed",pw["ahmed"],"invoices",disp=":201"); s=await Client().go("sara",pw["sara"],"invoices",disp=":202"); kids+=[a.x,s.x]
        ma=await a.wait(lambda m:m["t"]=="apps"); ms=await s.wait(lambda m:m["t"]=="apps")
        ok("each user is told only his permitted apps",[x["id"] for x in ma["apps"]]==["invoices","reports"] and [x["id"] for x in ms["apps"]]==["invoices"])
        await a.wait(lambda m:m["t"]=="launch"); await s.wait(lambda m:m["t"]=="launch"); await asyncio.sleep(4)
        pa,ps=procs("ahmed","Invoices"),procs("sara","Invoices"); ok("same program runs twice at once on the server, one process per user",len(pa)==1 and len(ps)==1,f"pids {pa} {ps}")
        # mouse+keyboard on the local window
        await a.poke("click",110,107,"type","ahmed one"); await s.poke("click",110,107,"type","sara one"); a.shot("0-typed")
        await a.poke("click",286,107); await s.poke("click",286,107)
        ok("local typing/click reaches own server program only",saved("ahmed")=="ahmed one\n" and saved("sara")=="sara one\n",f"{saved('ahmed')!r} {saved('sara')!r}")
        await s.poke("click",110,107); l=[int(x) for x in (await asyncio.to_thread(sh,f"{B}/test/poke","lat","60","95","220","22",env={**os.environ,"DISPLAY":s.d})).stdout.split()]; l.sort(); ok("key press to pixel on local window (same machine, no internet delay)",l[10]<100,f"median {l[10]} ms, worst {l[-1]} ms")
        w0=a.wins(); await a.poke("click",380,107); await asyncio.sleep(1); ok("second program window opens as a second local window",a.wins()==w0+1,f"{w0}->{a.wins()}"); ok("other employee sees nothing new",s.wins()==w0,s.wins())
        a.launch("reports"); await a.wait(lambda m:m.get("app")=="reports"); await asyncio.sleep(3); ok("second published app runs in the same session",a.wins()==w0+2,a.wins())
        s.launch("reports"); m=await s.wait(lambda m:m.get("app")=="reports"); ok("app without permission refused by server",m and m["result"]=="forbidden",m)
        n=len(a.ev); a.launch("invoices"); await asyncio.sleep(1); ok("instance limit enforced",any(m.get("result")=="instance_limit" for m in a.ev[n:]))
        await a.poke("drag",300,70,520,40); a.shot("1-ahmed"); s.shot("1-sara")
        await a.poke("click",728,77); a.shot("1b-dropdown"); n=a.wins(); await a.poke("click",728,77); ok("drop-down list appears as its own window next to the moved program",n==w0+3 and a.wins()==w0+2,f"{n}->{a.wins()}")
        # isolation at the operating-system level
        dis=lambda u:next(l.split()[-1] for l in open(f"{OUT}/broker.log") if f"session start {u} " in l)
        def as_(u,*c,**e): return sh("setpriv","--reuid",f"gr_{u}","--regid",f"gr_{u}","--clear-groups",*c,env={"PATH":"/usr/bin:/bin",**e})
        own=as_("ahmed",f"{B}/test/poke","count",DISPLAY=dis("ahmed"),XAUTHORITY=f"{R}/gr_ahmed.auth"); x=as_("sara",f"{B}/test/poke","count",DISPLAY=dis("ahmed"),XAUTHORITY=f"{R}/gr_sara.auth")
        ok("sara's account cannot open ahmed's display (ahmed's can)",own.returncode==0 and x.returncode!=0,x.stderr.strip()[:70] or f"exit {x.returncode}")
        x=as_("sara","cat","/home/gr_ahmed/saved.txt"); ok("sara's account cannot read ahmed's files",x.returncode!=0,x.stderr.strip()[-30:])
        x=as_("sara","kill",str(pa[0])); ok("sara's account cannot touch ahmed's process",x.returncode!=0 and procs("ahmed","Invoices")==pa)
        # unsaved text, then a silent internet drop
        await a.poke("click",330,77,"type","unsaved"); before=procs("ahmed","")
        px.frozen=True; t=time.time(); m=await a.wait(lambda m:m["t"]=="link_lost",12); await asyncio.sleep(1); a.shot("2-ahmed-offline"); ok("client notices silent drop and keeps windows on screen",m and a.wins()==w0+2,f"{time.time()-t-1:.1f}s"); await asyncio.sleep(6)
        ok("programs keep running on server while offline",procs("ahmed","")==before)
        px.frozen=False; t=time.time(); m=await a.wait(lambda m:m["t"]=="reconnected",20); ok("automatic reconnect with no user action",m,f"{time.time()-t:.1f}s after internet returned")
        await asyncio.sleep(1.5); ok("same processes, nothing relaunched or duplicated",procs("ahmed","")==before); a.shot("3-ahmed-back")
        await a.poke("click",506,77); ok("unsaved text survived the drop and is saved",saved("ahmed").endswith("unsaved\n"),repr(saved("ahmed")))
        # client killed outright, then login from another device
        a.p.kill(); await asyncio.sleep(1); a2=await Client().go("ahmed",pw["ahmed"],disp=":203"); kids.append(a2.x); m=await a2.wait(lambda m:m["t"]=="apps"); await asyncio.sleep(2); a2.shot("4-ahmed-other-device")
        ok("other device resumes the same session",m["resumed"] and a2.wins()==w0+2 and procs("ahmed","")==before,a2.wins())
        await a2.poke("click",150,107,"sym","5e1,5c7,5ca,5e8,5d1,5c9","click",286,107); ok("Arabic keyboard input","فاتورة" in saved("ahmed"),repr(saved("ahmed").splitlines()[-1]))
        # closing local window closes the remote one
        n=s.wins(); l0=px.bytes; await s.poke("click",609,74); await asyncio.sleep(2); ok("closing the last window ends the session and its process",not procs("sara","Invoices") and any(m["t"]=="session_end" for m in s.ev),f"{n} window")
        if load:
            kids.append(sp.Popen(["Xvfb",":210","-screen","0","1100x720x24","-nolisten","tcp"],stderr=sp.DEVNULL)); cs=[]
            for i in range(load): cs.append(await Client().go(f"load{i:02}",pw[f"load{i:02}"],"invoices",port=PORT)); await asyncio.sleep(.8)
            r=[await c.wait(lambda m:m["t"]=="launch",60) for c in cs]; await asyncio.sleep(8); c=sum(len(procs(f"load{i:02}","Invoices"))==1 for i in range(load)); ok(f"{load} employees at the same time, each with own session",all(r) and c==load,f"{c} sessions + ahmed")
            for q in cs: q.p.kill()
    finally:
        for p in kids: p.terminate()
        sh("sh","-c","sleep 1; pkill -u "+",".join(f"gr_{x}" for x in pw))
    f=[r for r in res if not r[1]]; json.dump(res,open(f"{OUT}/results.json","w"),ensure_ascii=False,indent=1); print(f"\n{len(res)-len(f)}/{len(res)} passed"); os._exit(bool(f))
if __name__=="__main__": asyncio.run(main())

"""End to end on Linux: admin panel in a real browser, employee API, launcher, and a real word processor shown through the PoC window engine."""
import http.client, json, os, pwd, secrets, shutil, signal, socket, ssl, struct, subprocess as sp, sys, threading, time
from playwright.sync_api import sync_playwright
B=os.path.dirname(os.path.dirname(os.path.abspath(__file__))); PO=os.path.join(os.path.dirname(B),"poc-linux"); R="/run/gr-prod"; SH=B+"/shots"; res=[]
def ok(n,c,d=""): res.append(bool(c)); print(("PASS " if c else "FAIL ")+n+(f"  [{d}]" if d!="" else ""),flush=True)
def wait(f,t=30):
    e=time.time()+t
    while time.time()<e:
        r=f()
        if r: return r
        time.sleep(.2)
shutil.rmtree(R,ignore_errors=True); os.makedirs(R,0o755)
PW={}
for n in ["ahmed","sara","omar"]+[f"t{i:02}" for i in range(15)]:
    PW["gr_"+n]=secrets.token_urlsafe(9)
    try: pwd.getpwnam("gr_"+n)
    except KeyError: sp.run(["useradd","-m","-s","/usr/sbin/nologin","gr_"+n],check=True)
json.dump(PW,open(R+"/users.json","w")); os.chmod(R+"/users.json",0o600)
for b in ("golden-launcher",): shutil.copy(f"{B}/dist/{b}",R); os.chmod(f"{R}/{b}",0o755)
def serve():
    p=sp.Popen([B+"/dist/golden-server","-data",R+"/data","-admin-from","127.0.0.1/32"],env={**os.environ,"GR_TEST_USERS":R+"/users.json"},stdout=open(R+"/log","a"),stderr=sp.STDOUT)
    def up():
        try: socket.create_connection(("127.0.0.1",8443),1).close(); socket.create_connection(("127.0.0.1",8445),1).close(); return True
        except OSError: return False
    wait(up); return p
srv=serve(); CTX=ssl.create_default_context(cafile=R+"/data/server.crt")
def call(m,p,d=None,tok=None,hd=None,src=None,port=8443):
    c=http.client.HTTPSConnection("localhost",port,context=CTX,timeout=15,source_address=src and (src,0)) if port==8443 else http.client.HTTPConnection("127.0.0.1",port,timeout=15)
    h={"Content-Type":"application/json",**(hd or {})}
    if tok: h["Authorization"]="Bearer "+tok
    c.request(m,p,None if d is None else json.dumps(d),h); r=c.getresponse()
    if p=="/local/run" and r.status==200: return 200,json.loads(r.readline()),c
    b=r.read(); 
    try: b=json.loads(b)
    except ValueError: b={}
    return r.status,b,c
login=lambda u,p=None: call("POST","/api/login",{"user":u,"password":p or PW[u]})
errs=[]; kids=[]
def wf(js):
    if not wait(lambda:pg.evaluate(js),12): raise TimeoutError(js[:80])
with sync_playwright() as pwr:
    br=pwr.chromium.launch(executable_path="/usr/bin/google-chrome",args=["--no-sandbox"]); cx=br.new_context(ignore_https_errors=True,locale="ar",viewport={"width":390,"height":844},device_scale_factor=2); pg=cx.new_page()
    pg.on("pageerror",lambda e:errs.append(str(e))); pg.on("console",lambda m:m.type=="error" and "status of 40" not in m.text and errs.append(m.text))
    try:
        pg.set_default_timeout(12000); pg.goto("https://localhost:8443/admin/"); pg.wait_for_selector("#codeRow"); APW="كلمة-مدير-"+secrets.token_hex(6)
        pg.fill("#code","WRONG"); pg.fill("#pw",APW); pg.click("#login button"); wf("document.querySelector('#login .err').textContent"); ok("first admin needs the code from the server",not pg.is_visible("#app"))
        pg.fill("#code",open(R+"/data/setup-code.txt").read().strip()); pg.click("#login button"); pg.wait_for_selector("#app"); pg.screenshot(path=SH+"/1-empty.png")
        def addapp(name,path,args="",mx="1"):
            pg.click("#tabs button:has-text('البرامج')"); pg.click(".top button.main"); i=pg.locator("#dlg input"); i.nth(0).fill(name); i.nth(1).fill(path); i.nth(2).fill(args); i.nth(3).fill(mx); pg.click("#dlg button.main")
        addapp("Onyx Pro (تجربة Word)","relative.exe"); wf("document.querySelector('#dlg .err').textContent"); ok("a wrong program path is explained, not saved","المسار الكامل" in pg.inner_text("#dlg .err")); pg.screenshot(path=SH+"/2-path-error.png"); pg.click("#dlg button:has-text('تراجع')")
        addapp("Onyx Pro (تجربة Word)","/usr/bin/soffice","--writer --norestore --nologo --nofirststartwizard"); pg.wait_for_selector("#dlg",state="hidden"); addapp("التقارير","/bin/sleep","600","2"); pg.wait_for_selector("#dlg",state="hidden"); wf("document.querySelectorAll('#view li').length==2")
        for n,d in (("SERVER\\GR_Ahmed","أحمد سالم"),("gr_sara","سارة علي"),("gr_omar","عمر ناصر")):
            pg.click("#tabs button:has-text('الموظفون')"); pg.click(".top button.main"); i=pg.locator("#dlg input"); i.nth(0).fill(n); i.nth(1).fill(d); pg.click("#dlg button.main"); pg.wait_for_selector("#dlg",state="hidden")
        def key(u,a): pg.click(f"li:has-text('{u}') .key:has-text('{a}')"); wf(f"[...document.querySelectorAll('li')].find(l=>l.textContent.includes('{u}')).querySelectorAll('[aria-pressed=true]').length>0")
        key("أحمد سالم","Onyx"); key("أحمد سالم","التقارير"); pg.wait_for_timeout(300); key("سارة علي","Onyx"); key("عمر ناصر","التقارير"); pg.wait_for_timeout(3400); pg.screenshot(path=SH+"/3-users.png",full_page=True)
        st=json.load(open(R+"/data/golden.json")); ONYX,REP=[a["id"] for a in st["apps"]]; ok("panel saved programs, employees and permissions",[u["apps"] for u in st["users"]]==[[ONYX,REP],[ONYX],[REP]] and st["users"][0]["name"]=="gr_ahmed",[u["name"] for u in st["users"]])
        ok("admin password is not stored in readable form",APW not in open(R+"/data/golden.json").read() and oct(os.stat(R+"/data/golden.json").st_mode)[-3:]=="600")
        pg.evaluate("document.documentElement.scrollWidth<=innerWidth") or ok("no sideways scroll on a phone",False)
        # employee API
        c,a,_=login("gr_ahmed"); ok("employee signs in and gets only his programs",c==200 and [x["id"] for x in a["apps"]]==[ONYX,REP] and "path" not in json.dumps(a),[x["name"] for x in a["apps"]]); T=a["token"]
        c,s,_=login("gr_sara"); TS=s["token"]; ok("second employee gets a different list",[x["id"] for x in s["apps"]]==[ONYX])
        x=[login("gr_t00")[:2],login("gr_omar","bad")[:2],login("nobody","bad")[:2]]; ok("same answer for unlisted account, wrong password, unknown account",x[0]==x[1]==x[2]==(401,{"error":"login"}))
        for _ in range(4): login("gr_omar","bad")
        ok("account locks after 5 wrong tries, even with the right password",login("gr_omar")[0]==429); ok("others are not locked out",login("gr_sara")[0]==200)
        L=lambda t,i: call("POST","/api/launch",{"app":i},t)
        ok("program without permission is refused",L(TS,REP)[:2]==(403,{"error":"not_allowed"})); ok("no sign-in, no launch",L("x",ONYX)[0]==401)
        ok("admin API closed without sign-in",call("GET","/admin/api/state")[0]==401); ck={"Cookie":"gr_admin="+[k for k in cx.cookies() if k["name"]=="gr_admin"][0]["value"]}
        ok("admin change from another web site is refused",call("POST","/admin/api/close",{"id":"x"},hd=ck)[0]==403 and call("GET","/admin/api/state",hd=ck)[0]==200); ok("admin panel invisible from a network not allowed",call("GET","/admin/",src="127.0.0.2")[0]==404 and call("POST","/api/login",{},src="127.0.0.2")[0]==401)
        k=L(TS,ONYX)[1]["ticket"]; ok("sara's ticket is useless to ahmed",call("POST","/local/run",{"ticket":k,"user":"gr_ahmed"},port=8445)[0]==403)
        c,f,con=call("POST","/local/run",{"ticket":k,"user":"DOM\\GR_SARA"},port=8445); ok("ticket works once for its owner",c==200 and f["path"]=="/usr/bin/soffice" and call("POST","/local/run",{"ticket":k,"user":"gr_sara"},port=8445)[0]==403)
        ok("limit of one open copy",L(TS,ONYX)[:2]==(409,{"error":"already_open"})); con.sock and con.sock.close(); con.close()
        # the real thing: word processor in ahmed's session, only its windows on his desktop
        X=lambda d,u=None,*o: kids.append(sp.Popen(["Xvfb",d,"-screen","0","1280x800x24","-nolisten","tcp",*o],stderr=sp.DEVNULL,**(dict(user="gr_ahmed",group="gr_ahmed",extra_groups=[]) if u else {})))
        X(":150",1); X(":151"); time.sleep(1); sp.run(["convert","-size","1280x800","gradient:#3f6f8f-#16324a",R+"/w.png"]); sp.run(["display","-window","root",R+"/w.png"],env={**os.environ,"DISPLAY":":151"})
        home=pwd.getpwnam("gr_ahmed").pw_dir; ue={"PATH":"/usr/bin:/bin","HOME":home,"USER":"gr_ahmed","DISPLAY":":150","LANG":"C.UTF-8"}; asu=dict(user="gr_ahmed",group="gr_ahmed",extra_groups=[],env=ue,cwd=home)
        ag=sp.Popen([PO+"/engine/agent"],stdin=sp.PIPE,stdout=sp.PIPE,**asu); vw=sp.Popen([PO+"/engine/viewer"],stdin=sp.PIPE,stdout=sp.PIPE,env={**os.environ,"DISPLAY":":151"}); kids+=[ag,vw]
        def pump(a,b):
            while d:=os.read(a.fileno(),65536): b.write(d); b.flush()
        for a_,b_ in((ag.stdout,vw.stdin),(vw.stdout,ag.stdin)): threading.Thread(target=pump,args=(a_,b_),daemon=True).start()
        shutil.rmtree(home+"/.config/libreoffice",ignore_errors=True)
        k=L(T,ONYX)[1]["ticket"]; la=sp.Popen([R+"/golden-launcher",k],stderr=open(R+"/launcher.log","w"),**asu); kids.append(la)
        cnt=lambda: int(sp.run([PO+"/test/poke","count"],env={**os.environ,"DISPLAY":":151"},capture_output=True,text=True).stdout or 0)
        ok("launcher opens the word processor; its window appears on the employee's desktop",wait(lambda:cnt()>=1,60)); time.sleep(9)
        poke=lambda *a: (sp.run([PO+"/test/poke",*map(str,a)],env={**os.environ,"DISPLAY":":151"}),time.sleep(1.5))
        def shot(n): sp.run(["import","-window","root",f"{SH}/{n}.png"],env={**os.environ,"DISPLAY":":151"})
        shot("4-word"); poke("click",640,420,"type","golden remote test"); shot("5-word-typed")
        state=lambda: call("GET","/admin/api/state",hd=ck)[1]
        run=[r for r in state()["running"] if r["user"]=="gr_ahmed"]; ok("panel shows who has what open",len(run)==1 and run[0]["app"]==ONYX)
        pg.click("#tabs button:has-text('المفتوح')"); pg.wait_for_selector("#view li:has-text('أحمد')"); pg.wait_for_timeout(500); pg.screenshot(path=SH+"/6-now.png")
        # golden-server restarts while people work
        srv.send_signal(signal.SIGKILL); srv.wait(); srv=serve(); ok("program stays open when the service restarts",la.poll() is None and cnt()>=1); login2=wait(lambda:login("gr_ahmed")[1].get("token")); T=login2; ok("signing in again tells the client that programs are still open",wait(lambda:login("gr_ahmed")[1].get("open")==1,10))
        cx.clear_cookies(); pg.reload(); pg.wait_for_selector("#gate:not([hidden])"); pg.fill("#pw",APW); pg.click("#login button"); pg.wait_for_selector("#app:not([hidden])"); ck={"Cookie":"gr_admin="+[k for k in cx.cookies() if k["name"]=="gr_admin"][0]["value"]}
        ok("and is listed again after the restart",wait(lambda:[r for r in state()["running"] if r["user"]=="gr_ahmed"],12))
        pg.wait_for_selector("#view li:has-text('أحمد')",timeout=12000); pg.click("#view li:has-text('أحمد') button.stop"); pg.wait_for_selector("#dlg button.stop"); pg.screenshot(path=SH+"/7-close.png"); pg.click("#dlg button.stop")
        ok("admin closes the program",wait(lambda:la.poll() is not None,20) and wait(lambda:cnt()==0,10)); ok("list is empty again",wait(lambda:not state()["running"],8))
        # permission removed / employee stopped
        u=state()["users"][1]; P=lambda p,d: call("POST","/admin/api/"+p,d,hd={**ck,"X-Golden":"1"})
        TS=login("gr_sara")[1]["token"]; P("user",{**u,"apps":[]}); ok("removing a permission works at once",L(TS,ONYX)[0]==403); P("user",{**u,"enabled":False}); ok("a stopped employee loses the open sign-in",call("GET","/api/apps",tok=TS)[0]==401 and login("gr_sara")[0]==401)
        # start folder
        P("app",{"name":"مجلد","path":"/usr/bin/touch","args":"started-here","maxPerUser":1,"enabled":True,"docs":True}); fid=state()["apps"][-1]["id"]; u=state()["users"][0]; P("user",{**u,"apps":u["apps"]+[fid]}); k=L(T,fid)[1]["ticket"]; sp.run([R+"/golden-launcher",k],timeout=15,**asu); ok("program can start in the employee's documents",os.path.exists(home+"/Documents/started-here"))
        # broken program path
        P("app",{"name":"معطل","path":"/nope/x","maxPerUser":1,"enabled":True}); bid=state()["apps"][-1]["id"]; u=state()["users"][0]; P("user",{**u,"apps":u["apps"]+[bid]}); k=L(T,bid)[1]["ticket"]; q=sp.run([R+"/golden-launcher",k],capture_output=True,text=True,timeout=15,**asu); ok("a program that cannot start is reported to employee and log","تعذر تشغيل" in q.stderr and state()["events"][-1]["kind"]=="start_failed")
        # fifteen at once
        for i in range(15): P("user",{"name":f"gr_t{i:02}","display":f"موظف {i+1}","enabled":True,"apps":[REP],"new":True})
        out=[]; 
        def one(n):
            r=login(n)[1]; k=L(r["token"],REP)[1]["ticket"]; p=sp.Popen([R+"/golden-launcher",k],stderr=sp.DEVNULL,user=n,group=n,extra_groups=[],env={"PATH":"/usr/bin:/bin","HOME":"/tmp","USER":n}); out.append(p)
        th=[threading.Thread(target=one,args=(f"gr_t{i:02}",)) for i in range(15)]; [t.start() for t in th]; [t.join() for t in th]
        ok("15 employees open programs at the same moment",wait(lambda:len({r["user"] for r in state()["running"]})==15,10),len(state()["running"]))
        pg.set_viewport_size({"width":1200,"height":800}); pg.click("#tabs button:has-text('الموظفون')"); pg.wait_for_timeout(600); pg.screenshot(path=SH+"/8-desktop.png"); pg.click("#tabs button:has-text('السجل')"); pg.wait_for_timeout(500); pg.screenshot(path=SH+"/9-log.png")
        kids+=out; ok("no errors in the browser",not errs,errs[:3]); lg=open(R+"/log").read(); ok("no crash or data race in the server","DATA RACE" not in lg and "panic" not in lg and not any(p in lg for p in PW.values()),lg.strip().splitlines()[-1])
    except Exception as e:
        pg.screenshot(path=SH+"/error.png"); print(errs[:5],open(R+"/log").read()[-1500:]); ok(f"unexpected: {type(e).__name__} {str(e)[:300]}",False)
    finally:
        for p in kids: p.terminate()
        srv.terminate(); sp.run("pkill -u "+",".join(PW),shell=True); br.close()
print(f"\n{sum(res)}/{len(res)} passed"); sys.exit(not all(res))

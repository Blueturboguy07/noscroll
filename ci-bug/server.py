#!/usr/bin/env python3
"""A local publik for the bug button tests. Never the real server. server.py PORT ; GET /ctl?claimed=1&mode=ok|limit|code|html|drop|slow"""
import json,sys,time,uuid,re,os,threading
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from urllib.parse import urlsplit,parse_qs
P=int(sys.argv[1]); B=f"http://10.0.2.2:{P}"; S={"claimed":True,"mode":"ok","n":0}
OUT=os.path.join(os.path.dirname(os.path.abspath(__file__)),"got"); os.makedirs(OUT,exist_ok=True)
def say(*a): print(time.strftime("%H:%M:%S"),*a,flush=True)
class H(BaseHTTPRequestHandler):
    def out(s,c,b,t="application/json"):
        d=b.encode() if isinstance(b,str) else json.dumps(b).encode()
        s.send_response(c); s.send_header("content-type",t); s.send_header("content-length",str(len(d))); s.end_headers(); s.wfile.write(d)
    def do_POST(s):
        raw=s.rfile.read(int(s.headers.get("content-length") or 0)); p=urlsplit(s.path).path
        if p=="/api/report":
            m=S["mode"]; S["n"]+=1; ct=s.headers.get("content-type") or ""; e=re.search("boundary=(.+)",ct)
            say("REPORT",S["n"],"mode",m,"bytes",len(raw),"cookie",s.headers.get("cookie"),"auth","yes pk_" if (s.headers.get("authorization") or "").startswith("Bearer pk_") else s.headers.get("authorization"))
            for i,x in enumerate(raw.split(b"--"+e[1].encode())[1:-1]):
                h,_,b=x.strip(b"\r\n").partition(b"\r\n\r\n") if x.count(b"\r\n\r\n") else (x,b"",b"")
                f=re.search(rb'filename="([^"]+)"',h); n=re.search(rb'name="([^"]+)"',h)[1].decode()
                if f:
                    q=os.path.join(OUT,f"{S['n']}-{f[1].decode()}"); open(q,"wb").write(b); say("  file",n,len(b),q)
                else: say("  ",n,"=",repr(b.decode()))
            if m=="slow": time.sleep(40)
            if m=="drop": s.connection.close(); return
            if m=="limit": return s.out(429,{"ok":False,"error":"Too many reports. Try again in an hour."})
            if m=="code": return s.out(400,{"ok":False,"error":"bad_request"})
            if m=="html": return s.out(502,"<html>Bad gateway</html>","text/html")
            return s.out(200,{"ok":True,"statusPath":"/r/test"})
        say("POST",p)
        if p=="/api/v1/installs": return s.out(201,{"key":"pk_test"+uuid.uuid4().hex,"install_id":str(uuid.uuid4()),"claim_state":"anonymous","claim_url":B+"/claim/ABCD","embed_url":B+"/embed/claim/ABCD","base_url":B+"/api/v1"})
        s.out(200,{"ok":True})
    def do_GET(s):
        u=urlsplit(s.path); p=u.path
        if p=="/ctl":
            q=parse_qs(u.query)
            if "claimed" in q: S["claimed"]=q["claimed"][0]=="1"
            if "mode" in q: S["mode"]=q["mode"][0]
            return s.out(200,S)
        if p.startswith("/api/v1/wallet"): return s.out(200,{"claim_state":"claimed" if S["claimed"] else "anonymous","claim_url":B+"/claim/ABCD","embed_url":B+"/embed/claim/ABCD","account":{"handle":"tester"} if S["claimed"] else None,"plan":{"kind":"none"},"balance_micros":0,"top_up_url":B+"/wallet"})
        if p.startswith("/embed/claim"): return s.out(200,"<meta name=viewport content='width=device-width'><h1>Sign in (test)</h1><input placeholder=Email>","text/html")
        s.out(404,{"error":{"message":"not found"}})
    def log_message(s,*a): pass
ThreadingHTTPServer(("127.0.0.1",P),H).serve_forever()

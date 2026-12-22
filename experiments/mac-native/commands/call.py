#!/usr/bin/env python3
# a tiny MCP client: call.py <tool|person/...> '<json arguments>'
import socket,sys,json,base64,time
m=sys.argv[1]; a=json.loads(sys.argv[2]) if len(sys.argv)>2 else {}
s=socket.create_connection(("127.0.0.1",int(__import__("os").environ.get("LAB_PORT","51799")))); f=s.makefile("rw",encoding="utf8")
def ask(i,method,params):
    f.write(json.dumps({"jsonrpc":"2.0","id":i,"method":method,"params":params},ensure_ascii=False)+"\n"); f.flush(); return json.loads(f.readline())
r=ask(1,"initialize",{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"lab","version":"0"}})
if m=="instructions": print(r["result"]["instructions"])
elif m=="tools": print(json.dumps(ask(2,"tools/list",{})["result"]["tools"],indent=1,ensure_ascii=False))
elif m.startswith("person/"): print(json.dumps(ask(2,m,a)["result"],indent=1,ensure_ascii=False))
else:
    r=ask(2,"tools/call",{"name":m,"arguments":a})
    for c in r["result"]["content"]:
        if c["type"]=="text": print(("ERROR: " if r["result"].get("isError") else "")+c["text"])
        else:
            p=f"sheet-{int(time.time())}.jpg"; open(p,"wb").write(base64.b64decode(c["data"])); print("picture saved to",p)

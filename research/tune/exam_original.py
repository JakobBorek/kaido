"""The exam for a model that hasn't learned anything: the same tasks as exam.py, with the instructions and tools the app gives it.

    python3 research/tune/exam_original.py NAME WEIGHTS.gguf      EXAM=2, LIMIT, ONLY as in exam.py; PORT; SRV: more for llama-server
"""
import json, re, subprocess, sys, time, urllib.request, os, threading
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).parent))
from window import World, T, meant, seen
name, weights = sys.argv[1], sys.argv[2]; LIMIT=float(os.environ.get("LIMIT","110")); ONLY=os.environ.get("ONLY")
src=open(ROOT / "Sources/Providers/ClaudeProvider/Chat/SmallModel.swift").read()
SYSTEM="\n".join(l[4:] for l in re.search(r'static let instructions = """\n(.*?)\n    """',src,re.S)[1].split("\n"))
def tool(n,d,p): return {"type":"function","function":{"name":n,"description":d,"parameters":{"type":"object","properties":p,"required":sorted(p)}}}
S={"type":"string"}; TOOLS=[]
for m in re.finditer(r'tool\(\s*"(\w+)",\s*"((?:[^"\\]|\\.)*)",\s*\[(.*?)\]\s*\)(?=,\n|\n  \])',src[src.index("static let tools"):src.index("static func body")],re.S):
    f=m[3]; p={}
    for k in re.findall(r'"(\w+)": (?:text|point|\.object)',f):
        p[k]={"type":"array","items":{"type":"integer"},"minItems":2,"maxItems":2} if k=="coordinate" else {"type":"string","enum":["up","down","left","right"]} if k=="scroll_direction" else S
    TOOLS.append(tool(m[1],m[2],p))
assert len(TOOLS)>=10,[t["function"]["name"] for t in TOOLS]
B=str(ROOT / "build/runtime/llama-server")
log=subprocess.DEVNULL; p=subprocess.Popen([B,"-m",weights,"--host","127.0.0.1","--port",os.environ.get("PORT","18781"),"-c","12288","-np","1","--flash-attn","on","--no-webui","--offline","--jinja","--no-context-shift"]+os.environ.get("SRV","").split(),stdout=log,stderr=log)
threading.Timer(LIMIT,lambda:(print("TIME IS UP",flush=True),p.kill(),os._exit(3))).start()
def post(path,b=None): return json.load(urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:"+os.environ.get("PORT","18781")+path,data=json.dumps(b).encode() if b else None,headers={"Content-Type":"application/json"}),timeout=200))
while True:
    try: post("/health"); break
    except Exception: time.sleep(.1)
extra={"tools":TOOLS,"parallel_tool_calls":True,"temperature":0,"max_tokens":int(os.environ.get("MAX","300")),"chat_template_kwargs":{"enable_thinking":bool(os.environ.get("THINK"))}}
post("/v1/chat/completions",{"messages":[{"role":"system","content":SYSTEM},{"role":"user","content":"Ready?"}],**extra,"max_tokens":1})
if os.environ.get("EXAM")=="2":
    from tasks2 import T2 as T
if os.environ.get("EXAM")=="3":
    from tasks3 import T3 as T
ok=0; toks=[]; steps=[]; TT=[t for i,t in enumerate(T) if not ONLY or str(i) in ONLY.split(",")]
for task,start,good in TT:
    w=start() if callable(start) else World(start); msgs=[{"role":"system","content":SYSTEM},{"role":"user","content":w.text()+f"\n\nRequest: {task}"}]; said=None; trace=[]; done=[]; last=[None,"",0]; t0=time.time()
    for turn in range(7):
        t=time.time(); r=post("/v1/chat/completions",{"messages":msgs,**extra}); steps.append(time.time()-t); toks.append(r["timings"]["predicted_n"]); m=r["choices"][0]["message"]; before=seen(w); calls=m.get("tool_calls") or []
        if not calls: said=m.get("content") or ""; break
        for c in calls:
            n=c["function"]["name"]
            try: a=json.loads(c["function"]["arguments"] or "{}")
            except Exception: a={}
            trace.append(n.replace("ax_","").replace("set_value","set")+":"+"/".join(str(x) for x in a.values())[:44])
            if n in("task_done","ask_user"): said=a.get("summary") or a.get("question") or ""; break
            a=meant(w,a,before); e=w.find(a)[0]; l=(before.get(f"e{e[0]}",e[2]) if e else a.get("element") or a.get("element_id")); res=w.do(n,a)
            what={"ax_press":f'clicked "{l}"',"ax_set_value":f'put "{a.get("text")}" into "{l}"',"open_app":f'opened {a.get("name_or_bundle_id")}',"scroll":"scrolled "+str(a.get("scroll_direction"))}.get(n,n)
            key=c["function"]["arguments"] if n=="ax_press" and not res.startswith("Failed") else None
            if key and key==last[0]: last[2]+=1; done[-1]=f"{last[1]}, {last[2]} times in all"
            else: last[:]=[key,what,1]; done.append(what if not res.startswith("Failed") else f"tried this, but it did not work: {what}. {res[8:]}")
        if said is not None: break
        page=w.text()+f"\n\nRequest: {task}\n\nDone so far:\n"+"\n".join(f"{i}. {d}" for i,d in enumerate(done,1))+"\n\nIs the request fulfilled by these steps? Then call task_done now, and nothing else. If not, do only what is still missing, and never a step twice unless the request says so."
        msgs=[msgs[0],{"role":"user","content":page}]
    where=getattr(start,"__name__",start); g=bool(good(w,said or "")); ok+=g
    print(f"{'OK ' if g else 'BAD'} {time.time()-t0:5.1f}s [{where}] {task} | {' > '.join(trace)} | {(said or '')[:90]!r}",flush=True)
print(f"## {name}: {ok}/{len(TT)} tasks, {len(steps)} steps, median step {sorted(steps)[len(steps)//2]:.1f}s, fastest {min(steps):.1f}s, median {sorted(toks)[len(toks)//2]} tokens written",flush=True); p.kill(); os._exit(0)

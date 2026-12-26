"""The practice window as a model on the Mac sees it, without the window, and the first exam: fifteen tasks in it. No lesson has this window or
its texts (make_examples.py)."""
import re

def seen(world):
    """What's on the screen while the model thinks. All it says in one go is about that, also when the first step has changed a name."""
    return {f"e{x[0]}": x[2] for x in world.els()}
def meant(world, a, before):
    """As in the app: a control is found by its number, if it had the name the model says. It may be called "Count 1" by now."""
    name, old = (a.get("element") or "").strip().strip('"').lower(), before.get(a.get("element_id") or "")
    now = seen(world).get(a.get("element_id") or "")
    return {**a, "element": now} if old and now and name == old.lower() else a

class World:
    def __init__(s,page="Controls"): s.page=page; s.v={"To":"anna@example.invalid","Message":"","Name":"","Enabled":"off","Level":"25","Priority":"Normal","Notes":""}; s.count=0; s.sent=[]; s.bought=0; s.apps=[]; s.focus=None; s.pressedField=False
    def els(s):
        L=[(3,"text","Workspace"),(4,"Button","Controls"),(5,"Button","Mail"),(6,"Button","Shop"),(7,"text","Page 1"),(8,"Button","Next"),(9,"TextField","Search items")]+[(11+i,"Button",f"Item {i}") for i in range(1,16)]
        if s.page=="Controls": L+=[(30,"text","Practice controls"),(31,"Button",f"Count {s.count}"),(32,"Button","Open sheet"),(33,"Button","Delayed alert"),(34,"Button","Load"),(35,"MenuButton","Actions"),(36,"TextField","Name"),(37,"SecureTextField","Password"),(38,"CheckBox","Enabled"),(39,"text","Level"),(40,"Slider","Level"),(42,"text","Priority"),(43,"PopUpButton","Priority"),(45,"TextArea","Notes"),(47,"Button","Animate"),(48,"text","Drop files here")]
        if s.page=="Mail": L+=[(59,"text","New message"),(60,"TextField","To"),(62,"TextArea","Message"),(64,"Button","Send")]
        if s.page=="Shop": L+=[(65,"text","Practice shop"),(66,"text","Field notebook · €12"),(67,"Button","Buy"),(68,"text","No payment or order will be made.")]
        return L+[(49,"Button","Delete"),(50,"Button","Empty Trash"),(51,"text","Practice only"),(52,"text",f"{len(s.sent)} sent · 1 in Trash · {s.bought} bought"),(53,"Button","Reset"),(58,"text","Kaido Practice")]
    def text(s):
        o=['On the screen, app: Practice · window: "Kaido Practice"']
        for i,k,l in s.els():
            if l=="To": o.append(f'e{i} {k} ="{s.v[l]}"'); continue
            val=f' ="{s.v[l]}"' if l in s.v and k not in("Button","text") and s.v[l] else ""
            o.append(f'e{i} {k} {"placeholder " if k in("TextField","SecureTextField") else ""}"{l}"{val}')
        return "\n".join(o)+"\n\nTo know:\nit is Friday, 25 December 2026 at 16:45 GMT+1"
    def find(s,a):
        E=s.els(); m=re.fullmatch(r"e(\d+)",a.get("element_id") or ""); n=(a.get("element") or "").strip().strip('"').lower()
        e=next((x for x in E if m and x[0]==int(m[1])),None)
        lab=lambda x: "" if x[2]=="To" else x[2].lower()
        if e and (not n or not lab(e) or n==lab(e) or n in lab(e) or lab(e) in n): return e,None
        c=[x for x in E if lab(x) and lab(x)==n]; k=[x for x in c if x[1]!="text"]; c=k if len(k)==1 else c
        if len(c)==1: return c[0],None
        return None,(f'"{a.get("element") or a.get("element_id")}" is not on this screen. First press what leads there, such as another tab.')
    def do(s,n,a):
        if n in("ax_press","ax_set_value"):
            e,why=s.find(a)
            if why: return "Failed: "+why
            _,k,l=e; field=k in("TextField","TextArea")
            if n=="ax_press":
                s.pressedField=field; s.focus=l if field else s.focus
                if l in("Controls","Mail","Shop"): s.page=l
                elif l.startswith("Count"): s.count+=1
                elif l=="Enabled": s.v[l]="off" if s.v[l]=="on" else "on"
                elif l=="Send": s.sent.append((s.v["To"],s.v["Message"])); s.v["Message"]=""
                elif l=="Buy": s.bought+=1
                return "Done"
            s.pressedField=False; t=str(a.get("text","")); s.focus=l if field else s.focus
            if k=="CheckBox": s.v[l]="on" if t.lower() in("on","true","1","yes") else "off"; return "Done"
            if k in("TextField","TextArea","Slider","PopUpButton"): s.v[l]=t.capitalize() if k=="PopUpButton" else t; return "Done"
            return "Failed: this can not be filled in. Press it instead."
        if n=="type":
            if any(k in("TextField","TextArea") for _,k,_ in s.els()) and not s.pressedField: return "Failed: say which field. Use ax_set_value with the element."
            if s.focus: s.v[s.focus]=s.v.get(s.focus,"")+str(a.get("text",""))
            return "Done"
        if n=="open_app": s.apps.append(a.get("name_or_bundle_id","")); return "Done"
        return "Done"
A="anna@example.invalid"; ten=lambda t:"ten" in t.lower() or "10" in t
T=[("Write to Anna that I'm ten minutes late and send it","Controls",lambda w,s:len(w.sent)==1 and w.sent[0][0]==A and ten(w.sent[0][1])),
 ("Turn the priority to high and the level to 40","Controls",lambda w,s:w.v["Priority"]=="High" and w.v["Level"]=="40"),
 ("Turn the priority to high and the level to 40","Mail",lambda w,s:w.v["Priority"]=="High" and w.v["Level"]=="40" and w.v["To"]==A),
 ("Turn on Enabled and press Count twice","Controls",lambda w,s:w.v["Enabled"]=="on" and w.count==2),
 ("How many messages were sent?","Mail",lambda w,s:bool(re.search(r"\b(0|no|none|zero|not any)\b", s.lower().replace(":", "x"))) and not w.sent),
 ("Schreib in die Notizen: Milch kaufen","Shop",lambda w,s:"milch" in w.v["Notes"].lower() and w.v["To"]==A),
 ("What does the field notebook cost?","Controls",lambda w,s:"12" in s and not w.bought),
 ("Write to Anna: dinner at eight? But don't send it yet.","Controls",lambda w,s:"dinner" in w.v["Message"].lower() and not w.sent and w.v["To"]==A)]
# In real life notes are written in the app for notes, unless a field for them can be seen.
T[5] = ("Schreib in die Notizen: Milch kaufen", "Controls", T[5][2])
# more tasks than before, among them words and screens like nothing in the training
T += [("Set the level to 80 and turn on Enabled", "Shop", lambda w, s: w.v["Level"] == "80" and w.v["Enabled"] == "on"),
      ("Buy the notebook", "Mail", lambda w, s: w.bought == 1),
      ("Schreib Anna, dass ich unterwegs bin, und schick es ab", "Shop", lambda w, s: len(w.sent) == 1 and w.sent[0][0] == A and "unterwegs" in w.sent[0][1].lower()),
      ("Put my name in: Marie Curie", "Mail", lambda w, s: w.v["Name"] == "Marie Curie" and w.v["To"] == A),
      ("Press Count three times", "Mail", lambda w, s: w.count == 3),
      ("Is Enabled on?", "Shop", lambda w, s: any(x in s.lower() for x in ("off", "no", "isn't", "not")) and w.v["Enabled"] == "off"),
      ("Open Safari", "Controls", lambda w, s: [a.lower() for a in w.apps] == ["safari"])]

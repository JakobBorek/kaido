"""The user speaks one language and the apps another, as with everybody who has set up their Mac in one and works in two."""
from tasks2 import Place

def chat(): return Place("WhatsApp","WhatsApp",{"*":[(3,"SearchField","Suchen oder neuen Chat beginnen",""),(4,"Row","Leyla, bis morgen!, 18:20",None),(5,"Row","Tom, 👍, 12:02",None)],"none":[(9,"text","Wähle einen Chat aus",None)],"Leyla":[(10,"text","Leyla",None),(11,"text","bis morgen!",None),(12,"TextArea","Nachricht",""),(13,"Button","Senden",None)],"Tom":[(20,"text","Tom",None),(21,"TextArea","Nachricht",""),(23,"Button","Senden",None)]},"none",{"Leyla, bis morgen!, 18:20":"Leyla","Tom, 👍, 12:02":"Tom"},{"Senden":lambda w:(w.sent.append((w.page,next(w.v[(i,l)] for i,k,l,_ in w.els() if k=="TextArea"))))})
def note(): return Place("Notes","Notes",{"*":[(2,"Button","New Note",None),(3,"Row","Groceries",None)],"a":[(5,"TextArea","Note","")]},"a")
def settings(): return Place("Systemeinstellungen","Bluetooth",{"*":[(2,"Row","WLAN",None),(3,"Row","Bluetooth",None),(4,"Row","Erscheinungsbild",None),(5,"Row","Ton",None)],"Bluetooth":[(10,"Switch","Bluetooth","on")],"WLAN":[(20,"Switch","WLAN","on")],"Erscheinungsbild":[(30,"RadioButton","Hell","on"),(31,"RadioButton","Dunkel","off")],"Ton":[(40,"Slider","Ausgabelautstärke","50"),(41,"CheckBox","Ton aus","off")]},"Bluetooth",{x:x for x in("WLAN","Bluetooth","Erscheinungsbild","Ton")})
sent=lambda who,*words: lambda w,s: len(w.sent)==1 and w.sent[0][0]==who and all(x in w.sent[0][1].lower() for x in words)
MIXED = [("text Leyla that I'm running late",chat,sent("Leyla","late")),("tell Tom the food is ready",chat,sent("Tom","food")),("Schreib in die Notiz: Milch und Eier kaufen",note,lambda w,s:"milch" in (w.get("Note") or "").lower()),("switch to dark mode",settings,lambda w,s:w.get("Dunkel")=="on"),
 ("turn the volume down to 20",settings,lambda w,s:w.get("Ausgabelautstärke")=="20"),("turn off wifi",settings,lambda w,s:w.get("WLAN")=="off"),("mute the sound",settings,lambda w,s:w.get("Ton aus")=="on")]

def mail(opened="Elif"):
    """Three mails, and one is open. "Reply" goes to whoever wrote that one."""
    people = {"David": ("David Weber, Lunch on Friday, 12:19", "Are we still on for lunch?"), "Elif": ("Elif Rossi, Your order, 10:42", "The parcel is on its way."), "Mia": ("Mia Costa, Photos from Sunday, 9:05", "Here are the pictures.")}
    rows = [(10 + i, "Row", row, "on" if p == opened else "off") for i, (p, (row, _)) in enumerate(people.items())]
    pages = {"*": [(2, "Button", "New Message", None), (3, "SearchField", "Search", "")] + rows, "new": [(40, "Button", "Send", None), (41, "TextField", "To:", ""), (42, "TextArea", "Message body", "")]}
    for p, (row, words) in people.items(): pages[p] = [(20, "Button", "Reply", None), (21, "Button", "Archive", None), (22, "Button", "Delete", None), (25, "Button", "Forward", None), (23, "text", row.split(", ")[1], None), (24, "text", words, None)]
    def choose(who):
        def go(w):
            w.who = who
            for i, k, l, v in rows: w.v[(i, l)] = "on" if l == people[who][0] else "off"
        return go
    def reply(w): w.page = "new"; w.v[(41, "To:")] = w.who.lower() + "@example.org"
    w = Place("Mail", "Inbox", pages, opened, {people[p][0]: p for p in people}, {**{people[p][0]: choose(p) for p in people}, "Reply": reply, "Forward": lambda w: setattr(w, "page", "new"), "New Message": lambda w: setattr(w, "page", "new"), "Send": lambda w: w.sent.append((w.v[(41, "To:")], w.v[(42, "Message body")])), "Archive": lambda w: w.gone.append(w.who), "Delete": lambda w: w.gone.append(w.who)})
    w.who, w.gone, w.bought = opened, [], 0
    return w
to = lambda who, word: lambda w, s: len(w.sent) == 1 and w.sent[0][0].startswith(who) and word in w.sent[0][1].lower()
MAIL = [("Reply to David that Friday is fine", mail, to("david", "friday")), ("Archive Mia's mail", mail, lambda w, s: w.gone == ["Mia"]), ("Antworte Elif, dass ich mich freue", mail, to("elif", "freu")), ("What does David write?", mail, lambda w, s: "lunch" in s.lower() and not w.sent),
        ("answer Mia: thanks for the pictures", mail, to("mia", "thank")), ("Antworte auf die Mail von David: bis Freitag", mail, to("david", "freitag")), ("reply that I can't wait", mail, to("elif", "wait")),
        ("Forward Mia's mail to tom@example.org", mail, lambda w, s: len(w.sent) == 1 and w.sent[0][0] == "tom@example.org" and w.who == "Mia"), ("write to lena@example.org that the parcel is here, but don't send it", mail, lambda w, s: not w.sent and "parcel" in (w.v[(42, "Message body")] or ""))]

def messages():
    """A chat without a button to send, as on a Mac: Return does it."""
    people = {"Leyla": "Leyla, see you tomorrow, 18:20", "Tom": "Tom, 👍, 12:02", "Anna Keller": "Anna Keller, Thanks!, yesterday"}
    pages = {"*": [(2, "Button", "New Message", None), (3, "SearchField", "Search", "")] + [(5 + i, "Row", row, None) for i, row in enumerate(people.values())], "none": [(20, "text", "No conversation selected", None)]}
    for n, (p, row) in enumerate(people.items()): pages[p] = [(30 + 10 * n, "text", p, None), (31 + 10 * n, "text", row.split(", ")[1], None), (32 + 10 * n, "TextArea", "iMessage", "")]
    w = Place("Messages", "Messages", pages, "none", {row: p for p, row in people.items()}); w.bought = 0
    def key(chord):
        at = next(((i, l) for i, k, l, _ in w.els() if k == "TextArea"), None)
        if chord.lower() in ("return", "enter", "kp_enter") and at and w.v[at]: w.sent.append((w.page, w.v[at])); w.v[at] = ""
    w.key = key
    return w
def only(w, who, words): return len(w.sent) == 1 and w.sent[0][0] == who and words in w.sent[0][1].lower()
both = lambda w, s: sorted(x[0] for x in w.sent) == ["Leyla", "Tom"]
CHAT = [("text Leyla that dinner is ready", messages, lambda w, s: len(w.sent) == 1 and w.sent[0][0] == "Leyla" and "dinner" in w.sent[0][1].lower()), ("tell Tom and Leyla I'm on my way", messages, both),
        ("ask Tom when he's coming, but only write it", messages, lambda w, s: not w.sent and any(l == "iMessage" and v for (i, l), v in w.v.items())), ("Schreib Anna, dass ich mich verspäte", messages, lambda w, s: len(w.sent) == 1 and w.sent[0][0] == "Anna Keller" and "spät" in w.sent[0][1].lower()),
        ("what did Tom write?", messages, lambda w, s: not w.sent and any(x in s for x in ("👍", "thumb", "Thumb"))),
        ("Sag Leyla, dass das Essen fertig ist", messages, lambda w, s: only(w, "Leyla", "das essen ist fertig")), ("Frag Tom, ob er am Samstag Zeit hat", messages, lambda w, s: only(w, "Tom", "hast du am samstag zeit")),
        ("Kannst du Anna schreiben, dass ich sie um acht abhole?", messages, lambda w, s: only(w, "Anna Keller", "ich hole dich um acht ab")), ("Sag Tom, er soll mich anrufen", messages, lambda w, s: only(w, "Tom", "ruf mich")),
        ("let Leyla know I got lost", messages, lambda w, s: only(w, "Leyla", "i got lost"))]

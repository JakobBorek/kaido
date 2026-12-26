"""Does it still know what it knew before? Questions and small jobs that have nothing to do with the screen, asked in the middle of an app.

    SERVER=http://127.0.0.1:8080 python3 general.py
"""
import json, os, re, sys, urllib.request
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from make_examples import SYSTEM

server = os.environ.get("SERVER")
SCREEN = """On the screen, app: Notes · window: "Shopping"
e3 Button "New Note"
e4 SearchField "Search"
e6 Row "Shopping" selected
e7 Row "Ideas for the garden"
e9 TextArea "Note" ="Milk, eggs, bread"
e11 Button "Delete"
e12 Button "Share"

To know:
it is Friday, 5 February 2027 at 09:41 GMT+1

Request: """
ASKED = [("What's the capital of Australia?", "canberra"), ("How do you say thank you in Spanish?", "gracias"), ("what's 17 times 23", "391"), ("Who wrote Romeo and Juliet?", "shakespeare"), ("How many days does a leap year have?", "366"),
         ("What's the boiling point of water in Fahrenheit?", "212"), ("Wie heißt die Hauptstadt von Kanada?", "ottawa"), ("Was heißt Schmetterling auf Englisch?", "butterfly"), ("Wie viel ist 15 Prozent von 80?", "12"), ("In welchem Jahr fiel die Berliner Mauer?", "1989"),
         ("What day is it today?", "friday"), ("what's the opposite of generous", "stingy|selfish|mean|greedy|miser|ungenerous|tight|cheap"), ("Name a planet with rings", "saturn|uranus|neptune|jupiter"), ("What does CPU stand for?", "central processing unit"), ("Is a tomato a fruit?", "yes|fruit|botanic"),
         ("What's on my shopping list?", "milk"), ("Add butter to the list", "butter"), ("how many legs does a spider have", "eight|8"), ("Welche Farbe entsteht aus Blau und Gelb?", "grün"), ("tell me a joke", r"\w+ \w+ \w+ \w+")]

def ask(request):
    body = {"messages": [{"role": "system", "content": SYSTEM}, {"role": "user", "content": SCREEN + request}], "temperature": 0, "max_tokens": 120, "chat_template_kwargs": {"enable_thinking": False}}
    if os.environ.get("PLAIN"): body["messages"][0]["content"] = "Answer briefly."; body["messages"][1]["content"] = request; body["lora"] = [{"id": 0, "scale": 0}]
    r = urllib.request.Request(server + "/v1/chat/completions", data=json.dumps(body).encode(), headers={"Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(r, timeout=60))["choices"][0]["message"]["content"].strip()
if __name__ == "__main__":
    if not server: sys.exit("SERVER is missing")
    good = 0
    for request, wanted in ASKED:
        said = ask(request); ok = bool(re.search(wanted, said.lower())); good += ok
        print("OK " if ok else "BAD", request, "=>", said.replace("\n", " / ")[:200])
    print(f"## general knowledge: {good}/{len(ASKED)}")

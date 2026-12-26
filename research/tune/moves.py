"""What somebody does who really knows their Mac: not the button that can be seen, but the one step that does it. macOS, an app, a menu or a website is
told what's wanted, wherever it is.

    do dark mode on | play "Miles Davis" | search "running shoes" Amazon | go "desktop 2" | menu "Rename" | quit Slack

Each family gives what people say, the line, how it stands on the page afterwards, and what's said at the end. What's in the fourth exam (tasks4.py) is
in none of them: not its sentences, and not three of its commands.
"""
import os, random, re
import errands

ARTISTS = ["Billie Eilish", "Daft Punk", "Coldplay", "Adele", "Rammstein", "Die Ärzte", "AnnenMayKantereit", "Peter Fox", "Miles Davis", "Mozart", "Taylor Swift", "Bad Bunny", "The Weeknd", "Kendrick Lamar", "Fleetwood Mac", "Queen", "Rosalía", "Hans Zimmer",
           "Tame Impala", "Beyoncé", "Bausa", "Apache 207", "Ayliva", "Kraftwerk", "Norah Jones", "Arctic Monkeys", "SZA", "Travis Scott", "Ludovico Einaudi", "Cro", "Shakira", "Bob Marley", "Dua Lipa", "Eminem", "Nirvana", "Khruangbin"]
SONGS = [("Bohemian Rhapsody", "Queen"), ("Blinding Lights", "The Weeknd"), ("99 Luftballons", "Nena"), ("Smells Like Teen Spirit", "Nirvana"), ("Dreams", "Fleetwood Mac"), ("Clocks", "Coldplay"), ("One More Time", "Daft Punk"), ("Bad Guy", "Billie Eilish"),
         ("Hello", "Adele"), ("Roller", "Apache 207"), ("Haus am See", "Peter Fox"), ("Paint It Black", "The Rolling Stones"), ("Levitating", "Dua Lipa"), ("Redbone", "Childish Gambino"), ("Africa", "Toto"), ("Take Five", "Dave Brubeck")]
GENRES = {"en": ["jazz", "lo-fi beats", "techno", "deep house", "classical music", "90s hip hop", "reggaeton", "K-pop", "bossa nova", "rain sounds", "white noise", "country", "afrobeats", "movie soundtracks", "piano music", "drum and bass", "punk", "old soul", "salsa", "Christmas songs"],
          "de": ["Jazz", "Lo-Fi", "Techno", "Deep House", "klassische Musik", "Deutschrap", "Schlager", "Hip-Hop aus den Neunzigern", "Regengeräusche", "Klaviermusik", "Filmmusik", "Kinderlieder", "Rockmusik", "Reggae", "Weihnachtslieder", "Punk"]}
MOODS = {"en": [("something calm to work to", "calm focus music"), ("something for my run", "running music"), ("music to fall asleep to", "sleep music"), ("something for the party tonight", "party hits"), ("something to cook to", "cooking playlist"), ("something that wakes me up", "morning energy"), ("something to study to", "study music"), ("music for the gym", "workout")],
         "de": [("was Ruhiges zum Arbeiten", "ruhige Musik zum Arbeiten"), ("was zum Laufen", "Musik zum Laufen"), ("Musik zum Einschlafen", "Musik zum Einschlafen"), ("was für die Party", "Party Hits"), ("was zum Kochen", "Musik zum Kochen"), ("was zum Aufwachen", "Musik zum Aufwachen"), ("Musik fürs Training", "Workout")]}
LISTS = {"en": ["Discover Weekly", "Release Radar", "my running playlist", "my summer playlist", "Top 50", "my playlist Road Trip"], "de": ["Dein Mix der Woche", "Release Radar", "meine Playlist Sommer", "meine Laufplaylist", "Top 50 Deutschland"]}
WANTED = {"en": ["running shoes", "a used road bike", "vegan lasagna", "how to tie a tie", "noise cancelling headphones", "the weather in Lisbon", "cheap flights to Porto", "a birthday present for a ten year old", "standing desks", "how to descale a kettle", "used piano", "winter tires", "the history of Prague", "a rice cooker", "guitar lessons for beginners", "bookshelves", "USB microphones"],
          "de": ["Laufschuhe", "ein gebrauchtes Rennrad", "vegane Lasagne", "wie man eine Krawatte bindet", "Kopfhörer mit Geräuschunterdrückung", "das Wetter in Lissabon", "günstige Flüge nach Porto", "ein Geschenk für einen Zehnjährigen", "höhenverstellbare Schreibtische", "Wasserkocher entkalken", "Winterreifen", "die Geschichte von Prag", "ein Reiskocher", "Gitarre für Anfänger", "Bücherregale"]}
SHOPS = ["Amazon", "eBay", "Etsy", "Kleinanzeigen", "IKEA", "Zalando", "Idealo"]
SITES = ["YouTube", "Google", "Wikipedia", "Reddit", "GitHub", "Pinterest", "TikTok", "Netflix", "Google Maps", "LinkedIn", "IMDb", "Google Images"]
TOPICS = {"en": ["the deposit", "the garden", "the car insurance", "the trip to Lisbon", "the new kitchen", "dad's birthday", "the interview", "the tax return", "the book club", "passwords for the router", "the recipe with lentils", "the training plan"],
          "de": ["die Kaution", "den Garten", "die Autoversicherung", "die Reise nach Lissabon", "die neue Küche", "Papas Geburtstag", "das Vorstellungsgespräch", "die Steuererklärung", "den Lesekreis", "das Linsenrezept", "den Trainingsplan"]}
STORES = [("Mail", {"en": ["find the mail about {t}", "where's that email about {t}", "I need the mail about {t}", "look through my mail for {t}"], "de": ["such die Mail über {t}", "wo ist die Mail über {t}", "ich brauch die Mail über {t}"]}),
          ("Notes", {"en": ["where did I write something about {t}", "what do my notes say about {t}", "look in my notes for {t}", "I wrote down something about {t} once"], "de": ["wo hab ich was über {t} notiert", "such in meinen Notizen nach {t}", "was steht in meinen Notizen über {t}"]}),
          ("Messages", {"en": ["who wrote me about {t}", "find the chat about {t}", "search my messages for {t}"], "de": ["wer hat mir wegen {t} geschrieben", "such in den Nachrichten nach {t}"]}),
          ("Calendar", {"en": ["when was the appointment about {t}", "search my calendar for {t}"], "de": ["such im Kalender nach {t}", "wann war der Termin wegen {t}"]}),
          ("Finder", {"en": ["search the Finder for {t}", "find everything on this Mac about {t}"], "de": ["such im Finder nach {t}", "find alles auf dem Mac über {t}"]}),
          ("Photos", {"en": ["find the photos of {t}", "search my pictures for {t}"], "de": ["such in den Fotos nach {t}", "find die Bilder von {t}"]})]
PLACES = ["Alexanderplatz", "the main station", "Hafenstraße 12", "the nearest pharmacy", "Café Einstein", "the airport", "Zoo Leipzig"]
DOCS = ["Budget 2027", "Thesis draft", "Lease agreement", "Trip plan", "Floor plan", "Team photo", "Invoice June", "CV", "Wedding list", "Quarterly report", "Speech", "Recipe book", "Meeting notes", "Logo draft", "Roadmap"]
SHORTCUTS = {"en": ["Good Morning", "Resize Photos", "Start Work", "Movie Night", "Log Water", "Text to PDF"], "de": ["Guten Morgen", "Fotos verkleinern", "Feierabend", "Filmabend", "Wasser eintragen"]}
SPEAKERS = [("AirPods", ("my AirPods", "the AirPods"), ("meine AirPods", "die AirPods")), ("speakers", ("the speakers", "the Mac's own speakers"), ("die Lautsprecher", "die eingebauten Lautsprecher")), ("HomePod", ("the HomePod",), ("den HomePod",)), ("TV", ("the TV",), ("den Fernseher",)), ("monitor", ("the monitor", "the display's speakers"), ("den Monitor",))]
APPS = ["Safari", "Notes", "Mail", "Calendar", "Spotify", "Finder", "Photos", "Messages", "Slack", "Preview", "Figma", "Keynote", "Pages", "Zoom", "WhatsApp", "Terminal", "Numbers", "Discord"]

# What people call a setting that they'd have to look for, and what macOS calls it.
SETTINGS = [("Login Items", "Anmeldeobjekte", ["which apps start by themselves", "the apps that open at startup"], ["welche Apps von allein starten", "was beim Hochfahren aufgeht"]),
    ("Wallpaper", "Hintergrundbild", ["the picture on my desktop", "a new background picture"], ["das Bild auf meinem Schreibtisch", "ein neues Hintergrundbild"]), ("Storage", "Speicher", ["how full my disk is", "what takes up all the space"], ["wie voll die Festplatte ist", "was so viel Platz braucht"]),
    ("Microphone", "Mikrofon", ["which apps may use the microphone", "microphone permissions"], ["welche Apps das Mikrofon benutzen dürfen"]), ("Touch ID", "Touch ID", ["a new fingerprint", "my fingerprints"], ["einen neuen Fingerabdruck", "meine Fingerabdrücke"]),
    ("Software Update", "Softwareupdate", ["whether there's a new macOS", "updates for the Mac"], ["ob es ein neues macOS gibt", "Updates für den Mac"]), ("Date & Time", "Datum & Uhrzeit", ["the time zone", "the clock of the Mac"], ["die Zeitzone", "die Uhr vom Mac"]),
    ("Trackpad", "Trackpad", ["how the trackpad reacts", "tap to click"], ["wie das Trackpad reagiert"]), ("Mouse", "Maus", ["how fast the mouse moves"], ["wie schnell die Maus ist"]), ("Printers & Scanners", "Drucker & Scanner", ["my printer", "a new printer"], ["meinen Drucker", "einen neuen Drucker"]),
    ("Notifications", "Mitteilungen", ["which apps may disturb me", "notifications"], ["welche Apps mich stören dürfen"]), ("Users & Groups", "Benutzer & Gruppen", ["who can log in on this Mac", "a second user"], ["wer sich hier anmelden darf", "einen zweiten Benutzer"]),
    ("Keyboard Shortcuts", "Tastaturkurzbefehle", ["my keyboard shortcuts"], ["meine Tastenkürzel"]), ("Hot Corners", "Aktive Ecken", ["what happens in the corners of the screen"], ["was in den Ecken vom Bildschirm passiert"]), ("Default Browser", "Standardbrowser", ["which browser opens links"], ["mit welchem Browser Links aufgehen"]),
    ("Time Machine", "Time Machine", ["my backups"], ["meine Backups"]), ("Text Size", "Textgröße", ["bigger letters on the whole Mac"], ["größere Schrift auf dem ganzen Mac"]), ("Language", "Sprache", ["the language of my Mac"], ["die Sprache vom Mac"]), ("VPN", "VPN", ["the VPN"], ["das VPN"]),
    ("Resolution", "Auflösung", ["the resolution of the screen"], ["die Auflösung vom Bildschirm"]), ("Screen Time", "Bildschirmzeit", ["how long I sit at the Mac every day"], ["wie lange ich jeden Tag am Mac sitze"]), ("Accessibility", "Bedienungshilfen", ["help for people who can't see well"], ["Hilfen für Leute, die schlecht sehen"]),
    ("Focus", "Fokus", ["do not disturb"], ["Nicht stören"]), ("Battery", "Batterie", ["the battery settings", "low power mode"], ["den Stromsparmodus"]), ("Sharing", "Freigaben", ["file sharing"], ["die Dateifreigabe"])]

# Commands that every app has in its menus and hardly any shows. In the language of the app, with what people say for them.
COMMANDS = [("Print…", "Drucken…", ["print this", "I need this on paper", "print two copies of it"], ["druck das", "ich brauch das auf Papier"]), ("Export as PDF…", "Als PDF exportieren…", ["save this as a PDF", "make a PDF out of it", "I need a PDF of this"], ["mach ein PDF daraus", "speicher das als PDF", "ich brauch das als PDF"]),
    ("Rename…", "Umbenennen…", ["give this document another name", "rename this"], ["gib dem Dokument einen anderen Namen", "benenn das um"]), ("Duplicate", "Duplizieren", ["make a copy of this", "duplicate it"], ["mach eine Kopie davon", "duplizier das"]), ("New Playlist", "Neue Playlist", ["make a new playlist", "I want an empty playlist"], ["leg eine neue Playlist an"]),
    ("Zoom In", "Vergrößern", ["make everything here bigger", "zoom in"], ["mach das hier größer", "zoom rein"]), ("Zoom Out", "Verkleinern", ["zoom out", "make it smaller on the screen"], ["zoom raus"]), ("Actual Size", "Originalgröße", ["back to the normal size", "a hundred percent please"], ["wieder normale Größe"]),
    ("Show Sidebar", "Seitenleiste einblenden", ["bring the sidebar back", "where did the sidebar go"], ["wo ist die Seitenleiste hin", "zeig die Seitenleiste"]), ("Hide Sidebar", "Seitenleiste ausblenden", ["get rid of the sidebar", "hide the sidebar"], ["mach die Seitenleiste weg"]), ("Hide Toolbar", "Symbolleiste ausblenden", ["hide the toolbar"], ["blend die Symbolleiste aus"]),
    ("Undo", "Widerrufen", ["undo that", "take that back"], ["mach das rückgängig", "nimm das zurück"]), ("Redo", "Wiederholen", ["redo it", "do it again after all"], ["doch wieder herstellen"]), ("Select All", "Alles auswählen", ["select everything", "mark all of it"], ["markier alles", "wähl alles aus"]),
    ("Find and Replace…", "Suchen und Ersetzen…", ["replace a word everywhere in the text", "find and replace"], ["ersetz ein Wort im ganzen Text"]), ("Bold", "Fett", ["make that bold"], ["mach das fett"]), ("Italic", "Kursiv", ["put it in italics"], ["mach das kursiv"]), ("Check Spelling", "Rechtschreibung prüfen", ["check my spelling", "are there any typos"], ["prüf die Rechtschreibung", "sind da Tippfehler drin"]),
    ("Get Info", "Informationen", ["how big is this file", "tell me more about this file"], ["wie groß ist die Datei", "zeig mir die Infos dazu"]), ("Rotate Left", "Links drehen", ["turn the picture to the left", "rotate it"], ["dreh das Bild nach links"]), ("Flip Horizontal", "Horizontal spiegeln", ["mirror the picture"], ["spiegel das Bild"]),
    ("Sort by Date", "Nach Datum sortieren", ["newest first", "sort this by date"], ["das Neueste zuerst", "sortier das nach Datum"]), ("Sort by Name", "Nach Name sortieren", ["put these in alphabetical order"], ["sortier das alphabetisch"]), ("New Window", "Neues Fenster", ["open one more window of this"], ["mach noch ein Fenster davon auf"]),
    ("Reopen Last Closed Tab", "Zuletzt geschlossenen Tab öffnen", ["I closed that tab by mistake", "bring back the tab I just closed"], ["ich hab den Tab aus Versehen zugemacht", "hol den Tab zurück"]), ("Add Bookmark…", "Lesezeichen hinzufügen…", ["bookmark this page", "I want to come back to this page later"], ["setz ein Lesezeichen", "merk dir die Seite als Lesezeichen"]),
    ("Show History", "Verlauf anzeigen", ["which pages was I on yesterday", "show me the history"], ["auf welchen Seiten war ich gestern"]), ("Insert Table", "Tabelle einfügen", ["put a table in here"], ["füg eine Tabelle ein"]), ("Page Break", "Seitenumbruch", ["start a new page here"], ["fang hier eine neue Seite an"]),
    ("Bulleted List", "Aufzählung", ["make this a list with dots"], ["mach eine Liste mit Punkten daraus"]), ("Align Center", "Zentrieren", ["put this text in the middle of the line"], ["setz den Text in die Mitte"]), ("Show Ruler", "Lineal einblenden", ["show the ruler"], ["zeig das Lineal"]), ("Slideshow", "Diashow", ["show these as a slideshow"], ["zeig das als Diashow"]),
    ("Shuffle", "Zufällige Wiedergabe", ["play them in any order", "shuffle this"], ["spiel das durcheinander"]), ("Repeat", "Wiederholen", ["play this on repeat"], ["spiel das in Dauerschleife"]), ("Version History", "Versionsverlauf", ["what did this look like last week"], ["wie sah das letzte Woche aus"]), ("Save", "Sichern", ["save it", "save my work"], ["speicher das", "sicher das"]),
    ("Paste and Match Style", "Einsetzen und Stil anpassen", ["paste it without the formatting"], ["füg das ohne Formatierung ein"]), ("Lock Note", "Notiz sperren", ["protect this note"], ["sperr diese Notiz"]), ("Mark as Unread", "Als ungelesen markieren", ["mark it as unread"], ["markier das als ungelesen"]), ("Get All New Mail", "Neue E-Mails abrufen", ["are there new mails", "check for new mail"], ["gibt es neue Mails", "ruf die Mails ab"])]

SIDES = {"en": {"left": ["on the left", "on the left side", "to the left"], "right": ["on the right", "on the right side", "to the right"], "top left": ["in the top left corner"], "bottom right": ["in the bottom right corner"], "center": ["in the middle"], "next display": ["on the other monitor", "on the big display"], "full": ["over the whole screen"]},
         "de": {"left": ["nach links", "auf die linke Seite"], "right": ["nach rechts", "auf die rechte Seite"], "top left": ["oben links in die Ecke"], "bottom right": ["unten rechts in die Ecke"], "center": ["in die Mitte"], "next display": ["auf den anderen Monitor"], "full": ["über den ganzen Bildschirm"]}}
NTH = {"en": ["first", "second", "third", "fourth"], "de": ["ersten", "zweiten", "dritten", "vierten"]}

class Move:
    """`steps`: (line, how it stands on the page, other lines that are just as good). `name`: what a control that does the same would be called."""
    def __init__(s, ask, line, did, end, also=(), name=None, on=None):
        s.ask, s.steps, s.end, s.name, s.on = ask, [(line, did, list(also))], end, name, on
    def then(s, other): s.steps += other.steps; return s

def quoted(verb, what, place=None): return f'{verb} "{what}"' + (f" {place}" if place else "")

def play(r, L, de):
    kind, app = r.random(), r.choice((None, None, None, "Spotify", "Music")); at = {"Spotify": L(r.choice((" on Spotify", " in Spotify")), " auf Spotify"), "Music": L(" in Apple Music", " in Apple Music")}.get(app, "")
    if kind < .3: x = r.choice(ARTISTS); ask = L(r.choice((f"play {x}", f"put on {x}", f"something by {x}", f"play some {x}", f"I want to hear {x}", f"let's listen to {x}", f"I feel like {x}")), r.choice((f"spiel {x}", f"mach {x} an", f"ich will {x} hören", f"leg mal {x} auf", f"was von {x}", f"Lust auf {x}")))
    elif kind < .5: t, by = r.choice(SONGS); x = r.choice((t, f"{t} {by}")); ask = L(r.choice((f"play {t} by {by}", f"I want to hear {t} by {by}", f"put on {t} from {by}")), r.choice((f"spiel {t} von {by}", f"ich will {t} von {by} hören"))); x = f"{t} {by}"
    elif kind < .75: x = r.choice(GENRES["de" if de else "en"]); ask = L(r.choice((f"play some {x}", f"put some {x} on", f"some {x} would be nice", f"how about some {x}", f"I'm in the mood for {x}", f"{x} please")), r.choice((f"spiel {x}", f"mach mal {x} an", f"ich hätte gern {x}", f"wie wär's mit {x}")))
    elif kind < .9: ask, x = r.choice(MOODS["de" if de else "en"]); ask = L(r.choice((f"play {ask}", f"I need {ask}", f"put on {ask}")), r.choice((f"spiel {ask}", f"ich brauch {ask}", f"mach {ask} an")))
    else: ask = r.choice(LISTS["de" if de else "en"]); x = re.sub(r"^(my playlist|my|meine Playlist|meine) ", "", ask); ask = L(f"play {ask}", f"spiel {ask}")
    return Move(ask + at, quoted("play", x, app), f'played "{x}"', L(f"Playing {x}.", f"{x} läuft."), name=x)

def search(r, L, de):
    kind = r.random(); lang = "de" if de else "en"; bare = lambda t: re.sub(r"^(the|a|an|my|die|der|das|den|ein|eine) ", "", t)
    if kind < .32:
        q, site = r.choice(WANTED[lang]), r.choice(SHOPS); ask = L(r.choice((f"look for {q} on {site}", f"find {q} on {site}", f"search {site} for {q}", f"I want to buy {q}, look on {site}", f"what does {site} have, {q}")), r.choice((f"such {q} bei {site}", f"schau bei {site} nach {q}", f"find {q} auf {site}")))
    elif kind < .62:
        q, site = r.choice(WANTED[lang]), r.choice(SITES); ask = L(r.choice((f"search {site} for {q}", f"look up {q} on {site}", f"{site}: {q}", f"is there something on {site} about {q}", f"show me {q} on {site}")), r.choice((f"such auf {site} nach {q}", f"schau auf {site} nach {q}", f"gibt es auf {site} was zu {q}", f"zeig mir {q} auf {site}")))
        if site == "Google": ask = L(r.choice((f"google {q}", f"look up {q}", f"search the web for {q}", f"find out about {q}")), r.choice((f"google {q}", f"such im Netz nach {q}", f"google mal {q}")))
    elif kind < .9:
        site, ways = r.choice(STORES); q = r.choice(TOPICS[lang]); ask = r.choice(ways[lang]).format(t=q)
    else:
        site, q = "Maps", r.choice(PLACES); ask = L(r.choice((f"where is {q}", f"show me {q} on the map", f"how do I get to {q}")), r.choice((f"wo ist {q}", f"zeig mir {q} auf der Karte")))
    q = bare(q); return Move(ask, quoted("search", q, site), f'searched for "{q}" in {site}', L(f"Here's what {site} has for {q}.", f"Hier ist, was {site} zu {q} hat."))

def here(r, L, de):
    """In the app in front, whose search field nobody sees."""
    q = re.sub(r"^(the|a|an|die|der|das|den|ein|eine) ", "", r.choice(TOPICS["de" if de else "en"])); ask = L(r.choice((f"search for {q} in here", f"find {q} in this app", f"where is something about {q} in here", f"search this for {q}")), r.choice((f"such hier nach {q}", f"wo steht hier was über {q}", f"find hier {q}")))
    return Move(ask, quoted("search", q), f'searched for "{q}"', L(f"Here are the results for {q}.", f"Hier sind die Treffer für {q}."), name="Search")

def desktop(r, L, de):
    n = r.randint(1, 4); kind = r.random()
    if kind < .7: ask = L(r.choice((f"go to desktop {n}", f"switch to desktop {n}", f"show me the {NTH['en'][n - 1]} desktop", f"desktop {n}", f"jump to space {n}")), r.choice((f"geh auf Schreibtisch {n}", f"zeig mir den {NTH['de'][n - 1]} Schreibtisch", f"Schreibtisch {n}", f"spring auf Schreibtisch {n}"))); x, end, also = f"desktop {n}", L(f"This is desktop {n}.", f"Das ist Schreibtisch {n}."), []
    else: way = r.choice(("next", "previous")); ask = L({"next": r.choice(("next desktop", "one desktop to the right", "the desktop on the right")), "previous": r.choice(("back to the previous desktop", "one desktop to the left", "the desktop on the left"))}[way], {"next": r.choice(("nächster Schreibtisch", "einen Schreibtisch nach rechts")), "previous": r.choice(("zurück zum vorigen Schreibtisch", "einen Schreibtisch nach links"))}[way]); x, end, also = f"{way} desktop", L("Here it is.", "Da ist er."), []
    return Move(ask, quoted("go", x), f'went to "{x}"', end, also)

def window(r, L, de):
    x = r.choice(DOCS); ask = L(r.choice((f"take me back to {x}", f"where did my {x} go, it was open a minute ago", f"I had {x} open somewhere", f"switch to the {x} window", f"bring up {x} again", f"{x} is open on some other desktop, get it")), r.choice((f"bring mich zurück zu {x}", f"wo ist mein Fenster mit {x} hin", f"ich hatte {x} irgendwo offen", f"hol {x} wieder nach vorn", f"{x} ist auf einem anderen Schreibtisch, hol das")))
    return Move(ask, quoted("go", x), f'went to "{x}"', L(f"Here's {x}.", f"Hier ist {x}."), name=x)

def file(r, L, de):
    x = r.choice(DOCS); ask = L(r.choice((f"open the {x}", f"open my {x}", f"I need the {x}", f"get me the file {x}", f"where's my {x}, open it")), r.choice((f"öffne {x}", f"ich brauch {x}", f"mach die Datei {x} auf", f"hol mir {x}")))
    return Move(ask, quoted("go", x), f'went to "{x}"', L(f"{x} is open.", f"{x} ist offen."), name=x)

def folder(r, L, de):
    x, g = r.choice((("Documents", "Dokumente"), ("Pictures", "Bilder"), ("Applications", "Programme"), ("Movies", "Filme"), ("iCloud Drive", "iCloud Drive"), ("Downloads", "Downloads"))); x = L(x, g)
    ask = L(r.choice((f"open my {x.lower() if x != 'iCloud Drive' else x} folder", f"show me the {x} folder", f"go to {x}")), r.choice((f"öffne den Ordner {x}", f"zeig mir den Ordner {x}"))); return Move(ask, quoted("go", x), f'went to "{x}"', L(f"Here's the folder {x}.", f"Hier ist der Ordner {x}."), name=x)

def setting(r, L, de):
    en, ger, ways, wege = r.choice(SETTINGS); x = L(en, ger); told = r.choice(L(ways, wege))
    ask = L(r.choice((f"open the {en} settings", f"take me to the settings for {en}", f"I want to change {told}", f"I want to see {told}", f"get me to {told}", f"{en} settings")), r.choice((f"öffne die Einstellungen für {ger}", f"ich will ändern, {told}" if told.startswith(("welche", "was", "wie", "wer", "ob", "mit")) else f"ich will {told} ändern", f"ich will sehen, {told}" if told.startswith(("welche", "was", "wie", "wer", "ob", "mit")) else f"zeig mir {told}", f"bring mich zu {ger}")))
    return Move(ask, quoted("go", x), f'went to "{x}"', L(f"Here are the settings for {en}.", f"Hier sind die Einstellungen für {ger}."))

def menu(r, L, de, german):
    en, ger, ways, wege = r.choice(COMMANDS); x = (ger if german else en).rstrip("…"); ask = r.choice(L(ways, wege))
    return Move(ask, quoted("menu", x), f'chose "{x}" in the menus', L(r.choice(("Done.", f"I chose {x}.")), r.choice(("Erledigt.", f"{x} ist gewählt."))), name=x)

SWITCH = [  # what to change, and how people ask for it: on, off, an, aus, and what's said then
    ("dark mode", ["dark mode please", "the white hurts my eyes", "switch the Mac to dark", "use the dark look", "it's late, go dark"], ["back to light mode", "make it light again", "no more dark mode", "I want the light look back"], ["Dunkelmodus bitte", "das Weiß tut in den Augen weh", "stell den Mac auf dunkel"], ["wieder hell bitte", "kein Dunkelmodus mehr", "zurück zum hellen Modus"], ("Dark mode is on.", "Light mode is on."), ("Der Dunkelmodus ist an.", "Der helle Modus ist an.")),
    ("night shift", ["less blue light please", "turn on Night Shift", "the screen looks so blue, make the colors warmer", "warmer colors for the evening"], ["turn off Night Shift", "the colors are all yellow, normal ones please"], ["weniger blaues Licht bitte", "Night Shift an", "wärmere Farben für den Abend"], ["Night Shift aus", "die Farben sind so gelb, normal bitte"], ("Night Shift is on.", "Night Shift is off."), ("Night Shift ist an.", "Night Shift ist aus.")),
    ("true tone", ["turn on True Tone"], ["turn off True Tone", "True Tone off, I'm editing photos"], ["True Tone an"], ["True Tone aus"], ("True Tone is on.", "True Tone is off."), ("True Tone ist an.", "True Tone ist aus.")),
    ("wi fi", ["turn the Wi-Fi back on", "I want to be online again", "Wi-Fi on"], ["switch off the wifi", "take me offline", "no internet for me now", "wifi off"], ["WLAN wieder an", "ich will wieder online sein"], ["schalt das WLAN ab", "ich will offline sein", "WLAN aus bitte"], ("Wi-Fi is on.", "Wi-Fi is off."), ("WLAN ist an.", "WLAN ist aus.")),
    ("bluetooth", ["turn on Bluetooth", "Bluetooth on, my mouse doesn't connect"], ["Bluetooth off", "turn Bluetooth off"], ["Bluetooth an", "schalt Bluetooth ein"], ["Bluetooth aus", "mach Bluetooth aus"], ("Bluetooth is on.", "Bluetooth is off."), ("Bluetooth ist an.", "Bluetooth ist aus.")),
    ("hide dock", ["hide the Dock by itself", "make the Dock disappear when I don't use it", "I need the space of the Dock"], ["I want to see the Dock all the time", "the Dock should stay", "bring the Dock back for good"], ["blend das Dock von allein aus", "das Dock soll verschwinden, wenn ich es nicht brauche"], ["das Dock soll immer da sein", "ich will das Dock wieder sehen"], ("The Dock hides by itself now.", "The Dock stays now."), ("Das Dock blendet sich jetzt aus.", "Das Dock bleibt jetzt da.")),
    ("dock magnification", ["the icons in the Dock should grow when I point at them"], ["the Dock icons shouldn't jump at me"], ["die Symbole im Dock sollen beim Draufzeigen größer werden"], ["die Dock-Symbole sollen nicht mehr größer werden"], ("They grow now.", "They stay small now."), ("Sie werden jetzt größer.", "Sie bleiben jetzt klein.")),
    ("stage manager", ["turn on Stage Manager", "put my windows in little groups at the side"], ["Stage Manager off", "I don't like these groups of windows at the side"], ["Stage Manager an"], ["Stage Manager aus"], ("Stage Manager is on.", "Stage Manager is off."), ("Stage Manager ist an.", "Stage Manager ist aus.")),
    ("volume", ["sound back on", "unmute the Mac"], ["mute it", "no sound please", "be quiet, someone's calling"], ["Ton wieder an"], ["Ton aus", "mach den Ton aus", "stumm bitte"], ("The sound is on.", "It's muted."), ("Der Ton ist an.", "Es ist stumm."))]

LEVEL = [("brightness", ["the display is too dim, I can hardly read", "brighter display please", "turn the brightness up"], ["dim the display a bit", "turn the brightness down", "a darker display please, it's night"], ["das Display ist zu dunkel, ich kann kaum lesen", "Helligkeit rauf", "Bildschirm heller"], ["dimm das Display etwas", "Helligkeit runter", "mach das Display dunkler"], ["brightness to {n}", "set the display to {n} percent brightness"], ["Helligkeit auf {n}", "stell die Helligkeit auf {n} Prozent"], ("The display is brighter.", "The display is darker.", "The brightness is at {n}."), ("Das Display ist heller.", "Das Display ist dunkler.", "Die Helligkeit steht auf {n}.")),
    ("volume", ["louder", "I can't hear it, turn it up", "a bit louder please"], ["quieter please", "that's too loud", "turn it down a little"], ["lauter", "ich hör nichts, mach lauter"], ["leiser bitte", "das ist zu laut"], ["volume {n}", "set the volume to {n} percent"], ["Lautstärke auf {n}", "stell die Lautstärke auf {n}"], ("It's louder.", "It's quieter.", "The volume is at {n}."), ("Es ist lauter.", "Es ist leiser.", "Die Lautstärke steht auf {n}.")),
    ("keyboard light", ["I can't see the keys", "light up the keyboard", "brighter keys please"], ["the keys are too bright", "dim the keyboard"], ["ich seh die Tasten nicht", "mach die Tastatur heller"], ["die Tasten sind zu hell"], ["keyboard light to {n}"], ["Tastaturlicht auf {n}"], ("The keys are brighter.", "The keys are darker.", "The keyboard light is at {n}."), ("Die Tasten sind heller.", "Die Tasten sind dunkler.", "Das Tastaturlicht steht auf {n}.")),
    ("dock size", ["a bigger Dock please", "the icons in the Dock are tiny"], ["make the Dock smaller", "the Dock is huge"], ["mach das Dock größer"], ["das Dock ist riesig, kleiner bitte"], ["Dock size {n}"], ["Dock auf Größe {n}"], ("The Dock is bigger.", "The Dock is smaller.", "The Dock's size is {n}."), ("Das Dock ist größer.", "Das Dock ist kleiner.", "Die Größe vom Dock ist {n}."))]

ONCE = [("lock screen", ["lock my Mac", "I'm stepping away, lock the screen", "nobody should use this while I'm gone"], ["sperr den Mac", "ich bin kurz weg, sperr den Bildschirm"], ("It's locked.", "Ist gesperrt.")), ("display off", ["turn the display off", "black screen please, but keep running"], ["mach das Display aus", "Bildschirm schwarz bitte"], ("The display is off.", "Das Display ist aus.")),
    ("sleep", ["put the Mac to sleep", "I'm done for today, go to sleep, Mac"], ["leg den Mac schlafen", "Ruhezustand bitte"], ("Good night.", "Gute Nacht.")), ("screen saver", ["start the screen saver"], ["starte den Bildschirmschoner"], ("The screen saver is on.", "Der Bildschirmschoner läuft.")),
    ("mission control", ["show me everything that's open", "I want to see all my windows at once"], ["zeig mir alles, was offen ist", "alle Fenster auf einmal bitte"], ("Here's everything.", "Hier ist alles.")), ("show desktop", ["show me the desktop", "push all the windows aside, I need a file on the desktop"], ["zeig mir den Schreibtisch", "schieb mal alle Fenster weg"], ("Here's the desktop.", "Hier ist der Schreibtisch.")),
    ("app windows", ["show me all windows of this app"], ["zeig alle Fenster von dieser App"], ("Here are its windows.", "Hier sind die Fenster.")), ("hide others", ["hide everything but this", "I want to see only this app"], ["blend alles andere aus", "ich will nur diese App sehen"], ("Everything else is hidden.", "Alles andere ist ausgeblendet.")),
    ("eject", ["eject my drive", "I want to pull out the USB stick"], ["wirf die Festplatte aus", "ich will den USB-Stick abziehen"], ("You can pull it out now.", "Du kannst ihn abziehen.")), ("empty trash", ["empty the trash", "get rid of everything in the trash"], ["leer den Papierkorb", "Papierkorb leeren"], ("The trash is empty.", "Der Papierkorb ist leer.")),
    ("screenshot screen", ["screenshot please", "take a screenshot of everything"], ["Screenshot bitte", "mach ein Bildschirmfoto"], ("I took a screenshot.", "Der Screenshot ist da.")), ("screenshot area", ["let me pick a part of the screen for a screenshot"], ["Screenshot von einem Ausschnitt"], ("Drag over the part you want.", "Zieh den Ausschnitt auf.")),
    ("screenshot clipboard", ["screenshot, but only to the clipboard"], ["Screenshot in die Zwischenablage"], ("It's on the clipboard.", "Ist in der Zwischenablage.")), ("screenshot window", ["a screenshot of this window only"], ["ein Screenshot nur vom Fenster"], ("I took a screenshot of the window.", "Der Screenshot vom Fenster ist da.")),
    ("next song", ["skip this one", "next song", "I don't like this song"], ["nächstes Lied", "das Lied mag ich nicht"], ("The next one is playing.", "Das nächste läuft.")), ("previous song", ["the song before again"], ["nochmal das Lied davor"], ("The one before is playing.", "Das davor läuft.")), ("pause music", ["pause the music", "stop the music for a second"], ["Musik kurz anhalten", "Pause bitte"], ("Paused.", "Pausiert.")),
    ("dock position left", ["put the Dock on the left side"], ["das Dock nach links"], ("The Dock is on the left.", "Das Dock ist links.")), ("dock position right", ["Dock on the right please"], ["das Dock nach rechts"], ("The Dock is on the right.", "Das Dock ist rechts.")), ("dock position bottom", ["the Dock belongs at the bottom"], ["das Dock wieder nach unten"], ("The Dock is at the bottom.", "Das Dock ist unten.")),
    ("stay awake on", ["the Mac must not go to sleep while this runs", "keep the Mac awake", "the screen has to stay on while I present"], ["der Mac soll nicht einschlafen, solange das läuft", "halt den Mac wach"], ("The Mac stays awake.", "Der Mac bleibt wach.")), ("stay awake off", ["the Mac may sleep again"], ["der Mac darf wieder schlafen"], ("The Mac may sleep again.", "Der Mac darf wieder schlafen."))]

def change(r, L, de):
    kind = r.random()
    if kind < .3:
        what, on, off, an, aus, ends, enden = r.choice(SWITCH); isOn = r.random() < .5; ask = r.choice(L(on if isOn else off, an if isOn else aus)); value = "on" if isOn else "off"; return Move(ask, f"do {what} {value}", f"changed {what} to {value}", L(ends, enden)[0 if isOn else 1], name=what, on=isOn)
    if kind < .48:
        what, up, down, rauf, runter, to, auf, ends, enden = r.choice(LEVEL); k = r.random()
        if k < .4: return Move(r.choice(L(up, rauf)), f"do {what} up", f"changed {what} to up", L(ends, enden)[0], name=what)
        if k < .75: return Move(r.choice(L(down, runter)), f"do {what} down", f"changed {what} to down", L(ends, enden)[1], name=what)
        n = r.choice((10, 20, 25, 30, 40, 50, 60, 70, 75, 80, 90, 100)); return Move(r.choice(L(to, auf)).format(n=n), f"do {what} {n}", f"changed {what} to {n}", L(ends, enden)[2].format(n=n), name=what)
    if kind < .72: what, ways, wege, end = r.choice(ONCE); return Move(r.choice(L(ways, wege)), f"do {what}", did(what), L(*end), name=what)
    if kind < .82:  # where a window goes
        side = r.choice(list(SIDES["en"])); app = r.choice((None, None, None, *APPS[:8])); how = r.choice(L(SIDES["en"][side], SIDES["de"][side])); that = app or L(r.choice(("this window", "the window")), "das Fenster")
        return Move(L(r.choice((f"put {that} {how}", f"move {that} {how}", f"{that} {how} please")), r.choice((f"schieb {that} {how}", f"{that} {how} bitte"))), f"do window {side}" + (f" {app}" if app else ""), f"changed window to {side}" + (f" for {app}" if app else ""), L("It's there now.", "Da ist es jetzt."))
    if kind < .86:
        a, b = r.sample(APPS, 2); one = Move(L(r.choice((f"{a} left, {b} right", f"I want {a} and {b} side by side", f"put {a} and {b} next to each other")), r.choice((f"{a} links, {b} rechts", f"{a} und {b} nebeneinander"))), f"do window left {a}", f"changed window to left for {a}", L(f"{a} and {b} are side by side.", f"{a} und {b} sind nebeneinander."))
        return one.then(Move("", f"do window right {b}", f"changed window to right for {b}", ""))
    if kind < .9: x, en, ger = r.choice(SPEAKERS); how = r.choice(L(en, ger)); return Move(L(r.choice((f"play the sound through {how}", f"switch the sound to {how}", f"I want to listen on {how}")), r.choice((f"den Ton über {how}", f"stell den Ton auf {how}"))), f"do sound output {x}", f"changed sound output to {x}", L(f"Sound comes from {how.replace('my ', 'your ')} now.", f"Der Ton kommt jetzt über {how.replace('meine', 'deine')}."))
    if kind < .925: n, word, wort = r.choice(((20, "twenty minutes", "zwanzig Minuten"), (30, "half an hour", "eine halbe Stunde"), (45, "45 minutes", "45 Minuten"), (120, "two hours", "zwei Stunden"), (180, "three hours", "drei Stunden"))); return Move(L(f"keep the Mac awake for {word}", f"halt den Mac {wort} wach"), f"do stay awake {n}", f"changed stay awake to {n}", L(f"It stays awake for {word}.", f"Er bleibt {wort} wach."))
    if kind < .95: x = r.choice(L(["Taxes", "Holiday 2027", "Old stuff", "For Nora", "Receipts"], ["Steuern", "Urlaub 2027", "Altes", "Für Nora", "Belege"])); return Move(L(r.choice((f"make a folder called {x} on my desktop", f"I need a new folder, {x}")), r.choice((f"mach einen Ordner {x} auf dem Schreibtisch", f"neuer Ordner namens {x}"))), f"do new folder {x}", f"changed new folder to {x}", L(f"The folder {x} is on your desktop.", f"Der Ordner {x} liegt auf dem Schreibtisch."))
    if kind < .975: x = r.choice(SHORTCUTS["de" if de else "en"]); return Move(L(r.choice((f"run my {x} shortcut", f"start the shortcut {x}")), f"führ den Kurzbefehl {x} aus"), f"do shortcut {x}", f"changed shortcut to {x}", L(f"{x} is running.", f"{x} läuft."))
    x = r.choice(L(["see you at eight", "IBAN is on the way", "+49 30 1234"], ["bis um acht", "Liebe Grüße aus Bremen"])); return Move(L(f"copy this for me: {x}", f"kopier mir das: {x}"), f"do copy text {x}", f"changed copy text to {x}", L("It's copied.", "Ist kopiert."))

def did(what):
    """How the app writes it down (SmallModel.step)."""
    for name in ("screenshot", "dock position", "stay awake"):
        if what.startswith(name + " "): return f"changed {name} to {what[len(name) + 1:]}"
    return {"next song": "pressed next song", "previous song": "pressed previous song", "pause music": "pressed pause music"}.get(what, f"changed {what}")

def leave(r, L, de):
    x = r.choice(APPS); return Move(L(r.choice((f"quit {x}", f"close {x}", f"I don't need {x} any more", f"shut {x} down")), r.choice((f"beende {x}", f"mach {x} zu", f"{x} brauch ich nicht mehr"))), f"quit {x}", f"quit {x}", L(f"{x} is closed.", f"{x} ist zu."))

FAMILIES = [(play, 17), (search, 17), (here, 5), (desktop, 6), (window, 5), (file, 6), (folder, 4), (setting, 10), (menu, 15), (change, 28), (leave, 3)]

ERRANDS = float(os.environ.get("ERRANDS", 0))  # this part is timers, files, long texts and software (errands.py)
def move(r, lang, german):
    """One request that's best done without the screen. `german`: the app in front has German menus."""
    de = lang == "de"; L = lambda en, ger: ger if de else en
    if r.random() < ERRANDS:
        make = r.choices([f for f, _ in errands.FAMILIES], [n for _, n in errands.FAMILIES])[0]; return make(r, L, de, Move), make.__name__
    make = r.choices([f for f, _ in FAMILIES], [n for _, n in FAMILIES])[0]
    return (make(r, L, de, german) if make is menu else make(r, L, de)), make.__name__

if __name__ == "__main__":
    # python3 research/tune/moves.py > Tests/Fixtures/Moves.tsv: what the app has to understand, and how it has to write it down.
    r, seen = random.Random(1), {}
    for _ in range(9000):
        ERRANDS = .5 if len(seen) > 150 else 0; m, family = move(r, r.choice(("en", "de")), r.random() < .3)
        for line, words, _ in m.steps:
            key = " ".join(line.split()[:3]) if line.startswith("do ") else (family, len([k for k in seen if k[0] == family]) if len([k for k in seen if isinstance(k, tuple) and k[0] == family]) < 12 else 0)
            seen.setdefault(key, (line, words.split(":\n")[0]))
    print("\n".join(sorted({"\t".join(v) for v in seen.values()})))

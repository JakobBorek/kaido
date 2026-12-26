"""Questions that have nothing to do with the screen. The model knew the answers before. Here it learns to give them at once, and not to look for a button."""

CAPITALS = {"en": [("France", "Paris"), ("Japan", "Tokyo"), ("Portugal", "Lisbon"), ("Norway", "Oslo"), ("Egypt", "Cairo"), ("Poland", "Warsaw"), ("Turkey", "Ankara"), ("New Zealand", "Wellington"), ("Argentina", "Buenos Aires"), ("Greece", "Athens"), ("Finland", "Helsinki"), ("Kenya", "Nairobi")],
            "de": [("Frankreich", "Paris"), ("Japan", "Tokio"), ("Portugal", "Lissabon"), ("Norwegen", "Oslo"), ("Ägypten", "Kairo"), ("Polen", "Warschau"), ("Griechenland", "Athen"), ("Finnland", "Helsinki"), ("Ungarn", "Budapest"), ("Irland", "Dublin")]}
SAYINGS = [("good night", "Italian", "buonanotte"), ("good night", "French", "bonne nuit"), ("please", "Spanish", "por favor"), ("please", "French", "s'il vous plaît"), ("thank you", "Italian", "grazie"), ("thank you", "Japanese", "arigatō"), ("thank you", "Portuguese", "obrigado"), ("cheers", "German", "Prost"),
           ("good morning", "Spanish", "buenos días"), ("I love you", "French", "je t'aime"), ("water", "Spanish", "agua"), ("bread", "German", "Brot"), ("excuse me", "Italian", "scusi"), ("goodbye", "Polish", "do widzenia"), ("yes", "Greek", "nai"), ("where is the station", "German", "Wo ist der Bahnhof?")]
WORDS = [("Eichhörnchen", "squirrel"), ("Regenschirm", "umbrella"), ("Schildkröte", "turtle"), ("Rechnung", "invoice"), ("Führerschein", "driving licence"), ("Steckdose", "socket"), ("Erkältung", "cold"), ("Kühlschrank", "fridge"), ("Gewitter", "thunderstorm"), ("Handschuh", "glove")]
FACTS = {"en": [("How many continents are there?", "Seven."), ("Who painted the Mona Lisa?", "Leonardo da Vinci."), ("What's the largest ocean?", "The Pacific."), ("How many minutes are in a day?", "1,440."), ("Which planet is closest to the sun?", "Mercury."), ("When did the first person walk on the moon?", "In 1969."),
                ("How many strings does a violin have?", "Four."), ("What's the tallest mountain in the world?", "Mount Everest."), ("How long do you boil an egg so it's soft?", "About six minutes."), ("What does PDF stand for?", "Portable Document Format."), ("What's the currency of Switzerland?", "The Swiss franc."), ("Is a whale a fish?", "No, a whale is a mammal."),
                ("How many players are in a football team?", "Eleven on the pitch."), ("What's the chemical symbol for gold?", "Au."), ("Who wrote Faust?", "Goethe."), ("What do bees make?", "Honey and wax."), ("At what temperature does water freeze?", "At 0 degrees Celsius."), ("What's the plural of mouse?", "Mice."), ("How do you spell necessary?", "N-e-c-e-s-s-a-r-y."),
                ("What's a haiku?", "A Japanese poem of three lines with 5, 7 and 5 syllables."), ("How many zeros does a million have?", "Six."), ("What's another word for happy?", "Glad, or cheerful."), ("What's the opposite of ancient?", "Modern."), ("Which month has 28 days?", "All of them, but February has only 28 in most years."), ("How many legs does an insect have?", "Six."),
                ("tell me something funny", "What do you call a fish without eyes? A fsh."), ("tell me a joke", "Why did the scarecrow win a prize? He was outstanding in his field."), ("what can you do", "I operate your Mac for you: open apps, write and send messages, change settings, find things."), ("who are you", "I'm Kaido. I operate your Mac for you."), ("how are you", "I'm fine, thanks. What can I do for you?"), ("thanks", "You're welcome."), ("thank you, that's great", "You're welcome.")],
         "de": [("Wie viele Kontinente gibt es?", "Sieben."), ("Wer hat die Mona Lisa gemalt?", "Leonardo da Vinci."), ("Wie viele Minuten hat ein Tag?", "1440."), ("Welcher Planet ist der Sonne am nächsten?", "Merkur."), ("Wie viele Bundesländer hat Deutschland?", "16."), ("Wie lange muss ein Ei kochen, damit es weich ist?", "Etwa sechs Minuten."), ("Ist ein Wal ein Fisch?", "Nein, ein Wal ist ein Säugetier."),
                ("Wer hat Faust geschrieben?", "Goethe."), ("Wie viele Saiten hat eine Gitarre?", "Sechs."), ("Bei wie viel Grad gefriert Wasser?", "Bei 0 Grad."), ("Wie schreibt man Rhythmus?", "R-h-y-t-h-m-u-s."), ("Was ist das Gegenteil von leise?", "Laut."), ("Wie viele Nullen hat eine Million?", "Sechs."), ("Welche Farbe entsteht aus Rot und Gelb?", "Orange."), ("Was ist die Mehrzahl von Kaktus?", "Kakteen."),
                ("Erzähl mir einen Witz", "Was ist orange und läuft durch den Wald? Eine Wanderine."), ("Was kannst du alles?", "Ich bediene deinen Mac für dich: Apps öffnen, Nachrichten schreiben, Einstellungen ändern, Dinge finden."), ("Wer bist du?", "Ich bin Kaido. Ich bediene deinen Mac für dich."), ("Wie geht's dir?", "Gut, danke. Was kann ich für dich tun?"), ("Danke dir", "Gern geschehen."), ("Super, danke", "Gern geschehen.")]}

def fact(r, lang):
    """A question about the world, and the answer."""
    de = lang == "de"; kind = r.random()
    if kind < .16: land, city = r.choice(CAPITALS[lang]); return (r.choice((f"Was ist die Hauptstadt von {land}?", f"Wie heißt die Hauptstadt von {land}?")), f"{city}.") if de else (r.choice((f"What's the capital of {land}?", f"capital of {land}?")), f"{city}.")
    if kind < .34:
        if de: a, b = r.choice(WORDS); return r.choice((f"Was heißt {a} auf Englisch?", f"Wie sagt man {a} auf Englisch?")), f"{a} heißt {b}."
        a, l, b = r.choice(SAYINGS); return r.choice((f"How do you say {a} in {l}?", f"what's {a} in {l}")), f"“{b}”."
    if kind < .52:
        a, b = r.randint(3, 60), r.randint(3, 40); what = r.randrange(4)
        if what == 0: return (f"Was ist {a} mal {b}?", f"{a * b}.") if de else (r.choice((f"what's {a} times {b}", f"{a} times {b}?")), f"{a * b}.")
        if what == 1: return (f"Wie viel ist {a} plus {b * 7}?", f"{a + b * 7}.") if de else (f"what's {a} plus {b * 7}", f"{a + b * 7}.")
        p, n = r.choice((10, 15, 20, 25, 50)), r.randint(2, 30) * 20
        if what == 2: v = f"{p * n / 100:g}"; return (f"Wie viel sind {p} Prozent von {n}?", f"{v}.") if de else (f"what's {p} percent of {n}", f"{v}.")
        k = r.choice((2, 4, 5, 8, 10)); return (f"Was ist {k * a} geteilt durch {k}?", f"{a}.") if de else (f"divide {k * a} by {k}", f"{a}.")
    if kind < .60:
        c = r.choice((0, 10, 20, 25, 30, 37, 100)); km = r.choice((5, 10, 42, 100))
        if r.random() < .5: return (f"Wie viel Fahrenheit sind {c} Grad Celsius?", f"{c * 9 / 5 + 32:g} Grad Fahrenheit.") if de else (f"what's {c} degrees Celsius in Fahrenheit", f"{c * 9 / 5 + 32:g} degrees Fahrenheit.")
        return (f"Wie viele Meilen sind {km} Kilometer?", f"Etwa {km * .6214:.1f} Meilen.".replace(".", ",", 1)) if de else (f"how many miles is {km} kilometres", f"About {km * .6214:.1f} miles.")
    return r.choice(FACTS[lang])

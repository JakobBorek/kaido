"""Draws 30 interface pictures with three known targets each. The same every time.

    python research/grounding/generate.py OUT      writes 00.png … and targets.json
"""
import json, random, sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

W, H = 1280, 800
FONT = "/System/Library/Fonts/Helvetica.ttc"
fonts = {}


def font(size, bold=False):
    return fonts.setdefault((size, bold), ImageFont.truetype(FONT, size, index=1 if bold else 0))


class Page:
    def __init__(self, dark):
        self.dark = dark
        self.back, self.panel, self.ink, self.soft, self.line = (
            ("#1e1e1e", "#2a2a2a", "#f0f0f0", "#a0a0a0", "#444") if dark
            else ("#ffffff", "#f3f3f5", "#1c1c1e", "#6e6e73", "#d2d2d7"))
        self.image = Image.new("RGB", (W, H), "#3a5f8a" if dark else "#9dbbd8")
        self.draw = ImageDraw.Draw(self.image)
        self.targets = []

    def text(self, x, y, words, size=14, bold=False, color=None, anchor="lm"):
        self.draw.text((x, y), words, font=font(size, bold), fill=color or self.ink, anchor=anchor)

    def box(self, x, y, w, h, fill=None, outline=None, r=6):
        self.draw.rounded_rectangle((x, y, x + w, y + h), r, fill=fill, outline=outline)

    def target(self, prompt, x, y, w, h):
        self.targets.append({"prompt": prompt, "box": [x, y, x + w, y + h]})

    def button(self, x, y, words, w=None, main=False, prompt=None):
        w = w or int(font(14).getlength(words)) + 28
        self.box(x, y, w, 28, "#0a84ff" if main else self.panel, None if main else self.line)
        self.text(x + w / 2, y + 14, words, color="#ffffff" if main else None, anchor="mm")
        self.target(prompt or f"Click the {words} button.", x, y, w, 28)
        return x + w + 10

    def window(self, x, y, w, h, title):
        self.box(x, y, w, h, self.back, self.line, 12)
        for i, c in enumerate(("#ff5f57", "#febc2e", "#28c840")):
            self.draw.ellipse((x + 16 + i * 20, y + 14, x + 28 + i * 20, y + 26), fill=c)
        self.target("Close the window.", x + 14, y + 12, 16, 16)
        self.text(x + w / 2, y + 20, title, 14, True, anchor="mm")
        self.draw.line((x, y + 40, x + w, y + 40), fill=self.line)


NAMES = ["Anna Berger", "Tom Lindqvist", "Maria Costa", "Paul Neumann", "Ida Holm", "Lucas Martin",
         "Sofia Rossi", "Jonas Weber", "Clara Dubois", "Felix Braun"]
SUBJECTS = ["Invoice for November", "Trip to the coast", "Meeting on Monday", "New floor plan",
            "Photos from Saturday", "Your order has shipped", "Question about the lease", "Lunch?"]
FILES = ["Budget 2026.xlsx", "Lease.pdf", "Holiday.jpg", "Notes.txt", "Report.docx", "Logo.svg",
         "Plan.key", "Recipe.md", "Archive.zip", "Voice memo.m4a"]
MENUS = ["File", "Edit", "View", "Insert", "Format", "Window", "Help"]


def menu_bar(p, app):
    p.draw.rectangle((0, 0, W, 26), fill=p.panel)
    x = 20
    p.text(x, 13, app, 13, True)
    x += font(13, True).getlength(app) + 22
    for name in MENUS:
        w = font(13).getlength(name)
        p.text(x, 13, name, 13)
        p.target(f"Open the {name} menu.", int(x - 6), 2, int(w + 12), 22)
        x += w + 22


def mail(p, r):
    menu_bar(p, "Mail")
    p.window(90, 60, 1100, 700, "Inbox")
    x = 110
    for words in r.sample(["Reply", "Forward", "Archive", "Delete", "New Message", "Flag"], 5):
        x = p.button(x, 112, words)
    y = 160
    for name, subject in zip(r.sample(NAMES, 7), r.sample(SUBJECTS, 7)):
        p.text(110, y + 20, name, 14, True)
        p.text(110, y + 42, subject, 13, color=p.soft)
        p.target(f"Open the message from {name}.", 92, y, 358, 62)
        p.draw.line((100, y + 64, 450, y + 64), fill=p.line)
        y += 72
    p.draw.line((452, 150, 452, 760), fill=p.line)
    for i in range(9):
        p.box(480, 210 + i * 26, r.randint(380, 660), 10, p.panel, r=4)


def settings(p, r):
    menu_bar(p, "Settings")
    p.window(200, 90, 880, 600, "Settings")
    for i, name in enumerate(["General", "Sound", "Display", "Network", "Privacy", "Keyboard", "Battery"]):
        y = 150 + i * 40
        p.box(222, y + 5, 22, 22, r.choice(["#0a84ff", "#ff9f0a", "#30d158", "#bf5af2"]), r=5)
        p.text(254, y + 16, name)
        p.target(f"Open the {name} settings in the sidebar.", 212, y, 200, 32)
    p.draw.line((430, 130, 430, 690), fill=p.line)
    rows = ["Play sound on startup", "Show date in menu bar", "Automatic updates", "Dark mode",
            "Large text", "Reduce motion", "Share usage data"]
    for i, name in enumerate(r.sample(rows, 6)):
        y = 160 + i * 62
        p.text(460, y + 20, name)
        on = r.random() < 0.5
        p.box(1000, y + 8, 44, 24, "#30d158" if on else p.line, r=12)
        c = 1032 if on else 1012
        p.draw.ellipse((c - 10, y + 10, c + 10, y + 30), fill="#ffffff")
        p.target(f"Toggle the switch for {name}.", 1000, y + 8, 44, 24)
        p.draw.line((460, y + 48, 1050, y + 48), fill=p.line)


def form(p, r):
    menu_bar(p, "Browser")
    p.window(60, 50, 1160, 720, "Book a table")
    p.box(260, 100, 700, 28, p.panel, r=14)
    p.text(280, 114, "https://example.org/booking", 13, color=p.soft)
    p.target("Click the address bar.", 260, 100, 700, 28)
    fields = r.sample(["Full name", "Email", "Phone", "City", "Guests", "Date", "Comment"], 5)
    for i, name in enumerate(fields):
        y = 180 + i * 76
        p.text(360, y, name, 14, True)
        p.box(360, y + 14, 500, 34, p.back, p.line)
        p.target(f"Click into the {name} field.", 360, y + 14, 500, 34)
    y = 180 + 5 * 76
    p.box(360, y + 6, 18, 18, p.back, p.soft, 4)
    p.text(390, y + 15, "Send me a reminder")
    p.target("Tick the checkbox for the reminder.", 356, y + 2, 26, 26)
    p.button(360, y + 50, "Book now", main=True)
    p.button(480, y + 50, "Cancel")


def files(p, r):
    menu_bar(p, "Files")
    p.window(120, 70, 1040, 660, "Documents")
    for i, name in enumerate(["Recents", "Desktop", "Documents", "Downloads", "Pictures", "Shared"]):
        p.text(150, 146 + i * 34, name)
        p.target(f"Open {name} in the sidebar.", 134, 130 + i * 34, 160, 32)
    p.draw.line((310, 110, 310, 730), fill=p.line)
    for i, name in enumerate(r.sample(FILES, 8)):
        x, y = 350 + (i % 4) * 200, 150 + (i // 4) * 230
        p.box(x + 30, y, 90, 110, p.panel, p.line)
        p.text(x + 75, y + 55, name.split(".")[-1].upper(), 16, True, p.soft, "mm")
        p.text(x + 75, y + 130, name, 13, anchor="mm")
        p.target(f"Select the file {name}.", x + 15, y - 5, 120, 145)


def dialog(p, r):
    r.choice([mail, files, settings])(p, r)
    p.targets.clear()
    x, y = 420, 270
    p.box(x, y, 440, 220, p.back, p.soft, 14)
    title, main, other = r.choice([
        ("Save changes before closing?", "Save", "Don't Save"),
        ("Move the file to the trash?", "Move to Trash", "Keep"),
        ("Allow access to the camera?", "Allow", "Don't Allow"),
        ("Update now or later?", "Update Now", "Later")])
    p.text(x + 220, y + 50, title, 16, True, anchor="mm")
    p.text(x + 220, y + 84, "You can change this at any time.", 13, color=p.soft, anchor="mm")
    p.button(x + 230, y + 160, main, 180, True)
    p.button(x + 30, y + 160, other, 180)
    p.box(x + 30, y + 116, 16, 16, p.back, p.soft, 4)
    p.text(x + 56, y + 124, "Don't ask again", 13)
    p.target("Tick “Don't ask again”.", x + 26, y + 112, 24, 24)


def main(folder):
    out = Path(folder)
    out.mkdir(parents=True, exist_ok=True)
    scenes = []
    kinds = [mail, settings, form, files, dialog]
    for index in range(30):
        r = random.Random(1000 + index)
        p = Page(dark=index % 3 == 2)
        kinds[index % 5](p, r)
        p.image.save(out / f"{index:02}.png")
        scenes.append({"file": f"{index:02}.png", "kind": kinds[index % 5].__name__,
                       "targets": r.sample(p.targets, 3)})
    (out / "targets.json").write_text(json.dumps({"size": [W, H], "scenes": scenes}, indent=1))


main(sys.argv[1])

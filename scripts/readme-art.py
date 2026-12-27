# /// script
# requires-python = ">=3.11"
# dependencies = ["fonttools", "brotli"]
# ///
"""Draws the diagrams of the README, light and dark: uv run scripts/readme-art.py

GitHub shows an SVG without anything from outside, so the letters of Plus Jakarta Sans are inside each file.
"""

import base64
import io
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont

ROOT = Path(__file__).parent.parent
OUT = ROOT / "docs/images/readme"
THEMES = {
    "light": {
        "panel": "#F6F5FB",
        "card": "#FFFFFF",
        "line": "#DAD5EA",
        "ink": "#14121C",
        "soft": "#5B5768",
        "faint": "#8D889C",
        "accent": "#6A2FD6",
        "tint": "#EDE5FC",
        "bad": "#C2413B",
        "badtint": "#FBE9E7",
        "good": "#1E8A5A",
    },
    "dark": {
        "panel": "#17161D",
        "card": "#211F2A",
        "line": "#383447",
        "ink": "#F4F2FA",
        "soft": "#B3AEC2",
        "faint": "#7F7A90",
        "accent": "#B48CF5",
        "tint": "#33264F",
        "bad": "#F28B82",
        "badtint": "#3A2224",
        "good": "#6CCB9A",
    },
}


def font() -> str:
    f = TTFont(ROOT / "Resources/Fonts/PlusJakartaSans.ttf")
    s = subset.Subsetter(subset.Options(layout_features=["kern", "liga"]))
    s.populate(unicodes=[*range(32, 127), *map(ord, "–’“”×→…·€")])
    s.subset(f)
    f.flavor = "woff2"
    b = io.BytesIO()
    f.save(b)
    return base64.b64encode(b.getvalue()).decode()


FONT = font()


class Drawing:
    def __init__(self, width: int, height: int, label: str, theme: str):
        self.x, self.y, self.w, self.h = 0, 0, width, height
        self.label, self.c, self.parts = label, THEMES[theme], []

    def add(self, s: str):
        self.parts.append(s)

    def box(self, x, y, w, h, fill="card", stroke="line", r=16, extra=""):
        edge = f'stroke="{self.c[stroke]}" stroke-width="1.5"' if stroke else ""
        self.add(
            f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{self.c.get(fill, fill)}" {edge} {extra}/>'
        )

    def text(self, x, y, s, size=15, weight=500, ink="soft", anchor="start", extra=""):
        s = s.replace("&", "&amp;").replace("<", "&lt;")
        fill = self.c.get(ink, ink)
        self.add(
            f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{weight}" fill="{fill}" text-anchor="{anchor}" {extra}>{s}</text>'
        )

    def lines(self, x, y, rows, size=15, step=21, **more):
        for i, s in enumerate(rows):
            self.text(x, y + i * step, s, size, **more)

    def path(self, d, ink="accent", width=2.5, arrow=True, extra=""):
        end = 'marker-end="url(#tip)"' if arrow else ""
        self.add(
            f'<path d="{d}" fill="none" stroke="{self.c.get(ink, ink)}" stroke-width="{width}" stroke-linecap="round" {end} {extra}/>'
        )

    def pointer(self, x, y, extra=""):
        self.add(
            f'<path transform="translate({x} {y})" d="M0 0 L7 25 L12.5 14.5 L24 11 Z" fill="url(#glass)" stroke="#fff" stroke-width="2.2" '
            f'stroke-linejoin="round" {extra}/>'
        )

    def write(self, name: str):
        body = "\n".join(self.parts)
        OUT.mkdir(parents=True, exist_ok=True)
        (OUT / f"{name}.svg").write_text(
            f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{self.x} {self.y} {self.w} {self.h}" role="img" aria-label="{self.label}">\n'
            f'<defs><style>@font-face{{font-family:"Jakarta";src:url("data:font/woff2;base64,{FONT}") format("woff2");font-weight:200 800}}'
            'text{font-family:"Jakarta",system-ui,sans-serif}</style>\n'
            f'<marker id="tip" viewBox="0 0 10 10" refX="7" refY="5" markerWidth="11" markerHeight="11" markerUnits="userSpaceOnUse" orient="auto">'
            f'<path d="M1 1 L8 5 L1 9" fill="none" stroke="{self.c["accent"]}" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></marker>\n'
            '<linearGradient id="iris" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#5B5BF0"/><stop offset=".55" stop-color="#8A3FE0"/>'
            '<stop offset="1" stop-color="#C86AE8"/></linearGradient>\n'
            '<linearGradient id="glass" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#C98BFF"/><stop offset="1" stop-color="#5A1FC4"/>'
            f"</linearGradient></defs>\n{body}\n</svg>\n"
        )


def architecture(theme):
    d = Drawing(
        1000,
        610,
        "Hover looks at the live screen, Holo 4 decides from the picture, Hover checks the action, acts, and looks again. On the side: "
        "words said during a task, a memory that gets lighter, and a local eye.",
        theme,
    )
    d.x, d.y, d.w, d.h = 15, 8, 970, 588
    # Holo, above the Mac.
    d.add('<rect x="300" y="16" width="400" height="112" rx="22" fill="url(#iris)"/>')
    d.text(500, 57, "Holo 4 decides", 24, 700, "#fff", "middle")
    d.text(500, 83, "from the picture of the screen", 15.5, 500, "#fff", "middle", 'opacity=".92"')
    d.text(500, 106, "on H’s servers, or on your own", 15.5, 500, "#fff", "middle", 'opacity=".92"')
    d.box(16, 172, 968, 422, "panel", "line", 26)
    d.text(44, 207, "On your Mac", 15, 700, "accent")
    # The loop.
    cards = [
        (44, "You ask", ["by voice or text,", "even while it works"]),
        (284, "Look", ["the live screen,", "2 ms for each look"]),
        (524, "Check", ["still the same target?", "can it be undone?"]),
        (764, "Act", ["mouse and keyboard,", "in any app"]),
    ]
    for x, name, rows in cards:
        d.box(x, 230, 192, 112)
        d.text(x + 20, 266, name, 20, 700, "ink")
        d.lines(x + 20, 293, rows)
    d.path("M240 286 H278")
    d.path("M380 226 V150 Q380 142 380 134")
    d.path("M620 132 V224")
    d.path("M720 286 H758")
    d.path("M860 346 V372 Q860 388 844 388 H396 Q380 388 380 372 V350")
    d.text(620, 379, "then look again", 14, 600, "accent", "middle")
    loop = "M380 286 V72 H620 V286 H860 V388 H380 Z"
    for start in ("0s", "-3.5s"):
        d.add(
            f'<circle r="6" fill="{d.c["accent"]}" stroke="{d.c["panel"]}" stroke-width="2.5"><animateMotion dur="7s" begin="{start}" '
            f'repeatCount="indefinite" path="{loop}"/>'
            '<animate attributeName="opacity" dur="7s" repeatCount="indefinite" '
            f'begin="{start}" calcMode="discrete" keyTimes="0;.037;.099;.32;.384;.483;.512;.606;.965" values="0;1;0;1;0;1;0;1;0"/></circle>'
        )
    # What goes on beside it.
    sides = [
        (
            44,
            "Your words, meanwhile",
            ["Sorted in 0.11 s: a correction,", "a question, another task,", "or not for Hover"],
        ),
        (
            356,
            "A memory that gets lighter",
            ["Old screens leave their text,", "read on the Mac. Then one", "line for each step"],
        ),
        (668, "A local eye", ["Waits for a change, or follows", "what moves, without calling", "the model"]),
    ]
    for x, name, rows in sides:
        d.box(x, 424, 288, 144, "tint", None)
        d.text(x + 20, 458, name, 17, 700, "ink")
        d.lines(x + 20, 486, rows)
    d.write(f"architecture-{theme}")


def window(d, x, y, w, h):
    d.box(x, y, w, h, "card", "line", 12)
    for i, ink in enumerate(("#FF5F57", "#FEBC2E", "#28C840")):
        d.add(f'<circle cx="{x + 18 + i * 14}" cy="{y + 17}" r="4" fill="{ink}"/>')


def click(theme):
    d = Drawing(
        1000,
        300,
        "The page moved between the screenshot and the click: Hover does not click, looks again, then clicks the right button.",
        theme,
    )
    d.box(1, 1, 998, 298, "panel", "line", 22)
    steps = [
        (28, "Holo chooses “Save”", 0),
        (352, "The page moves: no click", 1),
        (676, "Hover looks again, then clicks", 2),
    ]
    for x, name, k in steps:
        window(d, x, 24, 296, 210)
        shift = 0 if k == 0 else 44
        if k:
            d.box(x + 14, 58, 268, 34, "tint", None, 8)
            d.text(x + 28, 80, "A new version is ready", 13.5, 600, "accent")
        for i, wide in enumerate((190, 130)):
            if k == 1 and i == 1:
                continue
            d.box(x + 24, 60 + shift + i * 20, wide, 8, "line", None, 4)
        for i, (word, main) in enumerate((("Save", True), ("Delete", False))):
            y = 98 + shift + i * 44
            d.box(x + 24, y, 120, 36, "accent" if main else "card", None if main else "line", 9)
            d.text(
                x + 84,
                y + 23,
                word,
                14.5,
                650,
                ("#fff" if theme == "light" else "#14121C") if main else "ink",
                "middle",
            )
        if k == 1:
            d.add(
                f'<circle cx="{x + 120}" cy="122" r="17" fill="none" stroke="{d.c["bad"]}" stroke-width="2.5" stroke-dasharray="5 5"/>'
            )
            d.text(x + 146, 127, "not “Save” any more", 13.5, 600, "bad")
        else:
            y = 122 + shift
            if k == 2:
                d.add(
                    f'<circle cx="{x + 120}" cy="{y}" r="10" fill="none" stroke="{d.c["accent"]}" stroke-width="2.5">'
                    '<animate attributeName="r" values="8;30" dur="2s" repeatCount="indefinite"/>'
                    '<animate attributeName="opacity" values="1;0" dur="2s" repeatCount="indefinite"/></circle>'
                )
            d.pointer(x + 120, y)
        d.text(x + 148, 270, name, 16, 650, "bad" if k == 1 else "ink", "middle")
    d.path("M328 129 H346")
    d.path("M652 129 H670")
    d.write(f"click-{theme}")


def eye(theme):
    d = Drawing(
        1000,
        300,
        "In a game of pong the Mac follows the ball by itself: 1 or 2 calls to the model in 45 seconds, against 33 to 36.",
        theme,
    )
    d.box(1, 1, 998, 298, "panel", "line", 22)
    window(d, 28, 24, 420, 252)
    d.box(28, 58, 420, 1.5, "line", None, 0)
    ball = "M60 96 L230 222 L400 96 L230 222 Z"
    move = f'<animateMotion dur="4s" repeatCount="indefinite" path="{ball}"/>'
    d.add(
        f'<g><circle r="9" fill="{d.c["accent"]}"/><path d="M-20 -11 V-20 H-11 M11 -20 H20 V-11 M20 11 V20 H11 M-11 20 H-20 V11" fill="none" '
    )
    d.add(f'stroke="{d.c["accent"]}" stroke-width="2.2" stroke-linecap="round"/>{move}</g>')
    d.add(f'<rect x="-42" y="249" width="84" height="10" rx="5" fill="{d.c["ink"]}">')
    d.add(
        '<animateTransform attributeName="transform" type="translate" dur="4s" repeatCount="indefinite" values="82 0;230 0;384 0;230 0;82 0"/></rect>'
    )
    d.text(488, 62, "Calls to the model in 45 seconds", 18, 700, "ink")
    d.text(488, 102, "One look at a time", 15, 600)
    d.box(488, 114, 360, 28, "line", None, 8)
    d.text(864, 135, "33 to 36", 19, 700, "ink")
    d.text(488, 178, "With the local eye", 15, 600)
    d.add('<rect x="488" y="190" width="20" height="28" rx="8" fill="url(#iris)"/>')
    d.text(524, 211, "1 or 2", 19, 700, "accent")
    d.text(488, 256, "Balls caught: 14 of 14, against 0 of 36 or 37.", 15, 600)
    d.write(f"eye-{theme}")


def memory(theme):
    d = Drawing(
        1000,
        270,
        "The last screenshot is whole, the two before are small, earlier ones leave their text, then one line for each step.",
        theme,
    )
    d.box(1, 1, 998, 268, "panel", "line", 22)
    spots = [
        (28, "After 40 steps", "one line for each step"),
        (270, "Earlier screens", "only their text"),
        (512, "The two before", "480 px wide"),
        (754, "Now", "up to 1920 px wide"),
    ]
    for i, wide in enumerate((180, 150, 190, 130, 170, 120)):
        d.add(f'<circle cx="34" cy="{51 + i * 21}" r="3.5" fill="{d.c["accent"]}"/>')
        d.box(46, 47 + i * 21, wide, 8, "line", None, 4)
    for k in range(2):
        d.box(270 + k * 26, 40 + k * 22, 178, 108, "card", "line", 10)
        for i, wide in enumerate((120, 146, 96, 134)):
            d.box(286 + k * 26, 58 + k * 22 + i * 19, wide, 7, "faint" if k else "line", None, 3.5, 'opacity=".7"')
    for k in range(2):
        x, y = 512 + k * 82, 60 + k * 26
        d.add(
            f'<rect x="{x}" y="{y}" width="126" height="80" rx="8" fill="url(#iris)" stroke="{d.c["panel"]}" stroke-width="4" opacity="{0.45 + k * 0.25}"/>'
        )
        d.box(x + 16, y + 16, 60, 34, "#fff", None, 4, 'opacity=".85"')
    d.add('<rect x="754" y="36" width="218" height="138" rx="12" fill="url(#iris)"/>')
    d.box(778, 56, 138, 88, "#fff", None, 8, 'opacity=".96"')
    for i, wide in enumerate((84, 108, 64)):
        d.box(792, 72 + i * 17, wide, 7, "#CFC6EA", None, 3.5)
    d.pointer(890, 122)
    for x, name, what in spots:
        d.text(x, 212, name, 17, 700, "accent" if name == "Now" else "ink")
        d.text(x, 236, what, 15)
    d.write(f"memory-{theme}")


def words(theme):
    d = Drawing(
        1000,
        286,
        "What you say during a task is sorted in 0.11 seconds: correction, question, another task, or not for Hover.",
        theme,
    )
    d.box(1, 1, 998, 284, "panel", "line", 22)
    rows = [
        ("“No, the other window”", "A correction", "goes into the task under way"),
        ("“How much is delivery?”", "A question", "is answered beside it, the task goes on"),
        ("“Open my calendar instead”", "Another task", "takes its place"),
        ("“Do you want a coffee?”", "Not for Hover", "is left alone"),
    ]
    for i, (said, kind, then) in enumerate(rows):
        y = 26 + i * 61
        last = i == 3
        d.box(28, y, 284, 46, "card", "line", 23)
        d.text(170, y + 29, said, 16, 600, "ink", "middle")
        d.path(
            f"M322 {y + 23} H384",
            "faint" if last else "accent",
            2.5,
            not last,
            'stroke-dasharray="1 7"' if last else "",
        )
        d.box(396, y + 5, 146, 36, "line" if last else "tint", None, 18)
        d.text(469, y + 28, kind, 15, 700, "soft" if last else "accent", "middle")
        d.text(566, y + 29, then, 16, 500)
    d.write(f"words-{theme}")


for t in THEMES:
    for draw in (architecture, click, eye, memory, words):
        draw(t)

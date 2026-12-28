#!/usr/bin/env python3
"""Draw docs/images/release-banner-octopus.png, the header of every GitHub release.

uv run --with pillow scripts/release-banner.py
"""

import math
import random
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
FONTS = ROOT / "Resources" / "Fonts"
OUT = ROOT / "docs" / "images" / "release-banner-octopus.png"

COLS, ROWS = 200, 32
CELL_W, CELL_H = 8, 13
MARGIN = 28
INK, WHITE, IRIS = (10, 10, 10), (255, 255, 255), (178, 150, 224)
SOLID = "#@%&"
TEXTURE = ".:+x0XS"
WIDTH, HEIGHT = COLS * CELL_W, ROWS * CELL_H


def octopus(cx: int, top: int) -> Image.Image:
    """The octopus of the app's icon: a round head, two eyes, six arms."""
    mask = Image.new("L", (WIDTH, HEIGHT), 0)
    draw = ImageDraw.Draw(mask)
    for arm in range(6):
        side = (arm - 2.5) / 2.5
        for step in range(61):
            t = step / 60
            x = cx + side * (66 + 62 * t**1.4) + 7 * side * math.sin(t * 5)
            y = top + 160 + t * (108 - 24 * abs(side))
            r = 13 - 4 * t
            draw.ellipse((x - r, y - r, x + r, y + r), fill=255)
    draw.ellipse((cx - 100, top, cx + 100, top + 186), fill=255)
    for eye in (cx - 6 * CELL_W, cx + 2 * CELL_W):
        draw.rectangle((eye, 11 * CELL_H, eye + 4 * CELL_W - 1, 15 * CELL_H - 1), fill=0)
    return mask


def shapes() -> tuple[Image.Image, Image.Image, int]:
    """H's logo (disc and H, in its proportions) and the product name as a mask, the octopus, and where the rule goes."""
    mask = Image.new("L", (WIDTH, HEIGHT), 0)
    draw = ImageDraw.Draw(mask)
    middle, radius, left = HEIGHT // 2, 83, 120
    draw.ellipse((left, middle - radius, left + 2 * radius, middle + radius), fill=255)
    font = ImageFont.truetype(str(FONTS / "PlusJakartaSans.ttf"), 120)
    font.set_variation_by_axes([800])
    x = left + 2 * radius + 49
    draw.text((x, middle), "H", font=font, fill=255, anchor="lm")
    rule = round(x + font.getlength("H") + 48)
    pet = octopus((rule + 188) // CELL_W * CELL_W, 72)
    font = ImageFont.truetype(str(FONTS / "PlusJakartaSans.ttf"), 176)
    font.set_variation_by_axes([800])
    x = rule + 366
    for letter in "HOVER":
        draw.text((x, middle), letter, font=font, fill=255, anchor="lm")
        x += font.getlength(letter) + 14
    return mask, pet, rule // CELL_W


def main() -> None:
    rng = random.Random(4)
    mask, pet, rule = shapes()
    arms = pet.resize((COLS, ROWS), Image.Resampling.BOX).load()
    cells = mask.resize((COLS, ROWS), Image.Resampling.BOX).load()
    image = Image.new("RGB", (WIDTH + 2 * MARGIN, HEIGHT + 2 * MARGIN), INK)
    draw = ImageDraw.Draw(image)
    font = ImageFont.truetype(str(FONTS / "FiraCode.ttf"), 13)
    font.set_variation_by_axes([600])
    phase = [rng.uniform(0, math.tau) for _ in range(4)]

    def put(col: int, row: int, char: str, color: tuple[int, int, int], level: float) -> None:
        shade = tuple(round(i + (c - i) * level) for i, c in zip(INK, color, strict=True))
        draw.text((MARGIN + col * CELL_W, MARGIN + row * CELL_H), char, font=font, fill=shade)

    for row in range(ROWS):
        for col in range(COLS):
            cover = arms[col, row] / 255
            if cover > 0.4:
                put(col, row, rng.choice(SOLID), IRIS, min(1, 0.35 + 0.75 * cover))
                continue
            cover = cells[col, row] / 255
            if cover > 0.3:
                put(col, row, rng.choice(SOLID), WHITE, min(1, 0.35 + 0.75 * cover))
                continue
            if col == rule and abs(row - (ROWS - 1) / 2) < 8:
                put(col, row, "|", WHITE, 0.45)
                continue
            edge = min(row, ROWS - 1 - row, col / 2.4, (COLS - 1 - col) / 2.4)
            wave = math.sin(col * 0.11 + phase[0]) + math.sin(col * 0.047 + row * 0.6 + phase[1])
            wave += 0.6 * math.sin(row * 0.9 - col * 0.07 + phase[2])
            density = (wave + 2.6) / 5.2 - edge * 0.17 + rng.uniform(-0.12, 0.12)
            if density > 0.12:
                char = TEXTURE[min(len(TEXTURE) - 1, int(density * len(TEXTURE)))]
                put(col, row, char, WHITE, 0.12 + 0.36 * density)

    box = mask.point(lambda v: 255 if v > 200 else 0).getbbox()
    cursor = MARGIN + box[2] + 16
    base = MARGIN + HEIGHT // 2 + 62
    draw.rectangle((cursor, base - 24, cursor + 14, base), fill=IRIS)
    for x in (MARGIN // 2, image.width - MARGIN // 2):
        for y in (MARGIN // 2, image.height - MARGIN // 2):
            draw.line((x - 8, y, x + 8, y), fill=(130, 130, 130))
            draw.line((x, y - 8, x, y + 8), fill=(130, 130, 130))
    image.save(OUT, optimize=True)
    print(f"{OUT.relative_to(ROOT)} {image.width}x{image.height}, {OUT.stat().st_size // 1024} KB")


if __name__ == "__main__":
    main()

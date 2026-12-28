"""Resources/Linux/HoverSymbols.ttf: the few icons Hover draws, from Microsoft's Fluent UI System Icons (MIT), at the numbers that
Windows' own icon font has for them. Usage: python3 symbols.py FluentSystemIcons-Regular.ttf FluentSystemIcons-Regular.json OUT.ttf"""

import json
import sys

from fontTools import subset
from fontTools.ttLib import TTFont

ICONS = {
    0xE70D: "chevron_down",
    0xE711: "dismiss",
    0xE71A: "hand_left",
    0xE720: "mic",
    0xE73E: "checkmark",
    0xE753: "cloud",
    0xE7BA: "warning",
    0xE7F4: "desktop",
    0xE7F8: "laptop",
    0xE896: "arrow_download",
    0xE8A7: "open",
    0xE962: "cursor",
    0xEA18: "shield",
}
source, names, out = sys.argv[1:]
places = json.load(open(names))
font = TTFont(source)
cmap = font.getBestCmap()
wanted = {number: cmap[places[f"ic_fluent_{name}_20_regular"]] for number, name in ICONS.items()}
for table in font["cmap"].tables:
    table.cmap = dict(wanted) if table.isUnicode() else {}
options = subset.Options(notdef_outline=True, hinting=False, layout_features=[])
cut = subset.Subsetter(options)
cut.populate(unicodes=list(wanted))
cut.subset(font)
for record in font["name"].names:
    record.string = {
        1: "Hover Symbols",
        3: "Hover Symbols",
        4: "Hover Symbols",
        6: "HoverSymbols",
        16: "Hover Symbols",
    }.get(record.nameID, str(record))
font.save(out)

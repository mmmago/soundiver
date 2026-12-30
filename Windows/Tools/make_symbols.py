#!/usr/bin/env python3
"""Writes Kit/AppKit/SymbolTable.swift: the Lucide icon that stands for each of the macOS symbols that the app uses.

make_symbols.py <empty folder for the downloads>
"""
import concurrent.futures, os, re, sys, urllib.request, xml.etree.ElementTree as xml

VERSION = "1.96.0"
# How it's drawn: "" lines, "fill" filled as well, "cut" the first shape filled and the others cut out of it, "slash" with a bar across.
MAP = """
airplane plane fill|arrow.clockwise rotate-cw|arrow.counterclockwise rotate-ccw|arrow.left.arrow.right arrow-left-right|arrow.right.to.line arrow-right-to-line
arrow.up.forward.app square-arrow-out-up-right|bell.fill bell fill|bird.fill bird|books.vertical library|building.2.fill building-2|burst.fill bomb|captions.bubble captions|car.fill car
checkmark check|checkmark.circle.fill circle-check cut|chevron.down chevron-down|chevron.left chevron-left|chevron.right chevron-right|chevron.up chevron-up|chevron.up.chevron.down chevrons-up-down
circle circle|circle.fill circle fill|cloud.bolt.rain.fill cloud-lightning|cup.and.saucer.fill coffee|desktopcomputer monitor|doc.text file-text|door.left.hand.closed door-closed
drop.fill droplet fill|ellipsis ellipsis|ellipsis.circle circle-ellipsis|exclamationmark.triangle triangle-alert|exclamationmark.triangle.fill triangle-alert cut|externaldrive hard-drive
externaldrive.badge.questionmark hard-drive|externaldrive.badge.xmark hard-drive|figure.run person-running|fireworks galaxy|flame.fill flame|folder folder|fork.knife utensils|gamecontroller.fill gamepad-2
gearshape.2.fill cog|gearshape settings|hammer.fill hammer|hand.raised.fill hand|hifispeaker.2 speaker|house.fill house|keyboard keyboard|leaf.fill leaf|line.3.horizontal menu|link link|list.bullet list
lizard.fill turtle|magnifyingglass search|music.note music|paintbrush paintbrush|paperclip paperclip|pause.fill pause fill|pawprint.fill paw-print|person.3.fill users-round|person.fill user-round
pianokeys piano|pin pin|pin.fill pin fill|play.fill play fill|plus plus|minus minus|plus.square.on.square copy-plus|power power|questionmark.folder folder-x|rectangle.3.group layout-dashboard
sailboat.fill sailboat|scope crosshair|scribble.variable line-squiggle|shield.lefthalf.filled shield-half|shoeprints.fill footprints|sidebar.right panel-right|slider.horizontal.3 sliders-horizontal
slider.vertical.3 sliders-vertical|smallcircle.filled.circle circle-dot|sparkles sparkles|speaker.slash volume-x|speaker.wave.2 volume-2|square.and.arrow.down download|square.and.arrow.up upload
square.stack.3d.down.right.fill layers|stop.fill square fill|theatermasks.fill drama|tram.fill tram-front|trash trash-2|wand.and.sparkles wand-sparkles|waveform audio-lines|waveform.slash audio-lines slash
plus.magnifyingglass zoom-in|minus.magnifyingglass zoom-out|arrow.up.left.and.arrow.down.right maximize-2|text.magnifyingglass text-search|tag tag
waveform.path.ecg.magnifyingglass activity|waveform.badge.magnifyingglass audio-waveform|pencil pencil|cylinder.split.1x2 database|wind wind|wineglass.fill wine|wrench.and.screwdriver.fill wrench|xmark x|xmark.circle.fill circle-x cut
"""

def path(e):
    tag, g = e.tag.split("}")[-1], lambda k, d=0.0: float(e.get(k, d))
    if tag == "path": return e.get("d")
    if tag == "circle": x, y, a, b = g("cx"), g("cy"), g("r"), g("r")
    elif tag == "ellipse": x, y, a, b = g("cx"), g("cy"), g("rx"), g("ry")
    elif tag == "line": return f"M{g('x1'):g} {g('y1'):g}L{g('x2'):g} {g('y2'):g}"
    elif tag in ("polyline", "polygon"):
        n = re.findall(r"-?[\d.]+", e.get("points"))
        return "M" + "L".join(f"{n[i]} {n[i + 1]}" for i in range(0, len(n), 2)) + ("Z" if tag == "polygon" else "")
    elif tag == "rect":
        x, y, w, h = g("x"), g("y"), g("width"), g("height")
        r = g("rx", e.get("ry", 0))
        if not r: return f"M{x:g} {y:g}h{w:g}v{h:g}h{-w:g}z"
        return f"M{x + r:g} {y:g}h{w - 2 * r:g}a{r:g} {r:g} 0 0 1 {r:g} {r:g}v{h - 2 * r:g}a{r:g} {r:g} 0 0 1 {-r:g} {r:g}h{2 * r - w:g}a{r:g} {r:g} 0 0 1 {-r:g} {-r:g}v{2 * r - h:g}a{r:g} {r:g} 0 0 1 {r:g} {-r:g}z"
    else: raise SystemExit(f"{tag}?")
    return f"M{x - a:g} {y:g}a{a:g} {b:g} 0 1 0 {2 * a:g} 0a{a:g} {b:g} 0 1 0 {-2 * a:g} 0z"

def fetch(name):
    file = os.path.join(sys.argv[1], name + ".svg")
    if not os.path.exists(file):
        with urllib.request.urlopen(f"https://unpkg.com/lucide-static@{VERSION}/icons/{name}.svg", timeout=30) as answer: data = answer.read()
        with open(file, "wb") as out: out.write(data)
    return name, [path(e) for e in xml.parse(file).getroot()]

entries = [e.split() for e in MAP.replace("\n", "|").split("|") if e.strip()]
os.makedirs(sys.argv[1], exist_ok=True)
with concurrent.futures.ThreadPoolExecutor(8) as pool: icons = dict(pool.map(fetch, sorted({e[1] for e in entries})))
rows = [f'        "{e[0]}": Entry(.{ {"": "lines"}.get(e[2] if len(e) > 2 else "", e[2] if len(e) > 2 else "") }, {", ".join(chr(34) + p + chr(34) for p in icons[e[1]])}),' for e in entries]
out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../Kit/AppKit/SymbolTable.swift")
with open(out, "w") as f:
    f.write(f"""// Written by Tools/make_symbols.py. The icons are Lucide's {VERSION} (ISC license, see THIRD-PARTY-NOTICES.md).

extension Symbol {{
    static let table: [String: Entry] = [
""" + "\n".join(rows) + "\n    ]\n}\n")
print(len(rows), "symbols,", len(icons), "icons")

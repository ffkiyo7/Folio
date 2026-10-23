import math, sys, os
out = sys.argv[1]

def squircle(x0=100, size=824, n=5.0, steps=720):
    a = size / 2; cx = x0 + a; cy = x0 + a
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        x = cx + a * math.copysign(abs(c) ** (2 / n), c)
        y = cy + a * math.copysign(abs(s) ** (2 / n), s)
        pts.append(f"{x:.2f},{y:.2f}")
    return "M" + " L".join(pts) + " Z"

SQ = squircle()

def wrap(defs, body, bg):
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
<defs>
<clipPath id="clip"><path d="{SQ}"/></clipPath>
<filter id="iconShadow" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity="0.28"/></filter>
{defs}
</defs>
<g filter="url(#iconShadow)"><path d="{SQ}" fill="{bg}"/></g>
<g clip-path="url(#clip)">
{body}
<path d="{SQ}" fill="url(#gloss)"/>
</g>
<path d="{SQ}" fill="none" stroke="#000" stroke-opacity="0.10" stroke-width="2"/>
</svg>'''

gloss = '''<linearGradient id="gloss" x1="0" y1="0" x2="0" y2="1">
<stop offset="0" stop-color="#fff" stop-opacity="0.22"/><stop offset="0.45" stop-color="#fff" stop-opacity="0"/></linearGradient>'''

def rr(x, y, w, h, r, fill, extra=""):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" {extra}/>'

# A · 页面: the current mark, refined — a page with a folded corner on the accent tile.
def page_a(top='#7BE6A3', bottom='#16994A', heading='#22B055', shade='#0B5A2A'):
    defs = gloss + f'''
<linearGradient id="bgA" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{top}"/><stop offset="1" stop-color="{bottom}"/></linearGradient>
<linearGradient id="foldA" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#D9E1DC"/></linearGradient>
<linearGradient id="pageA" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#F3F6F4"/></linearGradient>
<filter id="pageShadow" x="-30%" y="-30%" width="160%" height="160%"><feDropShadow dx="0" dy="22" stdDeviation="26" flood-color="{shade}" flood-opacity="0.45"/></filter>
<filter id="foldShadow" x="-30%" y="-30%" width="160%" height="160%"><feDropShadow dx="-6" dy="8" stdDeviation="8" flood-color="#000" flood-opacity="0.18"/></filter>'''
    x0, y0, w, h, r, f = 318, 236, 416, 552, 34, 128
    x1, y1 = x0 + w, y0 + h
    page = (f"M{x0+r},{y0} H{x1-f} L{x1},{y0+f} V{y1-r} Q{x1},{y1} {x1-r},{y1} "
            f"H{x0+r} Q{x0},{y1} {x0},{y1-r} V{y0+r} Q{x0},{y0} {x0+r},{y0} Z")
    fold = f"M{x1-f},{y0} L{x1},{y0+f} H{x1-f+18} Q{x1-f},{y0+f} {x1-f},{y0+f-18} Z"
    body = f'<rect x="0" y="0" width="1024" height="1024" fill="url(#bgA)"/>'
    back = f"M{x0+r},{y0} H{x1-r} Q{x1},{y0} {x1},{y0+r} V{y1-r} Q{x1},{y1} {x1-r},{y1} H{x0+r} Q{x0},{y1} {x0},{y1-r} V{y0+r} Q{x0},{y0} {x0+r},{y0} Z"
    body += f'<g transform="rotate(-9 512 540) translate(-26 10)"><path d="{back}" fill="#FFFFFF" fill-opacity="0.55" filter="url(#pageShadow)"/></g>'
    body += f'<path d="{page}" fill="url(#pageA)" filter="url(#pageShadow)"/>'
    body += f'<path d="{fold}" fill="url(#foldA)" filter="url(#foldShadow)"/>'
    body += rr(374, 318, 196, 38, 19, heading)
    for i, wd in enumerate([300, 262, 300, 214, 280]):
        body += rr(374, 414 + i * 66, wd, 24, 12, "#1E2A24", 'fill-opacity="0.16"')
    return wrap(defs, body, bottom)

# B · 书页: an open book on ink blue, with the accent ribbon.
def page_b():
    defs = gloss + '''
<linearGradient id="bgB" x1="0" y1="0" x2="0.6" y2="1"><stop offset="0" stop-color="#3B4E78"/><stop offset="1" stop-color="#121A2C"/></linearGradient>
<linearGradient id="leftB" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#FFFDF8"/><stop offset="0.82" stop-color="#F4EFE4"/><stop offset="1" stop-color="#D8D0BF"/></linearGradient>
<linearGradient id="rightB" x1="1" y1="0" x2="0" y2="0"><stop offset="0" stop-color="#FFFDF8"/><stop offset="0.82" stop-color="#F4EFE4"/><stop offset="1" stop-color="#D8D0BF"/></linearGradient>
<linearGradient id="ribbonB" x1="0" y1="0" x2="1" y2="0"><stop offset="0" stop-color="#2FC060"/><stop offset="1" stop-color="#1C9A47"/></linearGradient>
<radialGradient id="glowB" cx="0.5" cy="0.42" r="0.55"><stop offset="0" stop-color="#6F8BC7" stop-opacity="0.45"/><stop offset="1" stop-color="#6F8BC7" stop-opacity="0"/></radialGradient>
<filter id="ribbonShadow" x="-50%" y="-10%" width="200%" height="120%"><feDropShadow dx="0" dy="6" stdDeviation="6" flood-color="#000" flood-opacity="0.35"/></filter>
<filter id="bookShadow" x="-30%" y="-30%" width="160%" height="160%"><feDropShadow dx="0" dy="26" stdDeviation="28" flood-color="#000" flood-opacity="0.55"/></filter>'''
    def leaf(side, dy=0, grow=0):
        s = -1 if side == "left" else 1
        top, bot, edge = 338 + dy, 712 + dy, 512 + s * (296 + grow)
        return (f"M512,{top} C{512+s*90},{top-34} {512+s*210},{top-38} {edge},{top-14} "
                f"L{edge},{bot-12} C{512+s*210},{bot-34} {512+s*90},{bot-30} 512,{bot} Z")
    body = '<rect x="0" y="0" width="1024" height="1024" fill="url(#bgB)"/><rect x="0" y="0" width="1024" height="1024" fill="url(#glowB)"/>'
    body += f'<g filter="url(#bookShadow)"><path d="{leaf("left", 22, 14)}" fill="#1C9A47"/><path d="{leaf("right", 22, 14)}" fill="#1C9A47"/></g>'
    body += f'<path d="{leaf("left", 10, 6)}" fill="#D9D1C0"/><path d="{leaf("right", 10, 6)}" fill="#D9D1C0"/>'
    body += f'<path d="{leaf("left")}" fill="url(#leftB)"/><path d="{leaf("right")}" fill="url(#rightB)"/>'
    for i, wd in enumerate([178, 160, 178, 120]):
        body += rr(278, 404 + i * 58, wd, 18, 9, "#3A3428", 'fill-opacity="0.22"')
    for i, wd in enumerate([150, 178, 168, 178]):
        body += rr(568 + (178 - wd), 404 + i * 58, wd, 18, 9, "#3A3428", 'fill-opacity="0.22"')
    body += '<path d="M490,326 H534 V808 L512,786 L490,808 Z" fill="url(#ribbonB)" filter="url(#ribbonShadow)"/>'
    return wrap(defs, body, "#121A2C")

# C · 高亮: a light page of text with one line marked, and the live dot.
def page_c():
    defs = gloss + '''
<linearGradient id="bgC" x1="0" y1="0" x2="0.4" y2="1"><stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#E6EAEE"/></linearGradient>
<radialGradient id="dotC" cx="0.35" cy="0.3" r="0.8"><stop offset="0" stop-color="#6EE597"/><stop offset="1" stop-color="#1FA851"/></radialGradient>'''
    body = '<rect x="0" y="0" width="1024" height="1024" fill="url(#bgC)"/>'
    body += rr(232, 286, 330, 60, 30, "#18212C")
    widths = [560, 500, 560, 360]
    for i, wd in enumerate(widths):
        y = 420 + i * 92
        if i == 1:
            body += f'<g transform="rotate(-1.4 492 {y+17})"><path d="M222,{y-18} L790,{y-24} Q800,{y-24} 798,{y-12} L792,{y+50} Q790,{y+60} 780,{y+60} L214,{y+56} Q204,{y+56} 206,{y+44} L212,{y-8} Q213,{y-18} 222,{y-18} Z" fill="#34C759" fill-opacity="0.36"/></g>'
            body += rr(232, y, wd, 36, 18, "#18212C", 'fill-opacity="0.72"')
        else:
            body += rr(232, y, wd, 36, 18, "#18212C", 'fill-opacity="0.22"')
    body += '<circle cx="770" cy="316" r="62" fill="#34C759" fill-opacity="0.18"/>'
    body += '<circle cx="770" cy="316" r="36" fill="url(#dotC)"/>'
    return wrap(defs, body, "#E6EAEE")

COLORS = {
    "green":    ("#7BE6A3", "#16994A", "#22B055", "#0B5A2A"),
    "blue":     ("#6CB8FF", "#0A62D6", "#1677EE", "#063C85"),
    "ink":      ("#5A6F9A", "#141D33", "#2E4677", "#050A16"),
    "purple":   ("#C9A0FF", "#7438CF", "#8A4DE0", "#3D1A73"),
    "pink":     ("#FF93A9", "#DE1F49", "#F2365E", "#7A0F26"),
    "orange":   ("#FFC56B", "#EE7300", "#F58A00", "#8A4200"),
    "teal":     ("#74E3DA", "#0B9083", "#12A296", "#04524B"),
    "graphite": ("#B0B5BF", "#4A4F58", "#5A606B", "#1E2126"),
}
if len(sys.argv) > 2 and sys.argv[2] == "colors":
    for key, c in COLORS.items():
        open(os.path.join(out, f"A-{key}.svg"), "w").write(page_a(*c))
    print("colors written"); sys.exit()
for name, fn in [("A", page_a), ("B", page_b), ("C", page_c)]:
    open(os.path.join(out, f"icon-{name}.svg"), "w").write(fn())
print("written")

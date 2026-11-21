#!/usr/bin/env python3
"""Generates dark-theme SVG mockups of the Longshore iOS app for the README.

Matches the 1.2.0 redesign: near-black canvas, hairline-bordered cards, teal
accent, ring gauges, status pills, and monospace ids.
"""
import os, math

W, H = 250, 520                     # phone outer
BZ = 7                              # bezel thickness
SW, SH = W - 2 * BZ, H - 2 * BZ     # screen inner

# ---- dark palette ----
BG      = "#0A0D10"
FRAME   = "#1C2228"
CARD    = "#141A20"
RAISED  = "#1A222A"
BORDER  = "#262E36"
INK     = "#EAF0F2"
SUB     = "#7E8A96"
ACCENT  = "#2DE0C9"
ACC_SOFT = "#11201E"
ONACC   = "#05201C"
INDIGO  = "#818CF8"
RUN     = "#34D399"
AMBER   = "#FBBF24"
SLATE   = "#647587"
ERR     = "#F87171"
CONSOLE = "#05080A"
TRACK   = "#20272E"
IDLE    = "#55616D"

SANS = "font-family='-apple-system,Helvetica,Arial,sans-serif'"
MONO = "font-family='ui-monospace,SFMono-Regular,Menlo,monospace'"


def esc(t):
    return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

def txt(x, y, s, fill, content, weight=400, font=SANS, anchor="start"):
    fw = f"font-weight='{weight}'" if weight != 400 else ""
    return (f"<text x='{x}' y='{y}' font-size='{s}' fill='{fill}' {fw} {font} "
            f"text-anchor='{anchor}'>{esc(content)}</text>")

def card(x, y, w, h, r=14, fill=CARD, stroke=BORDER, sw=1):
    return (f"<rect x='{x}' y='{y}' width='{w}' height='{h}' rx='{r}' fill='{fill}' "
            f"stroke='{stroke}' stroke-width='{sw}'/>")

def pill(x, y, text, bg, tc, fs=9, pad=7):
    w = len(text) * fs * 0.62 + pad * 2
    h = fs + 7
    return (f"<rect x='{x}' y='{y}' width='{w:.1f}' height='{h}' rx='{h/2}' fill='{bg}'/>"
            + txt(x + w / 2, y + h - 4, fs, tc, text, 600, anchor="middle")), w

def dot(cx, cy, c, r=4):
    return f"<circle cx='{cx}' cy='{cy}' r='{r}' fill='{c}'/>"


# ---- icon glyphs (center cx,cy) ----
def play(cx, cy, s, c):
    h = s / 2
    return f"<polygon points='{cx-h*0.7},{cy-h} {cx-h*0.7},{cy+h} {cx+h},{cy}' fill='{c}'/>"

def stop(cx, cy, s, c):
    h = s / 2
    return f"<rect x='{cx-h}' y='{cy-h}' width='{s}' height='{s}' rx='1.5' fill='{c}'/>"

def pause(cx, cy, s, c):
    h = s / 2; w = s * 0.28
    return (f"<rect x='{cx-h}' y='{cy-h}' width='{w}' height='{s}' rx='1' fill='{c}'/>"
            f"<rect x='{cx+h-w}' y='{cy-h}' width='{w}' height='{s}' rx='1' fill='{c}'/>")

def box(cx, cy, s, c, sw=1.6):
    h = s / 2
    return f"<rect x='{cx-h}' y='{cy-h}' width='{s}' height='{s}' rx='2.5' fill='none' stroke='{c}' stroke-width='{sw}'/>"

def disc(cx, cy, s, c, sw=1.6):
    r = s / 2
    return (f"<circle cx='{cx}' cy='{cy}' r='{r}' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<circle cx='{cx}' cy='{cy}' r='{r*0.28}' fill='{c}'/>")

def layers(cx, cy, s, c, sw=1.6):
    h = s / 2
    return (f"<polygon points='{cx},{cy-h} {cx+h},{cy-h*0.3} {cx},{cy+h*0.4} {cx-h},{cy-h*0.3}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linejoin='round'/>"
            f"<polyline points='{cx-h},{cy+h*0.15} {cx},{cy+h*0.85} {cx+h},{cy+h*0.15}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linejoin='round' stroke-linecap='round'/>")

def photo(cx, cy, s, c, sw=1.6):
    h = s / 2
    return (f"<rect x='{cx-h}' y='{cy-h}' width='{s}' height='{s}' rx='2.5' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<circle cx='{cx-h*0.4}' cy='{cy-h*0.4}' r='{s*0.09}' fill='{c}'/>"
            f"<polyline points='{cx-h},{cy+h*0.4} {cx-h*0.2},{cy-h*0.2} {cx+h*0.3},{cy+h*0.25} {cx+h},{cy-h*0.1}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linejoin='round'/>")

def server(cx, cy, s, c, sw=1.5):
    h = s / 2
    return (f"<rect x='{cx-h}' y='{cy-h}' width='{s}' height='{s*0.4}' rx='2' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<rect x='{cx-h}' y='{cy+h*0.18}' width='{s}' height='{s*0.4}' rx='2' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<circle cx='{cx-h*0.5}' cy='{cy-h*0.55}' r='{sw*0.8}' fill='{c}'/>"
            f"<circle cx='{cx-h*0.5}' cy='{cy+h*0.43}' r='{sw*0.8}' fill='{c}'/>")

def terminal(cx, cy, s, c, sw=1.6):
    h = s / 2
    return (f"<rect x='{cx-h}' y='{cy-h*0.8}' width='{s}' height='{s*0.8}' rx='2' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<polyline points='{cx-h*0.5},{cy-h*0.28} {cx-h*0.15},{cy} {cx-h*0.5},{cy+h*0.28}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>"
            f"<line x1='{cx+h*0.05}' y1='{cy+h*0.3}' x2='{cx+h*0.55}' y2='{cy+h*0.3}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>")

def filetext(cx, cy, s, c, sw=1.5):
    h = s / 2
    o = ""
    for dy in (-0.25, 0.1, 0.45):
        o += f"<line x1='{cx-h*0.5}' y1='{cy+h*dy}' x2='{cx+h*0.5}' y2='{cy+h*dy}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>"
    return f"<rect x='{cx-h*0.75}' y='{cy-h}' width='{s*0.75}' height='{s}' rx='2' fill='none' stroke='{c}' stroke-width='{sw}'/>" + o

def plug(cx, cy, s, c, sw=1.5):
    h = s / 2
    return (f"<line x1='{cx}' y1='{cy-h}' x2='{cx}' y2='{cy-h*0.3}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>"
            f"<rect x='{cx-h*0.6}' y='{cy-h*0.3}' width='{s*0.6}' height='{s*0.5}' rx='2' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<line x1='{cx}' y1='{cy+h*0.2}' x2='{cx}' y2='{cy+h}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>")

def plus(cx, cy, s, c, sw=2):
    h = s / 2
    return (f"<line x1='{cx-h}' y1='{cy}' x2='{cx+h}' y2='{cy}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>"
            f"<line x1='{cx}' y1='{cy-h}' x2='{cx}' y2='{cy+h}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>")

def updarrow(cx, cy, s, c, sw=2):
    h = s / 2
    return (f"<line x1='{cx}' y1='{cy+h}' x2='{cx}' y2='{cy-h}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>"
            f"<polyline points='{cx-h*0.6},{cy-h*0.1} {cx},{cy-h} {cx+h*0.6},{cy-h*0.1}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>")

def updarrow_circle(cx, cy, s, c, sw=1.6):
    r = s / 2
    return (f"<circle cx='{cx}' cy='{cy}' r='{r}' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            + updarrow(cx, cy, s * 0.52, c, sw))

def chevL(cx, cy, s, c, sw=2):
    h = s / 2
    return f"<polyline points='{cx+h*0.4},{cy-h} {cx-h*0.4},{cy} {cx+h*0.4},{cy+h}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>"

def chevR(cx, cy, s, c, sw=2):
    h = s / 2
    return f"<polyline points='{cx-h*0.4},{cy-h} {cx+h*0.4},{cy} {cx-h*0.4},{cy+h}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>"

def chevD(cx, cy, s, c, sw=1.6):
    h = s / 2
    return f"<polyline points='{cx-h},{cy-h*0.4} {cx},{cy+h*0.4} {cx+h},{cy-h*0.4}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>"

def check(cx, cy, s, c, sw=2):
    h = s / 2
    return f"<polyline points='{cx-h},{cy} {cx-h*0.2},{cy+h*0.7} {cx+h},{cy-h*0.6}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>"

def refresh(cx, cy, s, c, sw=1.8):
    r = s / 2
    return (f"<path d='M {cx+r} {cy} A {r} {r} 0 1 1 {cx} {cy-r}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>"
            f"<polyline points='{cx-r*0.5},{cy-r} {cx},{cy-r} {cx},{cy-r*0.45}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>")

def grid(cx, cy, s, c):
    h = s / 2; g = s * 0.42; out = ""
    for dx in (-1, 1):
        for dy in (-1, 1):
            out += f"<rect x='{cx+dx*h-(g if dx<0 else 0)}' y='{cy+dy*h-(g if dy<0 else 0)}' width='{g}' height='{g}' rx='1.5' fill='{c}'/>"
    return out

def dots(cx, cy, s, c):
    r = s * 0.12
    return "".join(dot(cx + dx, cy, c, r) for dx in (-s * 0.32, 0, s * 0.32))

def search(cx, cy, s, c, sw=1.6):
    r = s * 0.32
    return (f"<circle cx='{cx-s*0.1}' cy='{cy-s*0.1}' r='{r}' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<line x1='{cx+s*0.15}' y1='{cy+s*0.15}' x2='{cx+s*0.4}' y2='{cy+s*0.4}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>")

def arrowR(cx, cy, s, c, sw=1.4):
    h = s / 2
    return (f"<line x1='{cx-h}' y1='{cy}' x2='{cx+h}' y2='{cy}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>"
            f"<polyline points='{cx+h*0.4},{cy-h*0.5} {cx+h},{cy} {cx+h*0.4},{cy+h*0.5}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>")

def ret(cx, cy, s, c, sw=1.6):
    h = s / 2
    return (f"<polyline points='{cx+h},{cy-h} {cx+h},{cy} {cx-h},{cy}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>"
            f"<polyline points='{cx-h*0.3},{cy-h*0.5} {cx-h},{cy} {cx-h*0.3},{cy+h*0.5}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>")

def point3(cx, cy, s, c, sw=1.4):
    r = s * 0.13
    pts = [(cx, cy - s * 0.42), (cx - s * 0.42, cy + s * 0.3), (cx + s * 0.42, cy + s * 0.3)]
    out = ""
    for i in range(3):
        x1, y1 = pts[i]; x2, y2 = pts[(i + 1) % 3]
        out += f"<line x1='{x1}' y1='{y1}' x2='{x2}' y2='{y2}' stroke='{c}' stroke-width='{sw}' stroke-dasharray='1.6 1.6' stroke-linecap='round'/>"
    for (px, py) in pts:
        out += f"<circle cx='{px}' cy='{py}' r='{r}' fill='{c}'/>"
    return out

def env_chip(x, y, name, center=False):
    tw = len(name) * 6.3
    total = 16 + tw + 9
    sx = x - total / 2 if center else x
    out = f"<rect x='{sx-6}' y='{y-9}' width='{total+4}' height='20' rx='10' fill='{ACC_SOFT}' stroke='{ACCENT}' stroke-width='0.8' opacity='0.9'/>"
    out += dot(sx + 4, y, RUN, 3)
    out += txt(sx + 12, y + 4, 11, ACCENT, name, 600)
    out += chevD(sx + 14 + tw, y, 6, ACCENT)
    return out

def ring(cx, cy, r, frac, color, sw=7):
    circ = 2 * math.pi * r
    off = circ * (1 - frac)
    return (f"<circle cx='{cx}' cy='{cy}' r='{r}' fill='none' stroke='{TRACK}' stroke-width='{sw}'/>"
            f"<circle cx='{cx}' cy='{cy}' r='{r}' fill='none' stroke='{color}' stroke-width='{sw}' "
            f"stroke-linecap='round' stroke-dasharray='{circ:.1f}' stroke-dashoffset='{off:.1f}' "
            f"transform='rotate(-90 {cx} {cy})'/>")

def bar(x, y, w, frac, color, h=6):
    return (f"<rect x='{x}' y='{y}' width='{w}' height='{h}' rx='{h/2}' fill='{TRACK}'/>"
            f"<rect x='{x}' y='{y}' width='{max(4,w*frac):.1f}' height='{h}' rx='{h/2}' fill='{color}'/>")


def statusbar():
    c = "#E6ECEF"
    return (f"<text x='14' y='20' font-size='11' font-weight='600' fill='{c}' {SANS}>9:41</text>"
            f"<g transform='translate({SW-44},10)'>"
            f"<path d='M0 8 a6 6 0 0 1 12 0' fill='none' stroke='{c}' stroke-width='1.4'/>"
            f"<circle cx='6' cy='9' r='1.3' fill='{c}'/>"
            f"<rect x='20' y='3' width='17' height='9' rx='2' fill='none' stroke='{c}' stroke-width='1.2'/>"
            f"<rect x='22' y='5' width='11' height='5' rx='1' fill='{c}'/>"
            f"<rect x='37.5' y='5.5' width='1.6' height='4' rx='0.8' fill='{c}'/></g>")

def tabbar(active):
    items = [("grid", grid, "Overview"), ("box", box, "Containers"), ("layers", layers, "Stacks"),
             ("photo", photo, "Images"), ("dots", dots, "More")]
    y = SH - 24
    out = (f"<rect x='0' y='{SH-46}' width='{SW}' height='46' fill='{BG}'/>"
           f"<line x1='0' y1='{SH-46}' x2='{SW}' y2='{SH-46}' stroke='{BORDER}' stroke-width='1'/>")
    step = SW / 5
    for i, (name, fn, lbl) in enumerate(items):
        cx = step * i + step / 2
        col = ACCENT if i == active else IDLE
        out += fn(cx, y - 2, 17, col)
        if i == active:
            out += txt(cx, y + 13, 8, ACCENT, lbl, 600, anchor="middle")
    return out

def phone(inner, screen_bg=BG, active_tab=None):
    tabs = tabbar(active_tab) if active_tab is not None else ""
    cid = f"clip{abs(hash(inner)) % 100000}"
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" role="img">
<defs><clipPath id="{cid}"><rect x="0" y="0" width="{SW}" height="{SH}" rx="27"/></clipPath></defs>
<rect x="0" y="0" width="{W}" height="{H}" rx="34" fill="{FRAME}"/>
<rect x="1.5" y="1.5" width="{W-3}" height="{H-3}" rx="32.5" fill="none" stroke="#2C343C" stroke-width="1"/>
<g transform="translate({BZ},{BZ})">
<g clip-path="url(#{cid})">
<rect x="0" y="0" width="{SW}" height="{SH}" fill="{screen_bg}"/>
{statusbar()}
{inner}
{tabs}
</g></g></svg>'''


# ============================ SCREENS ============================

def s_dashboard():
    g = env_chip(14, 30, "Local")
    g += server(SW - 20, 30, 13, SUB)
    g += txt(14, 52, 20, INK, "homeserv", 700)
    g += txt(14, 66, 10, SUB, "Local · 12 containers")
    # usage card with rings
    g += card(12, 76, SW - 24, 94)
    for cx, frac, col, val, lab in [(72, 0.18, ACCENT, "18%", "CPU"), (164, 0.39, INDIGO, "39%", "Memory")]:
        g += ring(cx, 123, 26, frac, col)
        g += txt(cx, 121, 17, INK, val, 600, anchor="middle")
        g += txt(cx, 134, 8, SUB, lab.upper(), 600, anchor="middle")
    # metric tiles
    tiles = [("9", "Running", play, RUN), ("3", "Stopped", stop, SLATE),
             ("24", "Images", disc, INDIGO), ("6", "Stacks", layers, ACCENT)]
    tw = (SW - 24 - 3 * 7) / 4
    for i, (val, lab, fn, col) in enumerate(tiles):
        x = 12 + i * (tw + 7)
        g += card(x, 178, tw, 54)
        g += fn(x + 11, 193, 11, col)
        g += txt(x + 8, 216, 17, INK, val, 600)
        g += txt(x + 8, 227, 8.5, SUB, lab)
    # recent
    g += txt(16, 252, 9, SUB, "RECENT", 600)
    g += card(12, 258, SW - 24, 104)
    rows = [("ocis", "owncloud/ocis:latest", RUN, "update"),
            ("traefik", "traefik:v3.1", RUN, "2%"),
            ("grafana", "grafana/grafana", AMBER, "Paused")]
    for i, (name, img, dc, tag) in enumerate(rows):
        ry = 258 + i * 34
        if i:
            g += f"<line x1='26' y1='{ry}' x2='{SW-14}' y2='{ry}' stroke='{BORDER}' stroke-width='0.8'/>"
        g += dot(26, ry + 17, dc)
        g += txt(38, ry + 15, 12, INK, name, 600)
        g += txt(38, ry + 26, 9, SUB, img, font=MONO)
        if tag == "update":
            p, w = pill(SW - 14 - 46, ry + 8, "UPDATE", ACCENT, ONACC)
            g += p
        else:
            g += txt(SW - 16, ry + 19, 9.5, SUB, tag, anchor="end", font=MONO)
    return phone(g, active_tab=0)


def s_containers():
    g = env_chip(SW / 2, 30, "Local", center=True)
    g += txt(14, 52, 20, INK, "Containers", 700)
    g += plus(SW - 20, 48, 15, ACCENT)
    g += card(12, 62, SW - 24, 28, r=10, fill="#10151A")
    g += search(26, 76, 12, SUB) + txt(38, 80, 11, SUB, "Search containers")
    # update-all banner
    g += card(12, 98, SW - 24, 44, r=13, fill=ACC_SOFT, stroke=ACCENT, sw=0.9)
    g += updarrow_circle(26, 120, 15, ACCENT)
    g += txt(40, 117, 10.5, INK, "2 updates available", 600)
    g += txt(40, 129, 8.5, SUB, "Pull latest images")
    b, w = pill(SW - 14 - 58, 110, "Update all", ACCENT, ONACC, fs=10, pad=9)
    g += b
    # rows
    data = [("ocis", "owncloud/ocis:latest", RUN, "update"),
            ("minio", "minio/minio:latest", RUN, "update"),
            ("traefik", "traefik:v3.1", RUN, "2%"),
            ("grafana", "grafana/grafana:latest", AMBER, "Paused"),
            ("old-backup-job", "alpine:3.20", SLATE, "Exited")]
    y = 150
    for name, img, dc, tag in data:
        g += card(12, y, SW - 24, 42)
        g += dot(26, y + 21, dc)
        g += txt(38, y + 18, 12, INK, name, 600)
        g += txt(38, y + 30, 9, SUB, img, font=MONO)
        if tag == "update":
            p, w = pill(SW - 14 - 46, y + 10, "UPDATE", ACCENT, ONACC)
            g += p
        else:
            g += txt(SW - 16, y + 25, 9.5, SUB, tag, anchor="end")
        y += 48
    # FAB
    g += f"<rect x='{SW-62}' y='{SH-108}' width='46' height='46' rx='15' fill='{ACCENT}'/>"
    g += plus(SW - 39, SH - 85, 20, ONACC, sw=2.4)
    return phone(g, active_tab=1)


def s_environments():
    g = txt(14, 46, 20, INK, "Environments", 700)
    g += txt(14, 61, 10, SUB, "Docker hosts on this Dockhand instance")
    hosts = [("Local", "homeserv", ACCENT, True, "Online", RUN, "9 running · 12 total"),
             ("NAS · Hawser", "nas.local", INDIGO, False, "Online", RUN, "4 running · 7 total"),
             ("Pi · Hawser", "pi.local", SLATE, False, "Offline", SLATE, None)]
    y = 76
    for name, host, iconc, sel, state, sdc, stats in hosts:
        h = 78 if stats else 62
        g += card(12, y, SW - 24, h, fill=(ACC_SOFT if sel else CARD),
                  stroke=(ACCENT if sel else BORDER), sw=(1.1 if sel else 1))
        g += f"<rect x='24' y='{y+13}' width='34' height='34' rx='10' fill='{RAISED}'/>"
        g += server(41, y + 30, 17, iconc)
        g += txt(68, y + 27, 13, INK, name, 700)
        g += txt(68, y + 40, 9.5, SUB, host, font=MONO)
        if sel:
            g += f"<circle cx='{SW-30}' cy='{y+30}' r='10' fill='{ACCENT}'/>" + check(SW - 30, y + 30, 10, ONACC)
        else:
            g += chevR(SW - 28, y + 30, 11, SUB)
        g += f"<line x1='24' y1='{y+h-24}' x2='{SW-14}' y2='{y+h-24}' stroke='{BORDER}' stroke-width='0.8'/>"
        g += dot(28, y + h - 14, sdc, 3.5) + txt(38, y + h - 10.5, 9.5, SUB, state)
        if stats:
            g += txt(92, y + h - 10.5, 9.5, SUB, stats)
        y += h + 10
    return phone(g, active_tab=4)


def s_detail():
    g = chevL(20, 40, 13, ACCENT) + txt(34, 44, 15, INK, "ocis", 700)
    p, w = pill(SW - 14 - 62, 34, "Running", RUN, "#06160F", fs=9)
    g += f"<rect x='{SW-14-62}' y='34' width='{w:.1f}' height='16' rx='8' fill='#0F2A1E' stroke='#1E5B3E' stroke-width='0.8'/>"
    g += dot(SW - 14 - 62 + 9, 42, RUN, 3) + txt(SW - 14 - 62 + 16, 45, 9, RUN, "Running", 600)
    g += txt(34, 58, 9.5, SUB, "owncloud/ocis:latest · up 3 days", font=MONO)
    # update button
    g += f"<rect x='12' y='70' width='{SW-24}' height='36' rx='12' fill='{ACCENT}'/>"
    g += updarrow_circle(SW / 2 - 52, 88, 15, ONACC)
    g += txt(SW / 2 + 6, 92, 12.5, ONACC, "Update container", 700, anchor="middle")
    # stats
    g += card(12, 116, SW - 24, 76)
    g += txt(24, 134, 9, SUB, "CPU", 600) + txt(SW - 24, 134, 11, INK, "4%", 600, anchor="end")
    g += bar(24, 140, SW - 48, 0.08, ACCENT)
    g += txt(24, 162, 9, SUB, "MEMORY", 600) + txt(SW - 24, 162, 9.5, SUB, "312 MB / 2 GB", anchor="end")
    g += bar(24, 168, SW - 48, 0.16, INDIGO)
    # action grid
    g += txt(16, 210, 9, SUB, "ACTIONS", 600)
    acts = [(refresh, "Restart"), (stop, "Stop"), (pause, "Pause"), (terminal, "Shell"), (filetext, "Logs")]
    aw = (SW - 24 - 4 * 6) / 5
    for i, (fn, lab) in enumerate(acts):
        x = 12 + i * (aw + 6)
        g += card(x, 218, aw, 48, r=12, fill=RAISED)
        g += fn(x + aw / 2, 237, 13, ACCENT)
        g += txt(x + aw / 2, 259, 7.5, ACCENT, lab, anchor="middle")
    # ports
    g += txt(16, 286, 9, SUB, "PORTS", 600)
    g += card(12, 292, SW - 24, 34)
    g += plug(26, 309, 13, SUB)
    g += txt(40, 313, 11, INK, "9200", font=MONO) + arrowR(72, 310, 12, SUB)
    g += txt(86, 313, 11, INK, "9200", font=MONO) + txt(SW - 18, 313, 9, SUB, "tcp", anchor="end", font=MONO)
    return phone(g, active_tab=1)


def s_logs():
    g = chevL(20, 40, 13, ACCENT) + txt(34, 44, 16, INK, "Logs", 700)
    g += txt(34, 56, 9, SUB, "ocis", font=MONO)
    g += f"<rect x='{SW-14-42}' y='34' width='42' height='16' rx='8' fill='#0F2A1E' stroke='#1E5B3E' stroke-width='0.8'/>"
    g += dot(SW - 14 - 42 + 9, 42, RUN, 3) + txt(SW - 14 - 42 + 15, 45, 8.5, RUN, "LIVE", 600)
    chips = [("All", True), ("Info", False), ("Warn", False), ("Error", False)]
    cx = 12
    for lab, on in chips:
        w = len(lab) * 6 + 16
        g += f"<rect x='{cx}' y='64' width='{w}' height='18' rx='9' fill='{RAISED if on else BG}' stroke='{BORDER}' stroke-width='0.8'/>"
        g += txt(cx + w / 2, 76, 9, INK if on else SUB, lab, 600, anchor="middle")
        cx += w + 6
    g += card(12, 90, SW - 24, SH - 90 - 56, r=12, fill=CONSOLE)
    lines = [("[info] server listening on :9200", RUN),
             ("[info] connected to nats cluster", RUN),
             ("[debug] GET /graph 200 1ms", SUB),
             ("[warn] token cache miss user:42", AMBER),
             ("[info] reconcile done in 312ms", RUN),
             ("[error] upstream timeout, retry 1/3", ERR),
             ("[info] GET /status 200 8ms", RUN),
             ("[debug] heartbeat ok", SUB),
             ("[info] flushed 14 metrics", RUN),
             ("[warn] slow query 240ms", AMBER),
             ("[info] session refreshed", RUN),
             ("[debug] conn reused :5264", SUB),
             ("[info] GET /health 200 1ms", RUN)]
    ly = 104
    for t, c in lines:
        g += txt(22, ly, 8, c, t, font=MONO)
        ly += 15.5
    return phone(g, active_tab=1)


def s_terminal():
    g = chevL(20, 40, 13, ACCENT) + txt(34, 44, 16, INK, "Terminal", 700)
    g += txt(34, 56, 9, SUB, "ocis · /bin/sh", font=MONO)
    g += terminal(SW - 20, 42, 15, ACCENT)
    g += card(12, 66, SW - 24, SH - 66 - 56 - 44, r=12, fill=CONSOLE)
    lines = [("Connected — /bin/sh", SUB),
             ("$ whoami", ACCENT), ("root", "#D4DDE2"),
             ("$ cat /etc/os-release", ACCENT), ('PRETTY_NAME="Debian 12"', "#D4DDE2"),
             ("$ ps", ACCENT), ("PID USER TIME COMMAND", "#D4DDE2"),
             ("  1 root 0:04 /entrypoint", "#D4DDE2"), (" 23 root 0:11 ocis server", "#D4DDE2"),
             ("$ ", ACCENT)]
    ly = 82
    for t, c in lines:
        g += txt(22, ly, 8.5, c, t, font=MONO)
        ly += 16
    g += f"<rect x='{22}' y='{ly-9}' width='5' height='10' fill='{ACCENT}'/>"
    # input bar
    iy = SH - 56 - 40
    g += card(12, iy, SW - 24, 32, r=11)
    g += txt(24, iy + 21, 13, RUN, "$", font=MONO)
    g += txt(36, iy + 21, 11, SUB, "command", font=MONO)
    g += ret(SW - 24, iy + 16, 13, ACCENT)
    return phone(g, active_tab=1)


def s_new():
    g = txt(SW / 2, 44, 13, INK, "New Container", 700, anchor="middle")
    g += txt(14, 44, 11, SUB, "Cancel")
    g += txt(SW - 14, 44, 11, ACCENT, "Create", 600, anchor="end")
    g += txt(20, 66, 8.5, SUB, "CONTAINER", 600)
    g += card(12, 72, SW - 24, 78)
    g += txt(24, 92, 11, INK, "nginx:latest", font=MONO)
    g += f"<line x1='12' y1='98' x2='{SW-12}' y2='98' stroke='{BORDER}' stroke-width='0.8'/>"
    g += txt(24, 116, 11, SUB, "Name (optional)")
    g += f"<line x1='12' y1='122' x2='{SW-12}' y2='122' stroke='{BORDER}' stroke-width='0.8'/>"
    g += txt(24, 140, 11, INK, "Restart policy") + txt(SW - 30, 140, 11, SUB, "Unless stopped", anchor="end") + chevD(SW - 22, 136, 7, SUB)
    g += txt(20, 170, 8.5, SUB, "PORT MAPPINGS", 600)
    g += card(12, 176, SW - 24, 58)
    g += txt(24, 196, 11, INK, "8080", font=MONO) + arrowR(60, 193, 12, SUB) + txt(74, 196, 11, INK, "80", font=MONO) + txt(SW - 24, 196, 10, SUB, "tcp", anchor="end", font=MONO)
    g += f"<line x1='12' y1='204' x2='{SW-12}' y2='204' stroke='{BORDER}' stroke-width='0.8'/>"
    g += plus(26, 220, 9, ACCENT) + txt(38, 224, 11, ACCENT, "Add port")
    g += txt(20, 254, 8.5, SUB, "ENVIRONMENT", 600)
    g += card(12, 260, SW - 24, 58)
    g += txt(24, 280, 11, INK, "TZ", font=MONO) + txt(46, 280, 11, SUB, "=") + txt(56, 280, 11, INK, "Europe/Berlin", font=MONO)
    g += f"<line x1='12' y1='288' x2='{SW-12}' y2='288' stroke='{BORDER}' stroke-width='0.8'/>"
    g += plus(26, 304, 9, ACCENT) + txt(38, 308, 11, ACCENT, "Add variable")
    return phone(g)


# ---- widgets ----
def widgets_svg():
    pw, ph = 540, 210
    s = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {pw} {ph}" width="{pw}" height="{ph}" role="img">'
    # small
    s += f"<rect x='8' y='34' width='150' height='150' rx='26' fill='{CARD}' stroke='{BORDER}' stroke-width='1'/>"
    s += box(28, 58, 13, ACCENT) + txt(40, 62, 13, INK, "homeserv", 600)
    s += txt(26, 134, 44, RUN, "9", 700)
    s += txt(28, 152, 11, SUB, "running")
    s += stop(30, 166, 9, SLATE) + txt(40, 169, 11, SUB, "3") + disc(72, 166, 11, INDIGO) + txt(84, 169, 11, SUB, "24")
    s += txt(83, 200, 11, SUB, "Home · small", anchor="middle")
    # medium
    mx = 178
    s += f"<rect x='{mx}' y='34' width='320' height='150' rx='26' fill='{CARD}' stroke='{BORDER}' stroke-width='1'/>"
    s += box(mx + 20, 58, 13, ACCENT) + txt(mx + 32, 62, 13, INK, "homeserv", 600)
    s += txt(mx + 18, 136, 40, RUN, "9", 700)
    s += txt(mx + 20, 154, 11, SUB, "of 12 running")
    items = [("ocis", RUN), ("traefik", RUN), ("postgres", RUN), ("grafana", SLATE)]
    for i, (n, c) in enumerate(items):
        iy = 66 + i * 26
        s += dot(mx + 172, iy, c, 3.5) + txt(mx + 186, iy + 4, 12, INK, n)
    s += txt(mx + 160, 200, 11, SUB, "Home · medium", anchor="middle")
    s += "</svg>"
    return s

def control_svg():
    pw, ph = 170, 210
    s = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {pw} {ph}" width="{pw}" height="{ph}" role="img">'
    s += f"<rect x='10' y='34' width='150' height='150' rx='26' fill='#1A1F25' stroke='{BORDER}' stroke-width='1'/>"
    s += f"<circle cx='85' cy='94' r='27' fill='{ACCENT}'/>"
    s += box(85, 94, 23, ONACC, sw=2.2)
    s += txt(85, 152, 13, INK, "9 running", 600, anchor="middle")
    s += txt(85, 200, 11, SUB, "Control Center", anchor="middle")
    s += "</svg>"
    return s


out = {
    "dashboard.svg": s_dashboard(),
    "containers.svg": s_containers(),
    "environments.svg": s_environments(),
    "detail.svg": s_detail(),
    "terminal.svg": s_terminal(),
    "new-container.svg": s_new(),
    "logs.svg": s_logs(),
    "widgets.svg": widgets_svg(),
    "control-center.svg": control_svg(),
}
here = os.path.dirname(os.path.abspath(__file__))
for name, svg in out.items():
    with open(os.path.join(here, name), "w") as f:
        f.write(svg)
    print(f"wrote {name} ({len(svg)} bytes)")

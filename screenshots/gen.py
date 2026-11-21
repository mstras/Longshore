#!/usr/bin/env python3
"""Generates SVG mockups of the Dockhand iOS app screens for the README."""
import os

W, H = 250, 520          # phone outer
BZ = 7                   # bezel thickness
SW, SH = W - 2 * BZ, H - 2 * BZ   # screen inner

TEAL = "#14B8A6"
TEAL_D = "#0F6E56"
GREEN = "#34C759"
AMBER = "#FF9F0A"
GRAY = "#9a9a9e"
PURPLE = "#7F77DD"
ORANGE = "#F2994A"
INK = "#1c1c1e"
SUB = "#8a8a8e"
GROUP_BG = "#F2F2F7"
CARD = "#ffffff"

SANS = "font-family='-apple-system,Helvetica,Arial,sans-serif'"
MONO = "font-family='ui-monospace,SFMono-Regular,Menlo,monospace'"


# ---- tiny icon helpers (return svg fragment, drawn around center cx,cy) ----
def play(cx, cy, s, c):
    h = s / 2
    return f"<polygon points='{cx-h*0.7},{cy-h} {cx-h*0.7},{cy+h} {cx+h},{cy}' fill='{c}'/>"

def stop(cx, cy, s, c):
    h = s / 2
    return f"<rect x='{cx-h}' y='{cy-h}' width='{s}' height='{s}' rx='1.5' fill='{c}'/>"

def pause(cx, cy, s, c):
    h = s / 2
    w = s * 0.28
    return (f"<rect x='{cx-h}' y='{cy-h}' width='{w}' height='{s}' rx='1' fill='{c}'/>"
            f"<rect x='{cx+h-w}' y='{cy-h}' width='{w}' height='{s}' rx='1' fill='{c}'/>")

def box(cx, cy, s, c, sw=1.6):
    h = s / 2
    return f"<rect x='{cx-h}' y='{cy-h}' width='{s}' height='{s}' rx='2.5' fill='none' stroke='{c}' stroke-width='{sw}'/>"

def disc(cx, cy, s, c, sw=1.6):
    r = s / 2
    return (f"<circle cx='{cx}' cy='{cy}' r='{r}' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<circle cx='{cx}' cy='{cy}' r='{r*0.28}' fill='{c}'/>")

def cpu(cx, cy, s, c, sw=1.6):
    h = s / 2
    legs = ""
    for d in (-0.33, 0.33):
        legs += (f"<line x1='{cx+d*s}' y1='{cy-h}' x2='{cx+d*s}' y2='{cy-h-2}' stroke='{c}' stroke-width='{sw}'/>"
                 f"<line x1='{cx+d*s}' y1='{cy+h}' x2='{cx+d*s}' y2='{cy+h+2}' stroke='{c}' stroke-width='{sw}'/>"
                 f"<line x1='{cx-h}' y1='{cy+d*s}' x2='{cx-h-2}' y2='{cy+d*s}' stroke='{c}' stroke-width='{sw}'/>"
                 f"<line x1='{cx+h}' y1='{cy+d*s}' x2='{cx+h+2}' y2='{cy+d*s}' stroke='{c}' stroke-width='{sw}'/>")
    return (f"<rect x='{cx-h}' y='{cy-h}' width='{s}' height='{s}' rx='2' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<rect x='{cx-h*0.45}' y='{cy-h*0.45}' width='{s*0.45}' height='{s*0.45}' rx='1' fill='{c}'/>{legs}")

def terminal(cx, cy, s, c, sw=1.6):
    h = s / 2
    return (f"<rect x='{cx-h}' y='{cy-h*0.8}' width='{s}' height='{s*0.8}' rx='2' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<polyline points='{cx-h*0.5},{cy-h*0.28} {cx-h*0.15},{cy} {cx-h*0.5},{cy+h*0.28}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>"
            f"<line x1='{cx+h*0.05}' y1='{cy+h*0.3}' x2='{cx+h*0.55}' y2='{cy+h*0.3}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>")

def plus(cx, cy, s, c, sw=2):
    h = s / 2
    return (f"<line x1='{cx-h}' y1='{cy}' x2='{cx+h}' y2='{cy}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>"
            f"<line x1='{cx}' y1='{cy-h}' x2='{cx}' y2='{cy+h}' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>")

def chevL(cx, cy, s, c, sw=2):
    h = s / 2
    return f"<polyline points='{cx+h*0.4},{cy-h} {cx-h*0.4},{cy} {cx+h*0.4},{cy+h}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>"

def chevD(cx, cy, s, c, sw=1.6):
    h = s / 2
    return f"<polyline points='{cx-h},{cy-h*0.4} {cx},{cy+h*0.4} {cx+h},{cy-h*0.4}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>"

def refresh(cx, cy, s, c, sw=1.8):
    r = s / 2
    return (f"<path d='M {cx+r} {cy} A {r} {r} 0 1 1 {cx} {cy-r}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round'/>"
            f"<polyline points='{cx-r*0.5},{cy-r} {cx},{cy-r} {cx},{cy-r*0.45}' fill='none' stroke='{c}' stroke-width='{sw}' stroke-linecap='round' stroke-linejoin='round'/>")

def grid(cx, cy, s, c):
    h = s / 2
    g = s * 0.42
    out = ""
    for dx in (-1, 1):
        for dy in (-1, 1):
            out += f"<rect x='{cx+dx*h - (g if dx<0 else 0)}' y='{cy+dy*h-(g if dy<0 else 0)}' width='{g}' height='{g}' rx='1.5' fill='{c}'/>"
    return out

def stack(cx, cy, s, c, sw=1.6):
    h = s / 2
    out = ""
    for i, dy in enumerate((-h*0.6, 0, h*0.6)):
        op = 1 if i == 0 else 0.55
        out += f"<rect x='{cx-h}' y='{cy+dy-2}' width='{s}' height='4' rx='1.5' fill='{c}' opacity='{op}'/>"
    return out

def dots(cx, cy, s, c):
    r = s * 0.12
    return "".join(f"<circle cx='{cx+dx}' cy='{cy}' r='{r}' fill='{c}'/>" for dx in (-s*0.32, 0, s*0.32))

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
    """Three dots joined by a dotted triangle — the environment/host switcher glyph."""
    r = s * 0.13
    pts = [(cx, cy - s * 0.42), (cx - s * 0.42, cy + s * 0.3), (cx + s * 0.42, cy + s * 0.3)]
    out = ""
    for i in range(3):
        x1, y1 = pts[i]; x2, y2 = pts[(i + 1) % 3]
        out += f"<line x1='{x1}' y1='{y1}' x2='{x2}' y2='{y2}' stroke='{c}' stroke-width='{sw}' stroke-dasharray='1.6 1.6' stroke-linecap='round'/>"
    for (px, py) in pts:
        out += f"<circle cx='{px}' cy='{py}' r='{r}' fill='{c}'/>"
    return out

def rack(cx, cy, s, c, sw=1.5):
    h = s / 2
    return (f"<rect x='{cx-h}' y='{cy-h}' width='{s}' height='{s*0.4}' rx='1.5' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<rect x='{cx-h}' y='{cy+h*0.18}' width='{s}' height='{s*0.4}' rx='1.5' fill='none' stroke='{c}' stroke-width='{sw}'/>"
            f"<circle cx='{cx-h*0.5}' cy='{cy-h*0.55}' r='{sw*0.75}' fill='{c}'/>"
            f"<circle cx='{cx-h*0.5}' cy='{cy+h*0.43}' r='{sw*0.75}' fill='{c}'/>")

def env_chip(x, y, name, c=TEAL, center=False):
    """Toolbar environment switcher: host glyph + name + chevron."""
    tw = len(name) * 6.3
    total = 16 + tw + 9
    sx = x - total / 2 if center else x
    out = point3(sx + 7, y, 12, c)
    out += txt(sx + 16, y + 4, 12, c, name, 500)
    out += chevD(sx + 16 + tw + 5, y, 6, c)
    return out


def statusbar(dark=False):
    c = "#ffffff" if dark else INK
    return (f"<text x='14' y='20' font-size='11' font-weight='600' fill='{c}' {SANS}>9:41</text>"
            f"<g transform='translate({SW-44},10)'>"
            f"<path d='M0 8 a6 6 0 0 1 12 0' fill='none' stroke='{c}' stroke-width='1.4'/>"
            f"<circle cx='6' cy='9' r='1.3' fill='{c}'/>"
            f"<rect x='20' y='3' width='17' height='9' rx='2' fill='none' stroke='{c}' stroke-width='1.2'/>"
            f"<rect x='22' y='5' width='11' height='5' rx='1' fill='{c}'/>"
            f"<rect x='37.5' y='5.5' width='1.6' height='4' rx='0.8' fill='{c}'/></g>")


def tabbar(active):
    items = [("grid", grid), ("box", box), ("stack", stack), ("disc", disc), ("dots", dots)]
    y = SH - 22
    out = f"<rect x='0' y='{SH-44}' width='{SW}' height='44' fill='#fafafa'/><line x1='0' y1='{SH-44}' x2='{SW}' y2='{SH-44}' stroke='#d8d8dc' stroke-width='0.5'/>"
    step = SW / 5
    for i, (name, fn) in enumerate(items):
        cx = step * i + step / 2
        col = TEAL if i == active else "#b6b6ba"
        out += fn(cx, y, 17, col)
    return out


def phone(inner, screen_bg=GROUP_BG, dark=False, active_tab=None):
    tabs = tabbar(active_tab) if active_tab is not None else ""
    return f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" role="img">
<defs><clipPath id="screen"><rect x="0" y="0" width="{SW}" height="{SH}" rx="27"/></clipPath></defs>
<rect x="0" y="0" width="{W}" height="{H}" rx="34" fill="{INK}"/>
<g transform="translate({BZ},{BZ})">
<g clip-path="url(#screen)">
<rect x="0" y="0" width="{SW}" height="{SH}" fill="{screen_bg}"/>
{statusbar(dark)}
{inner}
{tabs}
</g></g></svg>'''


def card(x, y, w, h, r=12, fill=CARD):
    return f"<rect x='{x}' y='{y}' width='{w}' height='{h}' rx='{r}' fill='{fill}'/>"

def txt(x, y, s, fill, content, weight=400, font=SANS, anchor="start"):
    fw = f"font-weight='{weight}'" if weight != 400 else ""
    return f"<text x='{x}' y='{y}' font-size='{s}' fill='{fill}' {fw} {font} text-anchor='{anchor}'>{esc(content)}</text>"

def esc(t):
    return t.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


# =========================== SCREENS ===========================

def metric(x, y, w, icon_fn, icc, value, label):
    return (card(x, y, w, 52) +
            icon_fn(x + 12, y + 14, 13, icc) +
            txt(x + 10, y + 36, 19, INK, value, 600) +
            txt(x + 10, y + 47, 9.5, SUB, label))

def s_dashboard():
    g = env_chip(12, 28, "Local", TEAL)
    g += rack(SW - 20, 28, 13, TEAL)
    g += txt(14, 50, 20, INK, "homeserv", 600)
    cw = (SW - 12 * 2 - 8) / 2
    x0, x1 = 12, 12 + cw + 8
    y0 = 60
    g += metric(x0, y0, cw, play, GREEN, "9", "Running")
    g += metric(x1, y0, cw, box, TEAL, "12", "Containers")
    g += metric(x0, y0 + 60, cw, disc, PURPLE, "24", "Images")
    g += metric(x1, y0 + 60, cw, cpu, ORANGE, "8", "CPUs")
    sy = y0 + 130
    g += card(12, sy, SW - 24, 84)
    g += txt(24, sy + 18, 12, INK, "System", 600)
    rows = [("Docker", "27.1.1"), ("OS", "Debian 12"), ("Memory", "16 GB"), ("Stopped", "3")]
    for i, (k, v) in enumerate(rows):
        ry = sy + 34 + i * 13
        g += txt(24, ry, 11, SUB, k) + txt(SW - 24, ry, 11, INK, v, anchor="end")
    return phone(g, active_tab=0)

def container_row(x, y, w, rail, name, image):
    return (card(x, y, w, 44) +
            f"<rect x='{x+8}' y='{y+8}' width='4' height='28' rx='2' fill='{rail}'/>" +
            txt(x + 20, y + 20, 13, INK, name, 500) +
            txt(x + 20, y + 33, 10, SUB, image))

def s_containers():
    g = env_chip(SW / 2, 28, "Local", TEAL, center=True)
    g += txt(14, 52, 20, INK, "Containers", 600)
    g += plus(SW - 22, 46, 15, TEAL)
    g += f"<rect x='12' y='60' width='{SW-24}' height='30' rx='9' fill='#e4e4e9'/>"
    g += search(26, 75, 12, SUB) + txt(38, 79, 12, SUB, "Search containers")
    data = [(GREEN, "ocis", "owncloud/ocis:latest"),
            (GREEN, "notesnook-sync", "streetwriters/notesnook"),
            (GREEN, "minio", "minio/minio:latest"),
            (GREEN, "traefik", "traefik:v3.1"),
            (AMBER, "grafana", "grafana/grafana:latest"),
            (GRAY, "old-backup-job", "alpine:3.20"),
            (GRAY, "test-runner", "node:22-alpine")]
    y = 100
    for rail, n, im in data:
        g += container_row(12, y, SW - 24, rail, n, im)
        y += 50
    return phone(g, active_tab=1)

def s_environments():
    g = txt(14, 44, 20, INK, "More", 600)
    g += txt(20, 72, 9, SUB, "ENVIRONMENTS")
    hosts = [("Local", "homeserv · 9 running", GREEN, True),
             ("NAS (Hawser)", "nas.local · 4 running", GREEN, False),
             ("Pi (Hawser)", "pi.local · offline", GRAY, False)]
    y = 80
    rowh = 48
    g += card(12, y, SW - 24, rowh * len(hosts))
    for i, (name, sub, dotc, checked) in enumerate(hosts):
        ry = y + i * rowh
        mid = ry + rowh / 2
        if i > 0:
            g += f"<line x1='24' y1='{ry}' x2='{SW-12}' y2='{ry}' stroke='#eee' stroke-width='0.5'/>"
        g += f"<circle cx='28' cy='{mid}' r='4' fill='{dotc}'/>"
        g += txt(42, mid - 2, 12.5, INK, name, 500)
        g += txt(42, mid + 12, 10, SUB, sub)
        if checked:
            g += (f"<polyline points='{SW-36},{mid} {SW-31},{mid+5} {SW-22},{mid-6}' "
                  f"fill='none' stroke='{TEAL}' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/>")
    y2 = y + rowh * len(hosts) + 16
    g += txt(20, y2, 9.5, SUB, "Docker hosts managed by this Dockhand")
    g += txt(20, y2 + 13, 9.5, SUB, "instance via Hawser.")
    # hint that the same switcher lives in the toolbar
    g += env_chip(SW / 2, SH - 70, "Local", TEAL, center=True)
    g += txt(SW / 2, SH - 54, 9, SUB, "Switcher also in the Dashboard toolbar", anchor="middle")
    return phone(g, active_tab=4)

def s_detail():
    g = chevL(20, 40, 14, TEAL) + txt(34, 44, 14, INK, "ocis", 600)
    y = 56
    g += card(12, y, SW - 24, 40)
    g += f"<circle cx='24' cy='{y+15}' r='3.5' fill='{GREEN}'/>" + txt(34, y + 19, 11, SUB, "Running")
    g += txt(24, y + 33, 10, SUB, "Up 3 days (healthy)", font=MONO)
    y += 48
    g += card(12, y, SW - 24, 78)
    g += txt(24, y + 17, 12, INK, "Live Stats", 600)
    g += txt(24, y + 33, 10, SUB, "CPU") + txt(SW - 24, y + 33, 10, SUB, "4%", anchor="end")
    g += f"<rect x='24' y='{y+38}' width='{SW-48}' height='5' rx='2.5' fill='#eee'/><rect x='24' y='{y+38}' width='{(SW-48)*0.04}' height='5' rx='2.5' fill='{ORANGE}'/>"
    g += txt(24, y + 58, 10, SUB, "Memory") + txt(SW - 24, y + 58, 10, SUB, "312 MB / 2 GB", anchor="end")
    g += f"<rect x='24' y='{y+63}' width='{SW-48}' height='5' rx='2.5' fill='#eee'/><rect x='24' y='{y+63}' width='{(SW-48)*0.15}' height='5' rx='2.5' fill='{TEAL}'/>"
    y += 86
    g += txt(24, y + 14, 12, INK, "Actions", 600)
    y += 22
    acts = [(refresh, "Restart"), (stop, "Stop"), (pause, "Pause")]
    bw = (SW - 24 - 2 * 6) / 3
    for i, (fn, lbl) in enumerate(acts):
        bx = 12 + i * (bw + 6)
        g += f"<rect x='{bx}' y='{y}' width='{bw}' height='40' rx='9' fill='{CARD}' stroke='{TEAL}' stroke-width='0.7'/>"
        g += fn(bx + bw / 2, y + 15, 14, TEAL_D)
        g += txt(bx + bw / 2, y + 33, 9.5, TEAL_D, lbl, anchor="middle")
    y += 50
    g += f"<rect x='12' y='{y}' width='{SW-24}' height='34' rx='9' fill='{CARD}' stroke='#d8d8dc' stroke-width='0.6'/>"
    g += terminal(30, y + 17, 13, TEAL) + txt(SW/2+6, y + 21, 11.5, INK, "View Logs", anchor="middle")
    y += 42
    g += f"<rect x='12' y='{y}' width='{SW-24}' height='34' rx='9' fill='{CARD}' stroke='{TEAL}' stroke-width='1'/>"
    g += terminal(30, y + 17, 13, TEAL_D) + txt(SW/2+6, y + 21, 11.5, TEAL_D, "Terminal", 500, anchor="middle")
    return phone(g)

def s_terminal():
    g = txt(SW/2, 44, 13, "#ffffff", "Terminal", 600, anchor="middle")
    g += chevL(20, 40, 13, TEAL) + terminal(SW - 22, 40, 14, TEAL)
    lines = [("Connected — starting /bin/sh", SUB),
             ("$ whoami", TEAL),
             ("root", "#e0e0e0"),
             ("$ cat /etc/os-release", TEAL),
             ('PRETTY_NAME="Debian GNU/Linux 12"', "#e0e0e0"),
             ("ID=debian", "#e0e0e0"),
             ("$ ps", TEAL),
             ("PID USER  TIME COMMAND", "#e0e0e0"),
             ("  1 root  0:04 /entrypoint", "#e0e0e0"),
             (" 23 root  0:11 node server.js", "#e0e0e0"),
             ("$ uname -a", TEAL),
             ("Linux 6.1.0-homelab x86_64", "#e0e0e0")]
    y = 70
    for t, c in lines:
        g += txt(14, y, 9.5, c, t, font=MONO)
        y += 16
    g += f"<rect x='0' y='{SH-44}' width='{SW}' height='44' fill='#141414'/>"
    g += txt(14, SH - 19, 13, GREEN, "$", font=MONO)
    g += txt(28, SH - 19, 11, "#777", "command", font=MONO)
    g += ret(SW - 22, SH - 23, 13, TEAL)
    return phone(g, screen_bg="#000000", dark=True)

def s_new():
    g = txt(SW/2, 44, 13, INK, "New Container", 600, anchor="middle")
    g += txt(14, 44, 12, TEAL, "Cancel") + txt(SW - 14, 44, 12, TEAL, "Create", 600, anchor="end")
    g += txt(20, 64, 9, SUB, "CONTAINER")
    g += card(12, 70, SW - 24, 78)
    g += txt(24, 90, 11, INK, "nginx:latest") + f"<line x1='12' y1='96' x2='{SW-12}' y2='96' stroke='#eee' stroke-width='0.5'/>"
    g += txt(24, 114, 11, SUB, "Name (optional)") + f"<line x1='12' y1='120' x2='{SW-12}' y2='120' stroke='#eee' stroke-width='0.5'/>"
    g += txt(24, 138, 11, INK, "Restart policy") + txt(SW - 30, 138, 11, SUB, "Unless stopped", anchor="end") + chevD(SW - 22, 134, 8, SUB)
    g += txt(20, 168, 9, SUB, "PORT MAPPINGS")
    g += card(12, 174, SW - 24, 56)
    g += txt(24, 194, 11, INK, "8080") + arrowR(58, 191, 12, "#ccc") + txt(72, 194, 11, INK, "80") + txt(SW - 24, 194, 11, SUB, "tcp", anchor="end")
    g += f"<line x1='12' y1='202' x2='{SW-12}' y2='202' stroke='#eee' stroke-width='0.5'/>"
    g += plus(26, 218, 9, TEAL) + txt(38, 222, 11, TEAL, "Add port")
    g += txt(20, 250, 9, SUB, "ENVIRONMENT VARIABLES")
    g += card(12, 256, SW - 24, 56)
    g += txt(24, 276, 11, INK, "TZ") + txt(48, 276, 11, SUB, "=") + txt(58, 276, 11, INK, "Europe/Berlin")
    g += f"<line x1='12' y1='284' x2='{SW-12}' y2='284' stroke='#eee' stroke-width='0.5'/>"
    g += plus(26, 300, 9, TEAL) + txt(38, 304, 11, TEAL, "Add variable")
    g += txt(20, 332, 9, SUB, "VOLUMES")
    g += card(12, 338, SW - 24, 34)
    g += plus(26, 356, 9, TEAL) + txt(38, 360, 11, TEAL, "Add volume")
    return phone(g)

def s_logs():
    g = txt(34, 44, 13, INK, "Logs", 600)
    g += chevL(20, 40, 13, TEAL)
    g += txt(SW - 36, 44, 10, SUB, "All", anchor="end") + chevD(SW - 22, 40, 8, SUB)
    g += f"<rect x='10' y='54' width='{SW-20}' height='{SH-64}' rx='10' fill='#1c1c1e'/>"
    lines = [("[info] server listening on :8080", "#8ad6b4"),
             ("[info] connected to db pool (size=10)", "#8ad6b4"),
             ("[debug] GET /api/health 200 1ms", "#9aa6ad"),
             ("[warn] cache miss for user:42", "#f2c14e"),
             ("[info] background sync done 312ms", "#8ad6b4"),
             ("[error] upstream timeout, retry 1/3", "#f08a8a"),
             ("[info] /api/containers 200 8ms", "#8ad6b4"),
             ("[debug] heartbeat ok", "#9aa6ad"),
             ("[info] flushed 14 metrics", "#8ad6b4"),
             ("[warn] slow query 240ms", "#f2c14e"),
             ("[info] gc pause 6ms", "#8ad6b4"),
             ("[debug] conn reused :5264", "#9aa6ad"),
             ("[info] token refreshed", "#8ad6b4"),
             ("[error] retry succeeded", "#f08a8a")]
    y = 72
    for t, c in lines:
        g += txt(20, y, 8.6, c, t, font=MONO)
        y += 16.5
    return phone(g)


# =========================== WIDGETS ===========================

def widgets_svg():
    pw, ph = 540, 200
    def dot(cx, cy, c):
        return f"<circle cx='{cx}' cy='{cy}' r='3.5' fill='{c}'/>"
    s = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {pw} {ph}" width="{pw}" height="{ph}" role="img">
<rect x="0" y="0" width="{pw}" height="{ph}" fill="none"/>'''
    # small
    s += f"<rect x='8' y='30' width='150' height='150' rx='26' fill='{CARD}'/>"
    s += box(28, 56, 13, TEAL) + txt(40, 60, 13, INK, "homeserv", 500)
    s += txt(26, 132, 44, GREEN, "9", 700)
    s += txt(28, 150, 11, SUB, "running")
    s += stop(30, 166, 9, SUB) + txt(40, 169, 11, SUB, "3") + disc(70, 166, 11, SUB) + txt(82, 169, 11, SUB, "24")
    s += txt(83, 196, 11, SUB, "Home — small", anchor="middle")
    # medium
    mx = 178
    s += f"<rect x='{mx}' y='30' width='320' height='150' rx='26' fill='{CARD}'/>"
    s += box(mx + 20, 56, 13, TEAL) + txt(mx + 32, 60, 13, INK, "homeserv", 500)
    s += txt(mx + 18, 134, 40, GREEN, "9", 700)
    s += txt(mx + 20, 152, 11, SUB, "of 12 running")
    items = [("ocis", GREEN), ("traefik", GREEN), ("postgres", GREEN), ("grafana", GRAY)]
    for i, (n, c) in enumerate(items):
        iy = 64 + i * 26
        s += dot(mx + 170, iy, c) + txt(mx + 184, iy + 4, 12, INK, n)
    s += txt(mx + 160, 196, 11, SUB, "Home — medium", anchor="middle")
    # nope — keep within width; widgets svg shows small + medium only (control center shown separately)
    s += "</svg>"
    return s

def control_svg():
    pw, ph = 170, 200
    s = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {pw} {ph}" width="{pw}" height="{ph}" role="img">'''
    s += f"<rect x='10' y='30' width='150' height='150' rx='26' fill='#2c2c2e'/>"
    s += f"<circle cx='85' cy='92' r='26' fill='{TEAL}'/>"
    s += box(85, 92, 22, "#ffffff", sw=2)
    s += txt(85, 150, 13, "#ffffff", "9 running", 500, anchor="middle")
    s += txt(85, 196, 11, SUB, "Control Center", anchor="middle")
    s += "</svg>"
    return s


os.makedirs(os.path.dirname(__file__) or ".", exist_ok=True)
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

#!/usr/bin/env python3
"""Whitespace launch-video driver (~55s, record with Screen Studio).

The whiteboard narrates itself: every staged board carries hand-drawn text
telling the feature story, and the "live" board is drawn element-by-element
over MCP while recording, so viewers watch it being MADE.

  python3 scripts/demo.py --stage    build the 4 demo boards (run once, before)
  python3 scripts/demo.py --run      the timed 55s sequence (start recording first)
  python3 scripts/demo.py --clean    remove the demo boards + group

Reads the MCP endpoint + bearer token from ~/.claude.json (never printed).
Whitespace must be running with MCP enabled.
"""

import json
import re
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

PURPLE, INK, GRAY = "#6965db", "#1e1e1e", "#868e96"
BLUE, GREEN, RED, ORANGE, VIOLET = "#a5d8ff", "#b2f2bb", "#ffc9c9", "#ffec99", "#d0bfff"

# ---------------------------------------------------------------- MCP client

def mcp_config():
    cfg = json.load(open(Path.home() / ".claude.json"))
    ws = cfg.get("mcpServers", {}).get("whitespace", {})
    url = ws.get("url")
    auth = ws.get("headers", {}).get("Authorization", "")
    if not url or not auth:
        sys.exit("whitespace MCP server not found in ~/.claude.json")
    return url, auth

URL, AUTH = mcp_config()
_rpc_id = [0]

def rpc(method, params):
    _rpc_id[0] += 1
    body = json.dumps({"jsonrpc": "2.0", "id": _rpc_id[0],
                       "method": method, "params": params}).encode()
    req = urllib.request.Request(URL, data=body, headers={
        "Content-Type": "application/json",
        "Accept": "application/json, text/event-stream",
        "Authorization": AUTH,
    })
    raw = urllib.request.urlopen(req, timeout=20).read().decode()
    # Streamable HTTP may frame the response as SSE — unwrap if so.
    if raw.startswith("event:") or raw.startswith("data:"):
        raw = next(l[5:] for l in raw.splitlines() if l.startswith("data:"))
    return json.loads(raw)

def tool(name, args):
    out = rpc("tools/call", {"name": name, "arguments": args})
    if "error" in out:
        sys.exit(f"MCP error from {name}: {out['error']}")
    text = "".join(c.get("text", "") for c in out["result"].get("content", []))
    if text.startswith("error"):
        sys.exit(f"{name}: {text}")
    return text

def init():
    rpc("initialize", {"protocolVersion": "2025-03-26",
                       "capabilities": {},
                       "clientInfo": {"name": "whitespace-demo", "version": "1.0"}})

# ------------------------------------------------------------------- helpers

def boards(action, **kw):
    return tool("boards", {"action": action, **kw})

def board_index(name):
    for line in boards("list").splitlines():
        m = re.match(r"^(\d+)( \(current\))?: (.*?)( \[group.*)?$", line)
        if m and m.group(3) == name:
            return int(m.group(1))
    return None

def switch_to(name):
    i = board_index(name)
    if i is not None:
        boards("switch", index=i)

def text(t, x, y, size=20, color=INK, id=None):
    w = len(t) * size * 0.55
    el = {"type": "text", "x": x, "y": y, "width": w, "height": size * 1.25,
          "text": t, "originalText": t, "fontSize": size, "fontFamily": 1,
          "strokeColor": color}
    if id:
        el["id"] = id
    return el

def import_elements(els):
    tool("import_elements", {"elements": json.dumps(els)})

def key(code=None, letter=None, mods=("command down",)):
    """Send a hotkey to the frontmost app via System Events."""
    using = "{" + ", ".join(mods) + "}"
    if letter:
        script = f'tell application "System Events" to keystroke "{letter}" using {using}'
    else:
        script = f'tell application "System Events" to key code {code} using {using}'
    subprocess.run(["osascript", "-e", script], check=True, capture_output=True)

def beat(seconds, label):
    print(f"  {label}  ({seconds}s)")
    time.sleep(seconds)

# -------------------------------------------------------------------- stage

TITLE, ARCH, LIVE, FINALE = ("Demo 1 · Whitespace", "Demo 2 · Boards",
                             "Demo 3 · Live", "Demo 4 · 3.5 MB")

def stage():
    init()
    print("staging demo boards…")
    boards("new_group", name="Demo")

    # ---- 1 · Title: the hook + the size claim, narrated by the board itself.
    boards("new"); boards("rename", index=board_index_of_current(), name=TITLE)
    import_elements([
        text("Whitespace", 100, 120, 96, PURPLE),
        text("your desktop is the canvas", 104, 260, 36, INK),
        text("native Swift  ·  no Electron  ·  the whole app is 3.5 MB",
             104, 330, 24, GRAY),
        text("⌥⌘W turned this on — the board lives behind your desktop",
             104, 420, 18, "#f08c00"),
    ])

    # ---- 2 · Architecture: pre-staged beauty + feature narration.
    boards("new"); boards("rename", index=board_index_of_current(), name=ARCH)
    import_elements([
        text("real diagrams — bound arrows, gradients, hand-drawn charts",
             80, 60, 24, GRAY),
        {"id": "u", "type": "ellipse", "x": 80, "y": 140, "width": 150, "height": 80,
         "backgroundColor": BLUE, "backgroundGradient": VIOLET, "gradientAngle": 90},
        text("Users", 125, 168, 20, INK, id="ut"),
        {"id": "lb", "type": "rectangle", "x": 330, "y": 140, "width": 170, "height": 80,
         "backgroundColor": GREEN, "roundness": {"type": 3}},
        text("Load balancer", 348, 168, 18, INK, id="lbt"),
        {"id": "api", "type": "rectangle", "x": 610, "y": 60, "width": 150, "height": 76,
         "backgroundColor": BLUE, "roundness": {"type": 3}},
        text("API · a", 645, 86, 18, INK, id="apit"),
        {"id": "api2", "type": "rectangle", "x": 610, "y": 220, "width": 150, "height": 76,
         "backgroundColor": BLUE, "roundness": {"type": 3}},
        text("API · b", 645, 246, 18, INK, id="api2t"),
        {"id": "pg", "type": "rectangle", "x": 870, "y": 60, "width": 140, "height": 76,
         "backgroundColor": ORANGE},
        text("Postgres", 895, 86, 18, INK, id="pgt"),
        {"id": "rd", "type": "rectangle", "x": 870, "y": 220, "width": 140, "height": 76,
         "backgroundColor": RED},
        text("Redis", 908, 246, 18, INK, id="rdt"),
        {"type": "arrow", "startBindingId": "u", "endBindingId": "lb",
         "points": [[0, 0], [100, 0]], "x": 230, "y": 180, "endArrowhead": "arrow"},
        {"type": "arrow", "startBindingId": "lb", "endBindingId": "api",
         "points": [[0, 0], [110, -80]], "x": 500, "y": 180, "endArrowhead": "arrow"},
        {"type": "arrow", "startBindingId": "lb", "endBindingId": "api2",
         "points": [[0, 0], [110, 80]], "x": 500, "y": 180, "endArrowhead": "arrow"},
        {"type": "arrow", "startBindingId": "api", "endBindingId": "pg",
         "points": [[0, 0], [110, 0]], "x": 760, "y": 98, "endArrowhead": "arrow"},
        {"type": "arrow", "startBindingId": "api2", "endBindingId": "rd",
         "points": [[0, 0], [110, 0]], "x": 760, "y": 258, "strokeStyle": "dashed",
         "endArrowhead": "triangle"},
        text("⌘B boards · ⌘↓ flip · ⌘F search — everything is a keystroke",
             80, 380, 20, PURPLE),
    ])
    tool("create_chart", {"data": "day,p95 ms\nMon,84\nTue,71\nWed,66\nThu,58\nFri,49",
                          "chartType": "bar", "x": 320, "y": 560})

    # ---- 3 · Live: just the narration header; --run draws the rest on camera.
    boards("new"); boards("rename", index=board_index_of_current(), name=LIVE)
    import_elements([
        text("or let an agent draw it — live, over MCP ✨", 220, 80, 32, PURPLE),
        text("(nothing below this line is pre-made)", 220, 130, 16, GRAY),
    ])

    # ---- 4 · Finale: the punchline card.
    boards("new"); boards("rename", index=board_index_of_current(), name=FINALE)
    import_elements([
        text("3.5 MB", 200, 140, 140, PURPLE),
        text("the whole app — signed, notarized, instant", 205, 340, 30, INK),
        text("no Electron · 0% idle CPU · reads & writes .excalidraw",
             205, 400, 22, GRAY),
        text("whitesp.com", 205, 480, 44, "#f08c00"),
    ])

    # File everything into the Demo group, land on the title board.
    for name in (TITLE, ARCH, LIVE, FINALE):
        boards("move_to_group", index=board_index(name), group="Demo")
    switch_to(TITLE)
    print("staged. Boards:", ", ".join(n for n in (TITLE, ARCH, LIVE, FINALE)))
    print("→ open the app, zoom each board how you want it framed, then --run.")

def board_index_of_current():
    for line in boards("list").splitlines():
        m = re.match(r"^(\d+) \(current\):", line)
        if m:
            return int(m.group(1))
    sys.exit("no current board?")

# ---------------------------------------------------------------------- run

def run():
    init()
    switch_to(TITLE)
    subprocess.run(["osascript", "-e", 'tell application "Whitespace" to activate'],
                   capture_output=True)
    print("START RECORDING — demo begins in 3s")
    time.sleep(3)

    key(code=13, mods=("option down", "command down"))           # ⌥⌘W on
    beat(5.5, "1 · title card")

    key(letter="b"); beat(3.0, "2 · board rail slides in")
    key(code=125); beat(4.0, "   ⌘↓ flip to architecture (rail follows)")
    key(letter="b"); beat(0.8, "   rail away")
    key(letter="f"); beat(3.0, "   ⌘F sidebar")
    key(letter="f"); beat(0.8, "   sidebar away")

    key(code=125); beat(2.0, "3 · live board")
    print("   drawing live over MCP…")
    tool("create_shape", {"shape": "ellipse", "x": 220, "y": 220, "width": 150,
                          "height": 80, "label": "Users", "ref": "u",
                          "backgroundColor": BLUE, "backgroundGradient": VIOLET})
    time.sleep(1.1)
    tool("create_shape", {"shape": "rectangle", "x": 470, "y": 220, "width": 160,
                          "height": 80, "label": "API", "ref": "api",
                          "backgroundColor": GREEN, "rounded": True})
    time.sleep(1.1)
    tool("create_shape", {"shape": "rectangle", "x": 730, "y": 130, "width": 150,
                          "height": 76, "label": "Postgres", "ref": "pg",
                          "backgroundColor": ORANGE})
    time.sleep(1.1)
    tool("create_shape", {"shape": "rectangle", "x": 730, "y": 310, "width": 150,
                          "height": 76, "label": "Cache", "ref": "cache",
                          "backgroundColor": RED})
    time.sleep(1.1)
    tool("create_arrow", {"startElementId": "u", "endElementId": "api"})
    time.sleep(0.9)
    tool("create_arrow", {"startElementId": "api", "endElementId": "pg"})
    time.sleep(0.9)
    tool("create_arrow", {"startElementId": "api", "endElementId": "cache",
                          "style": "arrow"})
    time.sleep(1.2)
    tool("create_chart", {"data": "day,p95 ms\nMon,84\nTue,66\nWed,52\nThu,45",
                          "chartType": "bar", "x": 420, "y": 620})
    time.sleep(1.2)
    tool("show_user", {"ids": ["u", "api", "pg", "cache"]})
    beat(3.0, "   zoom to the drawn system")

    key(code=125); beat(6.0, "4 · finale — 3.5 MB card")
    key(code=13, mods=("option down", "command down"))           # ⌥⌘W off
    print("CUT — done")

# --------------------------------------------------------------------- clean

def clean():
    init()
    for name in (TITLE, ARCH, LIVE, FINALE):
        i = board_index(name)
        if i is not None:
            boards("close", index=i)
    boards("delete_group", group="Demo")
    print("demo boards removed")

if __name__ == "__main__":
    arg = sys.argv[1] if len(sys.argv) > 1 else ""
    {"--stage": stage, "--run": run, "--clean": clean}.get(
        arg, lambda: sys.exit(__doc__))()

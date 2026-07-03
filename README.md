<p align="center">
  <img src="assets/logo.png" width="160" alt="Whitespace logo">
</p>

<h1 align="center">Whitespace</h1>

<p align="center">
  Turn your macOS desktop into an interactive, Excalidraw-style whiteboard —
  native, written in Swift.
</p>

<p align="center">
  <img src="assets/demo.gif" width="736" alt="Toggling Whitespace: the desktop becomes a hand-drawn whiteboard, then the drawings settle behind the icons">
</p>

## Install

**[⬇ Download Whitespace.dmg](https://github.com/zpphxd/whitespace/releases/latest)** — signed & notarized, auto-updates, 2.8 MB. Apple Silicon, macOS 13+.

Or build from source:

```sh
git clone https://github.com/zpphxd/whitespace && cd whitespace
./make_app.sh && open Whitespace.app
```

Look for the scribble in the menu bar — **⌥⌘W** turns the desktop into the board.

---

Whitespace lives **on the desktop layer**, above your wallpaper. Toggle drawing
mode and the whole desktop becomes a hand-drawn whiteboard with a floating Liquid
Glass tool palette; toggle it off and your drawings sit quietly behind your icons.
Files and notes can be dropped in as linked nodes, and everything reads/writes the
`.excalidraw` format so it interoperates with Excalidraw itself.

There's also a built-in **AI assistant** (bring your own key, or a local model)
that can operate every tool on the board — ask it to draw, diagram, chart, or
reorganize, and it does it as real, editable elements.

It's **fully native** — custom Core Graphics rendering with the rough.js sketchy
look re-implemented in pure Swift. No web view, no Electron.

## Features

> 📖 **[Full feature & usage guide → `docs/GUIDE.md`](docs/GUIDE.md)** — every tool,
> files & Quick Look, frames, boards, **live cells** (runnable code with data pipes),
> and the complete keyboard-shortcut reference.

- **Desktop-layer canvas** — a borderless `NSWindow` pinned to the desktop; the
  whole desktop becomes your board.
- **Hand-drawn aesthetic** — a faithful Swift port of the rough.js renderer:
  seeded jitter, hachure / cross-hatch / solid fills, sketchy ellipses, three
  roughness levels (Architect / Artist / Cartoonist).
- **Tools** — select, rectangle, ellipse, diamond, arrow, elbow ("checker")
  arrow, line, freehand pen, and text.
- **Smart arrows** — arrows/lines **bind to shapes**: drop an endpoint on a shape
  and the arrow links to it, snapping to the edge and re-routing when the shape
  moves or resizes. Drag endpoint handles to adjust.
- **Editing** — move, resize (shapes scale, **text scales its font to fit**),
  multi-select marquee, z-order, undo/redo, copy/cut/paste (incl. system text),
  and double-click to add or edit text.
- **Link files & notes** — press **/** to Spotlight-search your files and drop a
  linked node; double-click it to open. Works with `obsidian://` and web links.
- **Finder integration** — drag files/folders in as linked nodes with real
  **QuickLook thumbnails**, modified date, and a *Missing* badge; **Space** to
  Quick Look, right-click to Open / Reveal in Finder.
- **Frames, groups & alignment** — labeled container frames (contents move with
  them), **⌘G** grouping, and align/distribute for multi-selections.
- **Boards** — multiple named boards in reorderable tabs; per-board export; autosave.
- **Live cells** — runnable code nodes (shell/Python/JS/Ruby); connect two cells
  and the **arrow becomes a live data pipe** that flows output → stdin when you run
  the graph (**⌘↵** / **⌘⇧↵**).
- **AI assistant** (**⌘I**) — a magic-crayon prompt that drives every board tool.
  **Bring your own key** (Anthropic or any OpenAI-compatible provider) stored in
  the **macOS Keychain**, or point it at a local **Ollama** model — no key, no
  cloud. It designs before it draws, prefers the built-in component library, can
  pull context from your `~/Notes` vault, and draws a whole diagram in one shot.
  **Right-click a selection → Ask AI** to scope an edit to what you picked.
- **Export** — to **PNG** (raster) and **SVG** (vector), matching the canvas.
- **Liquid Glass palette** — native macOS 26 `glassEffect`, docked left.
- **Excalidraw-compatible** — reads/writes `.excalidraw` JSON; autosaves to
  `~/Library/Application Support/Whitespace/`.

## Shortcuts

| Action | Shortcut |
|---|---|
| Toggle whiteboard (drawing mode) | **⌥⌘W** |
| Hide / show tool palette | **⌥⌘Q** |
| AI assistant | **⌘I** |
| Tools | V · R · O · D · A · E · L · P · T |
| File-link search | **/** |
| Copy / Cut / Paste / Select all | ⌘C · ⌘X · ⌘V · ⌘A |
| Undo / Redo | ⌘Z · ⇧⌘Z |
| Delete selection | ⌫ |
| Pan / Zoom | scroll · ⌘-scroll / pinch |

## Build & run (development)

Requires **Xcode 26 / Swift 6** on macOS.

```bash
swift build && .build/debug/Whitespace      # quick dev run
./make_app.sh                               # build Whitespace.app (release, with icon)
```

`make_app.sh` produces a Dock-less (`LSUIElement`) `Whitespace.app`; move it to
`/Applications` so Spotlight can find it.

## Architecture

| Path | Responsibility |
|---|---|
| `App/` | desktop window, menu-bar control, global hotkeys, settings |
| `Canvas/` | `CanvasView` (Core Graphics), camera/pan-zoom, tools, interaction |
| `Model/` | Excalidraw-compatible `Element`/document, scene state, undo, arrow binding |
| `Rough/` | Swift port of the rough.js renderer + hachure fill |
| `Render/` | element renderer (per-element CGPath cache) + PNG/SVG export |
| `AI/` | BYOK assistant: provider-agnostic client, board tools, Keychain, Notes routing |
| `UI/` | SwiftUI tool palette, Liquid Glass, file-search palette, AI chat |

## Roadmap

- Multi-line in-place text editing (the editor is currently single-line)
- Editable mid-segments for elbow arrows
- Richer file nodes (real file icons, drag-and-drop from Finder)

## Security note

- **Live cells** execute the code they contain (shell, Python, JavaScript, Ruby)
  with your user's permissions — treat boards from other people like scripts:
  read the cells before running them.
- The **AI assistant** key is stored in the macOS **Keychain**, never in plaintext
  or in saved boards, and is only ever sent to the provider you choose (nothing at
  all leaves your machine with a local Ollama model). The assistant can read your
  `~/Notes` vault for context when you ask it to.

## License

MIT — see [LICENSE](LICENSE). Bundled/ported third-party work (rough.js,
perfect-freehand, Excalifont, the System Design stencil library, Sparkle) is
credited in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

🤖 Built with [Claude Code](https://claude.com/claude-code)

<p align="center">
  <img src="assets/logo.png" width="160" alt="Whitespace logo">
</p>

<h1 align="center">Whitespace</h1>

<p align="center">
  A native macOS desktop whiteboard with editable year calendars and holiday subscriptions.
</p>

<p align="center">
  <a href="#build">Build from source</a> · <a href="docs/GUIDE.md">Guide</a> · <a href="docs/RELEASE-0.1.0.md">Calendar features</a>
</p>

![A photo exhibition plan with sketches, tasks and a year calendar on one whiteboard](assets/board-en.png)

## Build

This fork distributes source code only. Use an Apple Silicon Mac with macOS 14 or later and Xcode 26 or later. Open Xcode once to finish setup.

```sh
git clone https://github.com/Evan23-LG/whitespace.git
cd whitespace
swift test
./make_app.sh
open Whitespace.app
```

If you used **Code → Download ZIP**, open Terminal in the extracted folder and start with `swift test`. You can move the locally built `Whitespace.app` to Applications.

The app lives in the menu bar, including on first launch. Press **⌥⌘W** to toggle drawing. To update, quit Whitespace, back up `~/Library/Application Support/Whitespace/`, run `git pull --ff-only` in your clone and rebuild. Replace the copy in Applications if you installed one there.

## Calendar

Click the calendar icon in the toolbar to add a year planner. Double-click it to edit notes or drag across dates to plan a multi-day event. Press **Esc** to hide the calendar controls. Right-click to adjust the theme, opacity and text contrast or select a holiday feed. Holiday names retain their original language when you switch the app interface.

<details>
<summary>See the calendar and board in other interface languages</summary>

| Interface | Board | Calendar |
| --- | --- | --- |
| English | [Board](assets/board-en.png) | [Calendar](assets/calendar-en.png) |
| Simplified Chinese | [Board](assets/board-zh-Hans.png) | [Calendar](assets/calendar-zh-Hans.png) |
| Japanese | [Board](assets/board-ja.png) | [Calendar](assets/calendar-ja.png) |
| Korean | [Board](assets/board-ko.png) | [Calendar](assets/calendar-ko.png) |

</details>

## Whiteboard

![Switching between the desktop and the whiteboard](assets/demo.gif)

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
- **13 tools** — select, hand, rectangle, ellipse, diamond, arrow, line, freehand
  pen, text, eraser, frame, lasso, and a fading **laser pointer** for presenting.
- **Smart arrows** — arrows/lines **bind to shapes**: drop an endpoint on a shape
  and the arrow links to it, snapping to the edge and re-routing when the shape
  moves or resizes. Straight, curved, elbow, and multi-point; five arrowhead styles.
- **Editing** — move, resize, **rotate**, multi-select (marquee or lasso), group,
  align/distribute, z-order, nudge with arrow keys, undo/redo, copy/cut/paste
  (incl. system text), double-click to add or edit text.
- **Link files & notes** — press **/** to Spotlight-search your files and drop a
  linked node; double-click it to open. Works with `obsidian://` and web links.
- **Finder integration** — drag files/folders in as linked nodes with real
  **QuickLook thumbnails**, modified date, and a *Missing* badge; **Space** to
  Quick Look, right-click to Open / Reveal in Finder / make a **QR code**.
- **Obsidian vault** — connect a vault to a board, browse and search it from the
  sidebar, and drag notes in as `obsidian://` links.
- **Sidebar** — a right-edge shelf with **cross-board search (⌘F)**, the stencil
  **library** (bundled System Design components + your own saved stencils,
  `.excalidrawlib` import), and the connected **vault**.
- **Charts & tables from data** — paste TSV/CSV and a radial **chart wheel** turns
  it into a hand-drawn bar / line / hbar / step / scatter / lollipop chart or a
  table — all real, editable elements.
- **Boards** — multiple named boards in reorderable tabs, plus a **board browser**
  (**⌘B**): a left rail that organizes boards into groups/folders with drag-sort,
  filter, sort modes, and full keyboard navigation. Per-board export; autosave.
- **Custom color picker** — a full spectrum + hue picker on the stroke and fill
  wells: screen **eyedropper**, hex entry, a saveable palette, and a **gradient**
  builder (two stops + angle).
- **Live cells** — runnable code nodes (shell/Python/JS/Ruby) with **rich outputs**
  (images, tables, HTML), Jupyter-style counters, and **test cells** with PASS/FAIL
  badges. Connect two cells and the **arrow becomes a live data pipe** that flows
  output → stdin when you run the graph (**⌘↵** / **⌘⇧↵**). Boards round-trip to
  **Jupyter `.ipynb`**.
- **AI assistant** (**⌘I**) — a magic-crayon prompt that drives every board tool.
  **Bring your own key** (Anthropic or any OpenAI-compatible provider) stored in
  the **macOS Keychain**, or point it at a local **Ollama** model — no key, no
  cloud. It designs before it draws, prefers the built-in component library, can
  pull context from your `~/Notes` vault, and draws a whole diagram in one shot.
  **Right-click a selection → Ask AI** to scope an edit to what you picked.
- **Export** — **⌘E** opens a radial picker: **PNG**, **SVG**, standalone **HTML**,
  or **Jupyter notebook**.
- **Liquid Glass chrome** — native macOS 26 `glassEffect` across the top toolbar,
  inspector, sidebar, search, and AI prompt.
- **Excalidraw-compatible** — opens and exports `.excalidraw` **losslessly**:
  embedded images, arrow bindings, bound labels, `customData`, and any fields
  Whitespace doesn't model ride along and are re-emitted verbatim, so files
  round-trip with Excalidraw (enforced by a `--test-roundtrip` fixture gate).
  Autosaves to `~/Library/Application Support/Whitespace/`.
- **Remappable hotkeys** — the edit-mode, palette, save, and new-board shortcuts
  are all configurable (menu → Configure Hotkeys…).

## Shortcuts

| Action | Shortcut |
|---|---|
| Toggle whiteboard (drawing mode) | **⌥⌘W** |
| Hide / show tool palette | **⌥⌘Q** |
| AI assistant | **⌘I** |
| Tools | V · H · R · O · D · A · L · P · T · E · F · Q · K |
| File-link search / Link URL | **/** · ⌘K |
| Search all boards | ⌘F |
| Board browser (groups, filter, drag-sort) | ⌘B |
| Previous / next board | ⌘↑ · ⌘↓ |
| Export picker (PNG/SVG/HTML/ipynb) | ⌘E |
| Save now / New board | ⌘S · ⌘T |
| Copy / Cut / Paste / Select all | ⌘C · ⌘X · ⌘V · ⌘A |
| Group / Ungroup | ⌘G · ⌘⇧G |
| Undo / Redo | ⌘Z · ⇧⌘Z |
| Run cell / Run graph | ⌘↵ · ⌘⇧↵ |
| Delete selection | ⌫ |
| Zoom to fit / reset / in / out | ⇧1 · ⌘0 · ⌘+ · ⌘− |
| Pan / Zoom | Space-drag, ⌥-arrows · ⌘-scroll / pinch |
| Shortcut cheat sheet | **?** |

⌥⌘W, ⌥⌘Q, ⌘S, and ⌘T are remappable; **?** shows the full in-app reference.

## Architecture

| Path | Responsibility |
|---|---|
| `App/` | desktop window, menu-bar control, global hotkeys, settings |
| `Calendar/` | Year planner, holiday feeds and calendar snapshots |
| `Canvas/` | `CanvasView` (Core Graphics), camera/pan-zoom, tools, interaction |
| `Model/` | Excalidraw-compatible `Element`/document, scene state, undo, arrow binding, charts/tables |
| `Rough/` | Swift port of the rough.js renderer + hachure fill |
| `Render/` | element renderer (per-element CGPath cache), QR codes, PNG/SVG/HTML export |
| `Compute/` | live cells: kernels & runners, notebook (.ipynb) interop, stencil library, welcome board |
| `AI/` | BYOK assistant: provider-agnostic client, board tools, Keychain, Notes routing |
| `UI/` | SwiftUI chrome: top toolbar, inspector, sidebar, search, chart wheel, AI chat — all Liquid Glass |

## Roadmap

- Editable mid-segments for elbow arrows
- Richer file nodes (real file icons, drag-and-drop from Finder)
- Real-time collaboration

## Security note

- **Live cells** execute the code they contain (shell, Python, JavaScript, Ruby)
  with your user's permissions — treat boards from other people like scripts:
  read the cells before running them.
- The **AI assistant** key is stored in the macOS **Keychain**, never in plaintext
  or in saved boards, and is only ever sent to the provider you choose (nothing at
  all leaves your machine with a local Ollama model). The assistant can read your
  `~/Notes` vault for context when you ask it to.

## License

Based on [Whitespace](https://github.com/zpphxd/whitespace) by Zach Powers and [Big Desktop Calendar](https://github.com/zpphxd/big-desktop-calendar).

MIT — see [LICENSE](LICENSE). Bundled/ported third-party work (rough.js,
perfect-freehand, Excalifont, Xiaolai and the System Design stencil library) is
credited in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

🤖 Built with [Claude Code](https://claude.com/claude-code)

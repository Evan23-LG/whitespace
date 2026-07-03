# Whitespace — Feature & Usage Guide

Whitespace turns your macOS desktop into a native, Excalidraw-style whiteboard.
This guide covers everything it can do and how to use it.

---

## Install & launch

```bash
swift build            # or: open Package.swift in Xcode
./make_app.sh          # assembles Whitespace.app (Developer ID-signed if a cert
                       # is available, else ad-hoc)
cp -R Whitespace.app /Applications/
open -a Whitespace
```

Whitespace is a **menu-bar app** (no Dock icon). It appears as a scribble icon in
the status bar, and its canvas lives on the **desktop layer** — above your
wallpaper, behind your icons.

---

## Core concept: Edit Mode

The desktop can't both "be the wallpaper" and "capture your clicks" at once, so
there's an explicit **Edit Mode**:

| Mode | What happens |
|------|--------------|
| **Idle** | Drawings show through on the desktop; clicks pass to your icons/Finder as normal. |
| **Edit** | The board captures the mouse; the floating tool palette appears; you draw. |

- Toggle Edit Mode: **⌥⌘W** (or menu-bar → *Start/Stop Drawing*). By default your
  drawings stay on the wallpaper when you exit; set **gear → When hidden → Hide
  everything** to make ⌥⌘W clear the whole canvas instead.
- Show/hide just the palette while editing: **⌥⌘Q**.
- Edit Mode opens on whichever **display** your cursor is on.

---

## Tools

Pick a tool from the palette or press its key. The current tool stays selected
(it doesn't snap back to the cursor).

| Key | Tool | |
|-----|------|--|
| `V` | Select | move, resize, rotate, marquee-select |
| `H` | Hand | pan the canvas |
| `R` | Rectangle | |
| `O` | Ellipse | |
| `D` | Diamond | |
| `A` | Arrow | connects + binds to shapes |
| `L` | Line | |
| `P` | Freedraw | freehand |
| `T` | Text | |
| `E` | Eraser | click/drag to delete |

**More tools** (the `…` menu in the palette):

- **Frame** (`F`) — a labeled container; move the frame and its contents move with it.
- **Laser pointer** (`K`) — a red trail for presenting; it fades after you release.
- **Lasso** (`Q`) — freeform selection; draw a loop around elements.
- **Code Cell** — a runnable code node (see [Live cells](#live-cells)).
- **Run Graph** — execute connected cells (⌘⇧↵).

---

## Styling (the inspector)

With a tool or selection active, the inspector shows what applies:

- **Stroke** & **Background** color swatches
- **Fill**: hachure · cross-hatch · solid · zigzag
- **Stroke width** and **Stroke style**: solid · dashed · dotted
- **Sloppiness**: Architect · Artist · Cartoonist (the rough.js hand-drawn feel)
- **Edges**: sharp · round (rectangles)
- **Opacity**
- **Arrow type** (straight / elbow) and **Arrowheads** (none/arrow/triangle/dot/bar)
- **Font** and **Text size** (text *and* file/link nodes)

The currently-selected option is highlighted in purple.

---

## Selecting, moving, arranging

- **Select**: click; **marquee** by dragging on empty canvas; **Lasso** (`Q`) for a freeform loop; **⌘A** selects all.
- **Move**: drag. **Resize**: drag a handle. **Rotate**: drag the top knob.
- **Group / ungroup**: **⌘G** / **⌘⇧G** — a grouped element selects and moves as a unit.
- **Align & distribute**: select 2+ elements → the **Align** row appears (left/center/right/top/middle/bottom, distribute H/V).
- **Z-order**: the bottom bar's four buttons — bring to front / forward / backward / send to back.
- **Delete**: ⌫. **Undo/redo**: ⌘Z / ⌘⇧Z.
- **Clear board**: the *Clear* button (bottom-left of the palette).

---

## Connectors that stay attached

Draw an **arrow** (`A`) starting on one shape and ending on another and it
**binds** to both. Move either shape and the arrow re-routes to follow — your
diagram stays wired.

---

## Text

- **Free text**: pick `T` and click, or double-click empty canvas.
- **Label inside a shape**: double-click a rectangle/ellipse/diamond — the text
  centers and wraps to the shape.
- Choose any **font** and **size** in the inspector. 10 macOS fonts are bundled.

---

## Files, folders & links (Finder integration)

**Drag a file or folder from Finder onto the board** to link it. How a linked
node looks is set by **gear → File links**:

- **Preview** (default) — a card with the real **QuickLook thumbnail** (PDF page,
  doc preview, app icon), filename, and modified date; a red **Missing** badge if
  the file moves or is deleted.
- **Icon + name** — a compact 📄/📁 node.
- **Colored text** — a clean underlined link.

You can also add links from the palette **paperclip** menu: *Link File or Folder…*
and *Link URL…*

On a selected file/image node:

- **Space** — Quick Look (the native macOS preview panel).
- **Right-click** — Open · Quick Look · Reveal in Finder.
- **Double-click** — opens the file/URL.

> Note: Space pans the canvas normally, but Quick-Looks when a file/image node is selected.

**Images**: drag in an image file (or palette → image button) to place it; resize like any shape.

---

## Frames

Use **Frame** (`…` menu or `F`) to draw a labeled container. Anything drawn inside
or dragged into a frame becomes a member; **move the frame and its contents move
with it**. Frames sit behind their contents so children stay clickable.

---

## Sidebar: search, library & vault

The right-edge shelf (toolbar sidebar button; pin it open with the pin icon):

- **Search** (**⌘F**) — full-text search across every board, including code cells
  and links; click a hit to jump to it.
- **Library** — the bundled **System Design stencils** (servers, databases,
  queues, load balancers, clients…) plus your own: select elements and **save
  them as a stencil**, or import `.excalidrawlib` files.
- **Vault** — browse a connected Obsidian vault as a folder tree and drag notes
  onto the board as `obsidian://` links.

**Connect a vault**: menu-bar → *Connect Obsidian Vault…* (per board), then
*Insert Vault Note…* or drag from the sidebar.

---

## Charts, tables & QR codes

- **Paste data** (TSV/CSV) and a radial **chart wheel** appears: pick bar, line,
  hbar, step, scatter, or lollipop — or a table, or plain text. The result is
  real, editable hand-drawn elements, not an image.
- **QR codes**: right-click any linked element → *Create QR Code* drops a
  scannable QR image next to it.

---

## Boards (tabs)

The palette's tab bar manages multiple boards:

- **New**: the `+` button. **Switch**: click a tab.
- **Rename**: click the pencil (or right-click → Rename).
- **Reorder**: drag a tab.
- **Close**: the `×` (or right-click → Delete).
- **Export this board**: right-click a tab → *Export as PNG/SVG*.

Every board **autosaves** and persists on your desktop across relaunches.

---

## Import & export

- **Export**: **⌘E** opens a radial picker — **PNG** (raster), **SVG** (vector),
  standalone **HTML**, or **Jupyter notebook (.ipynb)**. Also in the menu-bar
  and by right-clicking a board tab.
- **Import** an `.excalidraw` file: drag it onto the board, menu-bar → *Open
  .excalidraw…*, or `open -a Whitespace file.excalidraw`. Everything reads/writes
  the **`.excalidraw`** format, so it round-trips with Excalidraw itself.
- **Notebooks**: gear → *Open Notebook (.ipynb)…* imports a Jupyter notebook as
  cells; *Export as Notebook…* writes one back.

---

## Live cells

Shapes that **run code**. A cell holds source in a chosen language; run it and the
output renders in a panel beneath the code.

**Create**: palette `…` menu → **Code Cell** → Shell / Python / JavaScript / Ruby.
A cell drops in with starter code.

**Edit**: double-click the cell to edit its source (a monospaced editor; full
copy/paste/undo). Click off to commit.

**Run**:

- **⌘↵** — run the selected cell.
- Click the green **▶** in the cell header.
- **⌘⇧↵** (or `…` → *Run Graph*) — run every cell in dependency order.

**Rich outputs**: cells don't just print text — **images (PNG), tables, and
HTML** render natively beneath the cell, with a Jupyter-style `[n]` execution
counter. **Test cells** (toolbar `…` → *Test Cell*) show a **PASS/FAIL** badge.
`…` → *Restart Kernels* resets the runtimes.

### Arrows as live pipes

Draw an **arrow from one cell to another** and it becomes a **live data pipe** —
a glowing animated connector. When the graph runs, the upstream cell's output is
piped into the downstream cell's **stdin**, and a **pulse travels the pipe** as
data passes. Move a cell and the pipe follows.

Reading the piped input downstream:

| Language | Read the input with |
|----------|---------------------|
| Shell | `"$IN"` |
| Python | `sys.stdin` |
| JavaScript (Node) | `require('fs').readFileSync(0,'utf8')` |
| Ruby | `$stdin.read` |

> Cells run your own code on your machine, only from an explicit Run action —
> never automatically on load.

A worked example ships in the repo: `--build-arch <dir>` writes a runnable
**Live-Architecture** `.excalidraw` (a tiered system diagram whose monitoring
cells compute p50/p95/error-rate and decide a health verdict).

---

## AI assistant

A built-in assistant that operates **every tool on the board** — ask it to draw,
diagram, chart, or reorganize, and it produces real, editable elements (not an
image). Press **⌘I** (or click the magic-crayon bubble) to summon a floating
Liquid Glass prompt; **Esc** or the ✕ closes it.

### Bring your own key

Open the prompt's **gear** and pick a provider. Your key is stored in the macOS
**Keychain** — never in plaintext, settings, or saved boards — and is only ever
sent to the provider you choose.

| Provider | Needs a key? | Notes |
|----------|--------------|-------|
| **Anthropic** | yes | Default model `claude-opus-4-8`; set any model id (e.g. `claude-sonnet-4-6` — cheaper). |
| **OpenAI-compatible** | yes | OpenAI, OpenRouter, Groq, LM Studio, … — any `…/v1` endpoint. |
| **Ollama (local)** | no | Points at `http://localhost:11434/v1`; set a model you've pulled (`ollama list`). Nothing leaves your machine. |
| **Custom** | optional | Any base URL, OpenAI- or Anthropic-protocol. |

### What it can do

- **Design, then draw.** It steps into the right role (architect, UX designer,
  analyst…), opens with a short design spec explaining its choices, then draws.
- **Uses the library.** It prefers the built-in [System Design stencils](#tools)
  over hand-drawn boxes, and reaches for charts, tables, and code cells when they
  fit.
- **Connected diagrams in one shot.** It draws all shapes and their bound arrows
  in a single step, choosing straight / curved / elbow connectors deliberately.
- **Your notes for context.** When you reference your own projects or notes, it
  searches your `~/Notes` Obsidian vault (routed to the relevant folder, not
  ingested wholesale) and grounds the diagram in what it finds.
- **Edit a selection.** Select elements (click or marquee), **right-click → Ask
  AI About This…**, and your prompt is scoped to exactly those elements.

While it works, the prompt shows a morphing-shape loading glyph and a live status;
the reply appears above the prompt as formatted Markdown, with a per-run token
count so you can see cost. It keeps a short memory of the last couple of exchanges
(so "make it bigger" works) — the 🗑 clears it.

> The assistant only reads your vault and only calls the provider you configured.
> With a local Ollama model, no data leaves your machine.

---

## Settings (palette gear)

- **When idle / When editing** — board backdrop: transparent · light wash · solid white.
- **When hidden (⌥⌘W)** — *Stay on wallpaper* (drawings remain on the desktop) or
  *Hide everything* (⌥⌘W clears the canvas to a clean desktop; ⌥⌘W brings it back).
- **Link color** and **File links** style (preview/icon/text).
- **Keyboard Shortcuts…** — remap the Edit-Mode and palette hotkeys.

---

## Keyboard shortcuts

| Shortcut | Action |
|----------|--------|
| ⌥⌘W ⚙ | Toggle Edit Mode (show/hide the board) |
| ⌥⌘Q ⚙ | Show/hide the tool palette |
| ⌘I | Summon / dismiss the AI assistant |
| `V H R O D A L P T E` / `F K Q` | Select tools |
| ⌘S ⚙ / ⌘T ⚙ | Save now / New board |
| ⌘F | Search all boards (sidebar) |
| ⌘E | Export picker (PNG / SVG / HTML / ipynb) |
| ⌘K / **/** | Link a URL / file-link search |
| ⌘G / ⌘⇧G | Group / ungroup |
| ⌘A | Select all |
| ⌘C / ⌘X / ⌘V | Copy / cut / paste |
| ⌘Z / ⌘⇧Z | Undo / redo |
| ⌫ | Delete selection |
| ← → ↑ ↓ / ⇧-arrows | Nudge selection 1pt / 10pt |
| ⌥-arrows | Pan the canvas |
| ⇧1 / ⌘0 / ⌘+ / ⌘− | Zoom to fit / reset / in / out |
| Space (hold) | Pan — or Quick Look a selected file/image node |
| ⌘-scroll / pinch | Zoom |
| ⌘↵ | Run the selected cell |
| ⌘⇧↵ | Run the whole cell graph |
| ↵ | Edit selected element's text |
| Esc | Deselect |
| ? | This cheat sheet, in-app |

⚙ = remappable via gear → *Configure Hotkeys…*

---

## Dev / verification harnesses

Headless flags for rendering and tests (used in development):

- `--export-test <dir>` — render a sample scene to PNG/SVG.
- `--run-cell-test <dir>` — execute sample cells and render them.
- `--build-arch <dir>` — generate the Live-Architecture `.excalidraw` + preview.
- `--test-agent-tools <png>` — run scripted AI tool calls through the real board
  executor and render the result (no network).
- `--test-agent-live <model> <png>` — full end-to-end against a local Ollama
  model: real tool-use loop, real executor, rendered board.

See [`docs/LIVE_CELLS_PLAN.md`](LIVE_CELLS_PLAN.md) for the live-cells roadmap.

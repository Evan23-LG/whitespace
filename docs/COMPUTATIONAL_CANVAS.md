# The Computational Canvas — Master Spec

> Status: **vision / not started.** This is the umbrella product spec for turning
> Whitespace into a *living, computing* canvas. It sits above two existing
> engine-level plans and assumes their vocabulary:
> - [`LIVE_CELLS_PLAN.md`](LIVE_CELLS_PLAN.md) — cells, pipe-arrows, reactive recompute, data→chart (Phases 1–5).
> - [`plans/executable-notebook.md`](plans/executable-notebook.md) — Excalidraw + Jupyter: kernels, typed edges, MIME, LLM/agent cells.
>
> Those two are the **execution engine**. This doc is the **product**: everything a
> user needs for the board to become a self-updating instrument, not a diagram.

## 1. Thesis

Every other infinite canvas is inert — it draws, it doesn't *compute*. Whitespace
already runs code (`CellRunner`), holds state across cells (`KernelSession`), and
renders rich output (`KernelResult.mimeType`: `image/png` | `table` | `text/html`).
The leap: make the whole board a **reactive dataflow** — values flow along the
arrows you draw, controls drive them, outputs render in place, and the board keeps
itself current. "A whiteboard that thinks."

Three things no competitor has together, and all three converge here:
1. **It computes** — cells, kernels, charts, tables.
2. **It's a native layer over the OS** — read files, run shells, watch folders, hit the network with real credentials.
3. **Agents can drive it** — MCP already lets external models operate the board.

The computational canvas is where those three stop being separate features and
become one instrument.

## 2. What exists today (the substrate)

| Piece | File | State |
|---|---|---|
| One-shot exec (shell/python/js/ruby, 60s watchdog, `$IN`/stdin) | `Compute/CellRunner.swift` | ✅ |
| Persistent kernels (shared namespace, marker protocol, MIME out, crash recovery, job queue) | `Compute/KernelSession.swift`, `Kernels` | ✅ |
| Topological run-graph over arrow bindings (pipes) | `CanvasView.swift` (`runGraph`/`topoSort`) | ✅ |
| Chart generation | `Model/Charts.swift` (`ChartMaker`) | ✅ |
| Table generation | `Model/TableMaker.swift` | ✅ |
| Cell / table / chart rendering | `Render/ElementRenderer.swift` | ✅ (cell), partial (table/chart) |
| Vault read (Obsidian) | `AI/NotesVault.swift` | ✅ |
| Agent tools incl. `run_cell`/`run_graph`/`create_chart`/`create_table` | `AI/BoardTools.swift` | ✅ |
| MCP server (withholds `run_cell`/`run_graph` from external clients) | `AI/MCPServer.swift` | ✅ |
| `.ipynb` import/export (round-trips lang, kind, exec count, outputs incl. image/error) | `Compute/Notebook.swift` | ✅ (menu-invoked; **linear** layout) |
| File drag-and-drop onto canvas | `Canvas/CanvasView.swift` (`performDragOperation`) | ✅ (routes `.excalidraw`/images/links — **not `.ipynb` → import yet**) |

The engine is ~⅓ built. This spec is the other ⅔ — the parts that make it a product.

## 3. Core model — the reactive dataflow

The board is a **dependency graph** of *values*. A value is produced by a node
(cell, data source, control, formula) and consumed by others along bindings. The
graph re-evaluates its **dirty subgraph** whenever an input changes.

### 3.1 Node kinds (element `type` extensions, decoded leniently as today)

- `cell` — source code + `cellLanguage` + `cellOutput` (exists). Gains: `execCount`, `status` (idle/running/ok/error/stale), `mode` (dataflow | session), `sessionId`.
- `data` — a connector (file / http / sql / vault / clipboard / shell). Produces a typed value (table/json/text/bytes/image).
- `control` — an interactive input (slider / number / text / dropdown / toggle / date / color). Its current value is a named variable other nodes reference.
- `formula` — a spreadsheet-style expression (`=SUM(sales.revenue)`), for non-coders. No interpreter needed.
- `chart` — a visualization bound to a table/value.
- `table` — a data grid bound to a value or editable in place.
- `view` — a read-only display of any value (number, sparkline, badge, image, HTML) — the "metric card" primitive.
- `param` — a named constant/secret reference.

### 3.2 Typed edges (bindings evolve)

Today arrows carry raw stdout→stdin. Evolve to **typed payloads**: `text`,
`json`, `table` (columns+rows), `bytes`, `image`, `error`. Each edge knows its
type so downstream nodes can validate and so reactive re-run is precise. Edge
label optionally names the binding (`sales`, `df`, `x`) so downstream code/formulas
reference it by name, not just positional stdin.

### 3.3 Evaluation semantics

- **Dirty propagation.** Editing a node or moving a control marks it + all
  transitive downstream nodes `stale`. `Compute/DataFlow.swift` (new) topo-sorts
  the dirty subgraph and evaluates in order; cycles are detected and flagged.
- **Push vs. pull.** Default *push* (change ripples forward automatically, debounced
  ~250ms). A node can opt into *manual* (only runs on ▶) for expensive/side-effecting
  work — shown with a distinct badge.
- **Memoization.** A node's output is cached keyed by (source hash + input value
  hashes + connector fingerprint). Unchanged inputs → no recompute. This is what
  makes a 100-node board feel instant.
- **Partial failure.** A failed node yields an `error` value; downstream nodes show
  "blocked upstream" rather than running against garbage.
- **Explicit edges, not inferred dependencies (deliberate divergence).** Marimo and
  Observable *statically parse* each cell's variable defs/refs to synthesize the DAG,
  and consequently mis-react on mutation — the "Rex" benchmark (Zheng et al., Brown,
  arXiv:2511.21994) documents all three major reactive notebooks (Marimo, Observable,
  IPyflow) under- or over-reacting. Whitespace's DAG is instead the arrows the user
  *draws*: dependencies are **declared, not discovered**, which sidesteps the entire
  mutation/under-reaction failure class. The inverse risk is ours — a user can
  reference upstream data without wiring the edge and get staleness the graph can't
  see. *Mitigation:* a static-analysis **linter** (borrow Marimo's technique even
  though edges stay explicit) that flags "cell reads `sales` but has no incoming
  binding from it."

## 4. Pillars (the build surface)

### 4.1 Data connectors (`data` nodes) — *the biggest single unlock*

A whiteboard that can only run `print()` isn't a dashboard. Connectors turn the
board into an instrument fed by real data. Each is a `data` node producing a typed
value, with a small inspector for config, refresh policy, and auth.

- **File** — CSV / TSV / JSON / NDJSON / Parquet / XLSX → `table`. Drag-drop a file
  onto the board creates one. Watch-file option (re-emit on change).
- **SQLite / DuckDB** — a query box → `table`. DuckDB gives real analytical SQL over
  CSV/Parquet locally with no server. (Bundle or shell out to `duckdb`.)
- **HTTP / REST** — URL + method + headers + body; JSON path extractor → `table`/`json`.
  Secrets via `param` nodes (never inlined).
- **Shell** — a command whose stdout is captured/parsed. (Already have the runner.)
- **Vault** — `search_notes`/`read_note` as a node: query your Obsidian vault, get
  matching notes/frontmatter as a table. (Plumbing exists in `NotesVault`.)
- **Clipboard / selection** — "grab whatever's on the clipboard" as a value; pairs
  with the desktop-capture story.
- **System** — battery, calendar (EventKit), reminders, screen-time, now-playing,
  git status of a repo path, `gh`/API pulls. macOS-native sources a web app can't reach.
- **Later:** Postgres/MySQL, S3, Google Sheets, generic OAuth connectors (Pro).

Connector registry is pluggable (`Compute/Connectors/*`), each conforming to a
`DataConnector` protocol: `fetch() -> TypedValue`, `configView`, `refreshPolicy`,
`fingerprint()` (for cache invalidation).

### 4.2 Interactive controls (`control` nodes)

First-class canvas widgets that *drive* the graph — the difference between a
picture of a model and a model you can turn the knobs on.

- Slider, number stepper, text field, dropdown/select, multi-select, toggle,
  segmented, date picker, date-range, color, file-picker.
- Each has a **name** (its variable) and a **current value**; changing it marks
  downstream stale → live recompute. This makes "what-if" the default interaction:
  drag a slider, watch the whole board update.
- Controls are real Whitespace elements (movable, styleable, hand-drawn skin) — not
  a separate inspector panel. A board becomes a bespoke tool.
- **Bindings both ways:** a `view` can write back to a `control` (e.g. a computed
  "optimal price" pushes the slider) for solver-style loops (opt-in, cycle-guarded).

### 4.3 Rich outputs

Extend `KernelResult` MIME rendering into canvas-native display nodes:

- **Charts** — bar/line/area/scatter/hbar/step/lollipop/pie (reuse `ChartMaker` +
  the chart wheel). Bound to a table/value; restyle with the hand-drawn look.
  Interactive: hover readouts, brush-to-filter that emits a value downstream.
- **Tables** — sortable/filterable grid; inline sparkline columns; conditional
  formatting; editable cells that emit changes back into the graph.
- **Views / metric cards** — a single number, delta, sparkline, gauge, badge,
  progress, status dot. The "one big number" primitive for dashboards.
- **Image / plot** — `image/png` from matplotlib/plotly/etc. rendered in place.
- **HTML** — sandboxed `text/html` fragment (already a MIME type) for anything custom.
- **Map** — MapKit node bound to a table with lat/lon columns (native, free).
- **Diagram output** — a cell can *emit shapes*: return a graph spec and it draws
  real Whitespace nodes/arrows (the agent already does this via `BoardTools`).
  Closes the loop: compute → diagram, not just compute → chart.

### 4.4 The formula layer (no-code)

Not everyone writes Python. A `formula` node is a spreadsheet-grade expression
engine (`Compute/Formula.swift`, new) referencing other nodes by name:

- `=SUM(sales.revenue)`, `=sales WHERE region="West"`, `=A * (1 + growth)`,
  `=LOOKUP(...)`, date math, string ops, `IF`, aggregates over tables.
- References are live: edit upstream → formula recomputes. This is the on-ramp that
  makes the canvas a *spreadsheet you can draw on* for the 90% who won't open a kernel.
- Same evaluator powers chart/table "quick transforms" (filter/group/sort) without code.

### 4.5 Scheduling & refresh (what makes it *live*)

A dashboard that only updates when you press ▶ isn't alive. Per-node refresh policy:

- **Manual** (▶ only), **on-open** (recompute when the board is opened),
  **on-focus**, **interval** (every N s/min/hour), **watch-file/folder**,
  **on-webhook** (a local endpoint fires a node), **on-upstream** (reactive default).
- A board-level "auto-refresh" master toggle + visible "last updated 2m ago" stamps.
- Background refresh while the board is closed? Opt-in, menu-bar-app friendly (we're
  already a resident process): a board can keep a metric warm and badge the menu bar
  when a threshold trips ("build failed", "revenue crossed X"). This is a genuine
  standalone-app superpower.

### 4.6 Kernels, runtime & environments

Builds on `KernelSession`. Product-level needs:

- **Per-board / per-session kernels** with shared namespace + exec counts + status
  (`[3]:` Jupyter-style), Restart / Interrupt / Run-all.
- **Environment management** — pick the interpreter (system python3, a venv,
  a `uv`/conda env, a repo's `.venv`), see what's available, install packages with
  consent. A board declares its env so it's reproducible.
- **Package pre-flight** — if a cell imports `pandas` and it's missing, offer to
  install into the chosen env rather than erroring.
- **Secrets** — `param`/secret nodes resolve from Keychain (`KeychainStore` exists),
  never persisted in the `.excalidraw` JSON, never sent to external MCP clients.

### 4.7 AI authoring & assistance (the accelerant)

The agent already draws and runs cells. For the computational canvas specifically:

- **"Build me a dashboard for X"** → agent drops connectors + controls + charts +
  layout, wired and running. This is the headline demo.
- **Natural-language cell** — a cell whose "source" is English; the agent compiles it
  to code (or a formula) you can inspect/edit. Lowers the floor to zero.
- **Explain / debug** — select a red node → "why did this fail?"; select a chart →
  "what's the trend?" The board's live values are context the agent can read.
- **Data → chart suggestion** — drop a CSV, agent proposes the 3 most useful views.
- **Proposal preview** before applying (parity with the AI-diff idea from the review).

### 4.8 MCP exposure of live values (the moat, extended)

External agents (Claude Code, Desktop, Cursor) already operate the board over MCP.
For the computational canvas, expose **read + trigger**, carefully:

- `read_value(node)` — get a node's current typed value (a metric, a table).
- `set_control(name, value)` — turn a knob and let the board recompute.
- `refresh(node)` / `run_graph` — trigger recompute (currently withheld — gate behind
  explicit per-board opt-in + the loopback/token model already in `MCPServer`).
- **Still never** expose arbitrary code exec to external clients (keep `run_cell`
  withheld). External agents drive *declared* controls and read *published* values —
  a safe surface. This lets an agent use your board as a live tool: "check the deploy
  dashboard, and if error-rate > 2% set the rollback toggle."

### 4.9 Persistence, caching & reproducibility

- **Computed-state snapshot** — a board saves its last-good outputs alongside the
  graph, so it opens showing data instantly (and works offline / when a source is
  down), then refreshes per policy. Store in a sidecar, not the shareable `.excalidraw`.
- **Deterministic replay** — record inputs + env so a board recomputes identically
  later; a "frozen" export bakes values in (great for sharing via the HTML export,
  which already embeds the scene).
- **Cache store** — content-addressed by node fingerprint; bounded, evictable.

### 4.10 Notebook ingestion — the `.ipynb` bridge (a wedge, mostly built)

You can already bring a real Jupyter notebook onto the board — `Notebook.importIPYNB`
turns its code cells into `cell` nodes, preserving language, cell kind, execution count,
and outputs (stream text, `image/png`, error tracebacks → `cellFailed`), and exports back
out. This is a genuine adoption wedge: *"drop your existing notebook on the desktop and it
becomes a spatial, runnable board."* Two things make it sing:

- **Drag-in as the primary gesture.** Today import is menu-invoked (**Open Notebook…**),
  and the canvas's `performDragOperation` sends unknown extensions to `addLink` — so a
  dragged `.ipynb` currently becomes a *link*, not an import. **Close the gap:** in
  `performDragOperation`, route `ext == "ipynb"` (and `.json` that parses as nbformat) to
  `Notebook.importIPYNB` at the drop point. Small change, big "whoa" — drag a notebook from
  Finder, watch it unfold into nodes. (This is the "you can drag notebooks in" promise.)
- **Linear → spatial, not just linear.** Import stacks cells vertically (`y += 220`) — a
  faithful but un-spatial default. Offer a **layout-on-import**: chain cells with pipe
  arrows in run order (a ready-made dataflow), or a light auto-arrange, so the notebook
  arrives as a *graph*, not a column. Keep "as a stack" as the literal option.

Round-trips both ways, so a board with cells exports as a `.ipynb` a colleague opens in
Jupyter — the interop half of "feels like the tools you already use." (Engine plan P5 in
`plans/executable-notebook.md` tracks the deeper `.ipynb` ↔ spatial mapping.)

### 4.11 Templates & starters (speed = not starting blank)

Ship a gallery of runnable boards: personal metrics dashboard, repo/CI health,
CSV explorer, SQL scratchpad, API monitor, budget/finance model, experiment
tracker, "system design that runs" (architecture + integration-test cells). Each is
a real board users clone and retarget — the fastest proof that the canvas computes.

## 5. UI & interaction design

### 5.0 North star — Jupyter's legibility, Whitespace's spatiality

The design job is to keep the *trust* of a notebook while shedding its linearity. We
borrow Jupyter's **execution grammar** (the things that make a notebook legible and
believable) and reinvent its **layout** (the thing that makes it rigid and error-prone).

| Borrow from Jupyter (keep the grammar) | Reinvent as Whitespace (own thing) |
|---|---|
| Execution count `[3]` / `[*]` running | Spatial nodes placed anywhere, not a scroll |
| In / Out separation (source vs. result) | The **wires are the dependencies** — order is visible, not implied by position |
| Kernel status (idle/busy, restart/interrupt) | Reactive: change a control → downstream reruns; no "did I run cells in order?" |
| Rich MIME output rendered inline | Hand-drawn paper skin, not a gray IDE; output can be a separate wired node |
| Shift+Enter run; monospaced code | Command/edit modes mapped to select/double-click; ⌘K quick-add |
| Markdown/code cell types | A node *taxonomy* (cell/data/control/chart/formula/view) sharing one gutter grammar |

The tension to hold: **legible enough that people trust the results, spatial enough that
it's obviously not just Jupyter-in-a-window.** Every node wears the same status grammar so
the board reads as one instrument; every node kind has its own body so the board reads as
a diagram, not a list.

### 5.1 The node — one shared anatomy

Every runnable/producing node is a hand-drawn card with three bands. This shared grammar
is what makes 40 mixed nodes feel like one system.

1. **Gutter (header strip).** Left→right: **execution count** `[3]` (monospace, in
   brackets; `[*]` with a spinner while running) · **kind/lang chip** (`py`, `sh`,
   `file`, `slider`, `bar`) · **status dot** (idle grey / running amber pulse / ok green /
   error red / stale hollow) · then right-aligned: **mode chip** (`session` | `dataflow` |
   `manual`) and the **▶ run** glyph. The gutter is the Jupyter DNA, spatialized.
2. **Body.** Kind-specific (source editor, connector config, control widget, viz). See 5.2.
3. **Out band.** Collapsible, dashed divider above it, labelled `Out [3]` — renders the
   MIME bundle (text / table peek / sparkline / image / error). A node whose *purpose* is
   output (chart/view) is all Out-band and no gutter clutter.

**Ports.** Small ink circles on the card edge where wires attach — inputs on the left/top,
output on the right/bottom. Each port carries the typed-payload chip (`table`, `json`,
`text`, `image`). Ports are the spatial evolution of Jupyter's In/Out — the "In" is now a
wire you can see and reroute.

### 5.2 Node-kind skins (shared gutter, distinct body)

- **`cell` (code).** Monospaced, syntax-lit source; ⌘↵ runs. Out-band shows the result.
  The canonical Jupyter cell, hand-drawn. Mode chip toggles session (shared kernel) vs.
  dataflow (pure pipe).
- **`data` (connector).** Source icon + name (`sales.csv`), a 2-row table peek, and a
  refresh stamp (`watch · updated 2m ago`). Output port only.
- **`control`.** The actual widget *is* the body — a hand-drawn slider/stepper/dropdown/
  toggle — with its variable name shown as `growth = 0.12`. No code. Output port carries
  the live value. This is the "turn the knob, board updates" surface.
- **`chart` / `table` / `view`.** Output-forward: minimal gutter, big body. `view` is the
  metric-card primitive (one number + delta + sparkline). Input port only.
- **`formula`.** A small `=` tile: the expression as its body, result inline. The no-code
  node.
- **`param` / secret.** A tiny keyed chip; secret values shown as `••••` (Keychain-backed).

### 5.3 Wires — the dependency graph you can see

- **Typed.** Each wire shows a payload chip mid-span; color by state (ink = ok, amber =
  stale, red = upstream error).
- **Alive.** A subtle dash-march animates *while data flows*; settles when idle. This is
  the single strongest "it's computing" signal — restrained, not a light show.
- **Named.** A wire can carry a binding name (`growth`, `sales`) so downstream code/formula
  reference it by name, not positional stdin. The name rides the chip.
- **Drawn, not inferred.** Dependencies are the arrows the user draws (see §3.3) — the wire
  *is* the contract, which is exactly why the board is more legible than a notebook's hidden
  run-order.

### 5.4 Canvas-level chrome

- **Executable badge.** A board with runnable nodes shows a persistent `⚡ executable` badge
  (top-left of the board) — you always know a board can run code (security-legible, §6).
- **Kernel HUD.** A quiet strip (in/near the existing top toolbar): live kernels + busy/idle
  dot + **Restart** / **Interrupt** / **Run all** / **Run graph**. Jupyter's kernel bar,
  Whitespace-styled.
- **Tool row.** The existing toolbar gains a compute cluster: Cell · Data · Control · Chart ·
  Formula. Drop a node like any shape.
- **Freshness.** Board shows "last refreshed" and an auto-refresh master toggle (§4.5).

### 5.5 States & motion (the whole vocabulary)

idle (neutral) · **running** (amber gutter pulse + `[*]` + spinner) · **ok** (green dot,
brief settle) · **error** (red tint on the card + traceback in Out band) · **stale** (dashed
halo + "inputs changed — rerun", from dirty-propagation §3.3). Motion is minimal and
diegetic — pulses and dash-marches that mean "work is happening," never decorative.

### 5.6 Interaction grammar (fast, Jupyter-flavored)

- **Command vs. edit mode.** Select a node = command (arrow-move, delete, run); double-click
  = edit its body (source/config/value). Mirrors Jupyter's modal feel using Whitespace's
  existing selection model — no new concept to learn.
- **Keyboard.** ⌘↵ run node · ⇧⌘↵ run graph/downstream · ⌥⌘↵ run all · a node-tool row ·
  ⌘K quick-add ("add slider named growth", "add python cell", "chart the selection").
- **Direct wiring.** Drag from a port to another node to bind; the payload type validates on
  drop (red if incompatible).
- **Drag to ingest.** Drop a file on the board and it becomes the right node: `.csv`/data →
  a `data` connector, `.ipynb` → an unfolded set of `cell` nodes (§4.10), image → an image,
  `.excalidraw` → opens. The drop point is where it lands. Dragging a notebook in is the
  fastest on-ramp from "I already have this" to "now it's a living board."

### 5.7 Progressive disclosure — one board, two audiences

Every node collapses to just its **Out band** (dashboard mode: a wall of charts/metrics, no
code visible) or expands to show its **source/config** (notebook mode: full transparency).
A single board is a live dashboard for a viewer and an editable notebook for its author —
the collapse state is per-node and saved. This is how the same artifact serves "show me the
numbers" and "show me how it works."

### 5.8 Presentation mode

Frames-as-slides walk a live dashboard; controls still work mid-present (drag the slider
while presenting). The board is the deck.

---

### 5.9 Generation prompt (build/iterate the UI from this)

> Use this as a self-contained brief to render or implement the node UI — hand it to a
> frontend/design pass, or prototype it as HTML before porting to `ElementRenderer` /
> AppKit. It encodes the visual language so output stays on-brand.
>
> **Brief:** Design the on-canvas nodes for Whitespace's computational canvas — a native
> macOS, hand-drawn (Excalidraw-style) infinite whiteboard that computes. Nodes must feel
> like Jupyter cells (legible execution: an execution count `[N]`, a kernel/status
> indicator, an In source region and an Out result region, a ▶ run affordance, monospaced
> code) **but rendered as hand-drawn paper cards wired together by dataflow arrows**, not a
> vertical notebook. It must read as a diagram of a running system, not an IDE.
>
> **Visual language (match exactly):**
> - Ink/stroke `#2b2b30`, sketch borders 2–2.5px with slightly irregular per-corner radii
>   (e.g. `8px 5px 7px 5px`) and a tiny rotation (±0.4–1.2°). Dot-grid canvas background.
> - Accent purple `#6965db` (deep `#534ab7`) for exec counts, language chips, active state.
> - Paper fills: white `#fff` and tints — yellow `#fff9db`, violet `#f3f0ff`, green
>   `#ebfbee`, blue `#e7f5ff`. Pastel data fills: blue `#a5d8ff`, green `#b2f2bb`, red
>   `#ffc9c9`, yellow `#ffec99`, violet `#d0bfff`.
> - Hand-drawn display font for labels; **monospace** for code, values, exec counts, and
>   payload chips. Status dots: idle grey, running amber (pulse), ok green, error red.
> - Wires: ink strokes, a payload-type chip mid-span (`table`/`json`/`text`), dashed
>   dash-march animation only while data flows; ink circle ports on card edges.
>
> **Produce, sharing one gutter grammar (`[N]` · kind/lang chip · status dot · mode chip ·
> ▶):** (1) a **code cell** (gutter, monospaced source, dashed `Out [N]` band with a result);
> (2) a **data/connector** node (source icon, name, 2-row table peek, refresh stamp);
> (3) a **control** node whose body is a real slider/dropdown/toggle with a `name = value`
> tag; (4) a **chart** and a **metric `view`** (output-forward, minimal gutter); (5) a
> **formula `=`** tile. Show all five wired into one small scene, with typed wires and edge
> chips, on a dot-grid board carrying an `⚡ executable` badge. Show each node's five states:
> idle / running (`[*]` + amber pulse) / ok / error (red tint + traceback) / stale (dashed
> halo). Deliver as self-contained HTML/CSS/SVG (no external deps) so it can be reviewed in a
> browser and then translated to `ElementRenderer` drawing code.

## 6. Execution, trust & sandboxing (running code is the risk)

### 6.0 The trust boundary is the *document*, not the language

The wrong question is "is a cell sandboxed to the app?" The right question is **"who
wrote this code, and does it run unattended?"** Two axes define the whole model:

- **Authored by the user, run by a human ▶** → trusted. Runs as the user, full reach.
  This is the notebook's entire point and must stay frictionless.
- **Authored by an agent, or imported in someone else's board, or run on a timer** →
  **untrusted payload**, and must be isolated regardless of language.

### 6.1 Current reality (verified) — intentionally NOT sandboxed

State it plainly so nobody assumes confinement that doesn't exist:

- **The app is not App-Sandboxed by design.** There is no `.entitlements` file;
  `codesign -d --entitlements -` on the built `Whitespace.app` returns none. It ships
  Developer-ID-notarized outside the Mac App Store, so there is no OS sandbox to inherit.
- **Cells run as the logged-in user with full privileges.** `CellRunner` /
  `KernelSession` spawn real subprocesses (`/usr/bin/python3`, `node`, `ruby`,
  `/bin/zsh`) and pass `ProcessInfo.processInfo.environment` — the user's **entire**
  shell env, filesystem, and network. The only guardrails today are the 60s watchdog
  and output truncation.
- **This is correct for trusted boards, and deliberate.** A dashboard that can't read
  your CSV, query your local DB, `import pandas`, or hit an API with your credentials is
  useless. Every notebook (Jupyter, Observable, marimo) runs at user privilege for this
  reason. **Full App Sandbox is actively incompatible** with the feature: it blocks
  spawning arbitrary interpreters, so adopting it would require a bundled runtime or an
  XPC helper and would break "use my own python/packages." We are not doing that.

So "sandboxed to the Whitespace environment" is *false today and intentionally so* for
user-authored, human-run cells. Confinement is added **only** for the untrusted axis.

### 6.2 Sandboxing gates agent/auto-run — it is a prerequisite, not polish

The moment **CC-8** (agent writes cells) meets **CC-6** (interval / watch refresh), the
board runs *machine-generated code on a timer, as the user*. From that point agent-
authored and imported-board code is a hostile input needing WASM/microVM-class
isolation, not the honor system. Therefore:

- A **WASM tier** (Pyodide for Python, QuickJS for JS) or an OS **`sandbox-exec`
  (Seatbelt) profile** is a **hard prerequisite for shipping CC-8 and CC-9**, not a
  later hardening pass. No agent-authored cell and no unattended refresh runs outside a
  sandbox tier.
- Human-pressed ▶ on hand-written cells keeps today's run-as-user model unchanged.

### 6.3 Sandbox tiers (opt-in confinement for the untrusted axis)

Ordered lightest → strongest; a board/cell declares the minimum tier it needs:

1. **Tier 0 — run as user** (today). Trusted, human-run, self-authored cells. Full reach.
2. **Tier 1 — `sandbox-exec` profile.** Wrap the spawned process in a Seatbelt profile:
   per-board "no network", "read-only fs except a scratch dir", deny-by-default. Lightest
   real OS confinement; works now (CLI is technically deprecated by Apple but functional).
3. **Tier 2 — WASM runtime.** Pyodide / QuickJS in-process: no host fs or network unless
   explicitly granted, memory/time-capped. The default for **agent-authored** cells and
   **shared/imported** boards. Cost: not every package works under Pyodide — surface that.
4. **Tier 3 — restricted env / microVM.** Stripped environment, scratch-only fs, no
   network, for "run this stranger's board safely." Heaviest; reserve for explicit
   "safe-run untrusted board" flows.

Reproducibility aside: a **bundled/pinned runtime** (`uv` or a shipped python) is *not*
isolation but controls the interpreter and makes a board's env declarable — worth doing
alongside Tier 1.

### 6.4 Standing rules (all tiers)

- **Never execute on load.** Only explicit ▶ / Run-graph / a refresh policy the user
  armed. The **executable badge** is always visible on boards with runnable nodes.
- **Workspace-trust prompt** on first run of a board the user did not author ("this
  board runs code — review before running"), VS Code–style; trust is remembered per board.
- **Secrets isolation.** Keychain-backed `param` nodes (`KeychainStore` exists); never in
  the document JSON, never handed to external MCP clients, redacted in exports.
- **External MCP stays read + declared-control only** — no arbitrary exec, ever (preserve
  the current `MCPServer.withheld` posture). External agents turn *declared* knobs and
  read *published* values; they never run code on the host.
- **Resource limits everywhere** — the existing 60s watchdog + output truncation apply in
  all tiers; sandboxed tiers add memory and network caps.

## 7. Performance model

- Memoized, content-addressed node cache → only the dirty subgraph recomputes.
- Debounced control input (~250ms) so dragging a slider doesn't thrash kernels.
- Off-main execution (already the case); results marshalled to main to render.
- Virtualized rendering of large tables; downsampled charts above N points.
- Kernel warm-pool for the board's declared languages; lazy-start on first run.
- Hard caps: output truncation, max rows rendered, per-node timeout, max concurrent
  running nodes.

## 8. Data-model changes (summary)

`Element` (lenient Whitespace extension to the Excalidraw schema) gains:
`execCount`, `status`, `cellMode`, `sessionId`, `connectorKind` + `connectorConfig`
(JSON), `controlKind` + `controlValue` + `varName`, `formulaSource`, `refreshPolicy`,
`valueType`, `outputMime`. Edge/binding gains `payloadType` + optional `bindingName`.
Computed outputs + cache live in a **sidecar** file (not the shareable document).
Everything round-trips through save/load; unknown fields ignored by vanilla Excalidraw.

## 9. Phasing (ship value early, don't boil the ocean)

Engine phases (P1–P5) come from `plans/executable-notebook.md` (kernels, typed edges,
MIME, agents, ipynb). This product ships in slices *on top*:

- **CC-1 — Reactive core.** `DataFlow.swift`: typed edges, dirty propagation,
  memoized recompute, cycle guard. Turns run-graph into true reactivity. *(Depends on engine P1.)*
- **CC-2 — Data in.** File + SQLite/DuckDB + Shell connectors → `table`; drag-drop a
  CSV to a chart in 3 clicks. *The "it's a dashboard now" moment.*
- **CC-3 — Controls + views.** Slider/dropdown/toggle/number + metric-card `view`.
  What-if interaction; the board becomes a tool. *(Highest wow-per-effort.)*
- **CC-4 — Rich viz.** Interactive charts/tables, map node, diagram-output cells.
- **CC-5 — Formula layer.** No-code `=` expressions; on-ramp for non-programmers.
- **CC-6 — Live.** Refresh policies (interval/watch/on-open), background refresh +
  menu-bar alerts, computed-state snapshots (offline/instant open).
- **CC-7 — Connectors+.** HTTP/REST, Vault, System (calendar/git/gh), secrets via Keychain.
- **CC-S — Sandbox tier (§6).** `sandbox-exec` and/or WASM (Pyodide/QuickJS) confinement +
  workspace-trust prompt + executable badge. **Hard prerequisite for CC-8 and CC-9** —
  the first time code is agent-authored or runs unattended, it must be isolated. Not a
  later polish pass; it ships *before* CC-8/CC-9, not after.
- **CC-8 — AI authoring.** "Build me a dashboard", NL cells, explain/debug, proposal
  preview. *Agent-authored cells execute only under the CC-S sandbox tier.*
- **CC-9 — MCP live values.** `read_value`/`set_control`/`refresh` behind per-board
  opt-in. *Read + declared-control only; still never arbitrary exec to external clients.*
- **CC-10 — Templates + presentation + sharing (HTML export bakes live values) + trust polish.**

**If forced to a minimum lovable slice:** CC-1 + CC-2 + CC-3 = a board where you drop
a CSV, wire a chart, and drag a slider to explore it, live. That alone is a product no
other canvas has.

## 10. Open questions / risks

- **DuckDB dependency** — bundle vs. shell-out vs. optional. (Leaning: optional,
  detect like `CellRunner.which`.)
- **How opinionated is the formula language?** Reuse an existing expr lib vs. roll our own.
- **Background execution & battery** — resident refresh is a superpower and a footgun;
  needs strict caps + clear UI.
- **Sandbox depth** — *resolved in §6:* run-as-user stays for trusted human-run cells
  (App Sandbox is intentionally off); Tier-1 `sandbox-exec` / Tier-2 WASM gates agent-
  authored + unattended + imported-board code, and is a prerequisite for CC-8/CC-9. Open
  sub-question: `sandbox-exec` (deprecated CLI, works) vs. WASM (package-coverage gaps) as
  the first tier to build.
- **Where do computed values live** so sharing (HTML export) stays safe and portable.
- **Scope discipline** — this can swallow the roadmap; CC-1→3 must stand alone and ship.

## 11. Prior art & external validation

An independent landscape/architecture study ("The Live-Computation Canvas," Jul 2026)
was commissioned against this space without reference to this spec. It converges on the
same core bet almost verbatim — useful as external validation, and it sharpens two gaps.

**It ratifies the thesis.** Its headline finding: *no shipping product combines (a) a
true infinite canvas, (b) reactive dataflow along edges, (c) local-first native compute,
and (d) agents as first-class objects* — the exact four-way fusion of §1. tldraw's
"computer" is the nearest prior art but is cloud-only, closed-source, LLM-only, and not
a real analyst tool; Marimo has the reactive DAG but no canvas; Observable is
browser/JS; ComfyUI has the node graph but is diffusion-locked. The whitespace is the fusion.

**Where the research independently matches this spec:**
- Memoized, content-addressed, dirty-subgraph recompute (§3.3/§7) ⇄ ComfyUI `IS_CHANGED`
  caching + tldraw's `signia` lazy cached computeds.
- Typed edges with named bindings (§3.2) ⇄ TouchDesigner's typed-wire lesson.
- DuckDB as the fastest wedge (§4.1) ⇄ its Concept 3 ("DuckDB as the spine… fastest
  path to a paying user").
- Three-layer persistence — shareable structure/code doc + computed-state sidecar (§4.9/§8)
  ⇄ its "structure+code in CRDT JSON, outputs in Arrow/Parquet sidecars, kernel state
  ephemeral & reconstructible by DAG replay."
- MCP canvas server exposing read/trigger (§4.8) ⇄ its MCP layer (we are *more*
  conservative — we withhold `run_cell` from external clients).

**Where whitespace is already ahead of the research's recommended architecture:**
- **Native-first, not Tauri/WASM.** The study recommends a Tauri shell with
  Pyodide/DuckDB-WASM as the *default* tier and real CPython as a fast-follow. We already
  run real system kernels (`CellRunner`/`KernelSession`), which unlocks §4.5 menu-bar
  residency (background refresh, threshold alerts) and §4.1 System connectors
  (EventKit/git/Keychain) a web-stack app structurally cannot reach.
- **Formula layer (§4.4)** — the no-code on-ramp the research never proposes.
- **The MCP server exists** — the study lists it as MVP item #3 to build.

**The two things the research pushes us to reconsider (folded in above):**
1. **Sandboxing must gate agent auto-run** — see the §6 priority callout. This is the
   sharpest correction: our run-as-user model is fine for human-pressed ▶ but not for
   CC-8-authored code on a CC-6 timer.
2. **Explicit-edge reactivity is a real divergence** — see the §3.3 note. We trade
   Marimo's static-analysis DAG (and its documented mutation failures) for user-drawn
   edges, and should ship the linter that catches the inverse failure.

**Roadmap gap it surfaces:** *agent-as-a-resident-node + provenance.* The study's
higher-ceiling positioning (its Concepts 2 & 5 — "the canvas is the agent's durable,
attributed working memory," with who/what/when provenance on every agent-created
node/edge) is absent here: we treat the agent as an external operator (authors via
`BoardTools`, drives via MCP), not a first-class citizen with a visible provenance trail.
§4.3 diagram-output cells partially anticipate agent-spawned subgraphs. If 2026 agent
memory becomes a first-class architecture concern as the study bets, this is a Phase-4
line worth reserving now.

**Concrete steal-list (citations the study hands us):** tldraw's `signia` signals +
binding system (candidate to adopt for §3.3/§4.2 rather than build); ComfyUI's
`IS_CHANGED` content-addressed cache (directly §7); Marimo's static-analysis pass (as
the §3.3 *linter* over explicit edges); and the **Rex** micro-benchmark (arXiv:2511.21994)
as a regression suite for whatever reactivity guarantees we claim.

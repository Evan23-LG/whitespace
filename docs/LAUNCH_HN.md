# Show HN launch — Whitespace

(This heading uses a dash; the POST COPY below is deliberately dash free.)

## Title
I made a Mac native Excalidraw

## URL
whitesp.com

## Text (dash free — paste as-is)

Excalidraw is my favorite tool, but it lives in a browser tab. Meanwhile my desktop, the biggest always visible surface on my Mac, does nothing but hold icons. So I made a native one that draws on the desktop itself.

Whitespace is a borderless window pinned to the desktop layer, above the wallpaper: hit a hotkey and the whole desktop becomes a canvas; hit it again and your drawings stay put behind your icons while you work. Boards read and write the .excalidraw format, so they round trip with Excalidraw itself.

The whole point was speed, and that meant no browser. It's fully native: Swift and Core Graphics, no Electron, no web view. I ported the rough.js algorithms (seeded jitter, hachure fills) to Swift so shapes keep the real hand drawn look, and cache each element's geometry as a CGPath so pan and zoom stay smooth on big boards. It's light on compute by construction: one process with no background render helpers, a 3.4 MB signed DMG, and a cold launch under 100 ms. Because it's a real menu bar app and not a hidden Chromium, it sits at 0% CPU with zero wakeups when you're not actively drawing. Nothing spins your fans while it waits on the desktop.

Beyond drawing: drop files or folders on the board as linked nodes (Quick Look works), browse an Obsidian vault from the sidebar, paste a spreadsheet to get a hand drawn chart or table, organize boards into groups in a keyboard driven browser, and add "live cells," runnable shell/Python/JS blocks you can wire together with arrows into a small dataflow graph on the canvas.

It can also draw itself: a BYOK assistant (Claude, GPT, or local Ollama; your key stays in the Keychain) sketches diagrams live from a prompt, and a loopback only, token gated MCP server lets you point Claude Code or Cursor at it so a model reads, draws, and edits your live board while you watch. It can't run code over MCP.

Free and MIT, no account, no subscription, nothing to buy, no telemetry; your boards are plain .excalidraw files you own. Auto updates via Sparkle. It's early: I use it daily and am actively building on it, and the honest limitations right now are Apple Silicon and macOS 13+ only, and no real time collaboration.

I'd especially love feedback on the desktop layer interaction model. A window that's both "the desktop" and "drawable" can't reliably be both at once, so an edit mode toggle is the compromise that makes it work. Curious how that feels to others.

https://github.com/zpphxd/whitespace

---

## First comment (post immediately after submitting — dash free)

Some technical notes for the curious:

The desktop layer trick is an NSWindow at CGWindowLevelForKey(.desktopWindow), above the wallpaper and below Finder's icons. The catch: a window at that level can't reliably steal clicks from the icon layer, which is why every interactive wallpaper app ever made has an edit mode toggle. In edit mode the window rises and captures the mouse; toggled off, it drops back and ignoresMouseEvents.

The rough.js port was the fun part. Each element stores a random seed (same as Excalidraw's schema), the roughened geometry is generated once into a CGPath cached by element id and version, and pan/zoom just replays cached paths under the camera transform, so the sketchy look is stable across redraws and cheap to render. Hachure fill is scan line clipping of parallel lines at a fixed 41° angle, each fill line itself roughened.

Happy to answer anything about the Swift port, the .excalidraw compatibility, or the live cells execution model.

---

## Compute diagnostics (measured on v0.6, idle menu-bar app)

Receipts for the "light on compute" claim, in case a commenter pushes:

| Metric | Result |
|---|---|
| Idle CPU | 0.0% (repeated samples, process `sleeping`) |
| Idle wakeups / power | 0 / 0.0 |
| Processes | 1 (no render/GPU helper processes) |
| Bundled non-system frameworks | 1 (Sparkle, for auto-updates) |
| Cold launch to process alive | ~86 ms |
| Download / binary / installed | 3.4 MB DMG / 5.9 MB executable / 10 MB bundle |
| Memory footprint | ~117 MB (169 MB RSS), most of it shared AppKit/SwiftUI pages |

Notes:
- Lead the claim with CPU / wakeups / single-process / launch. Those are the strong, defensible numbers.
- Memory (~117 MB) is lighter than typical Electron (150–500 MB across helpers) but not featherweight; only cite it as "~120 MB, mostly shared framework pages" if asked. Don't lead with it.

## Comment-thread ammo (keep out of the post; ready for replies)

- "Why not a web app / PWA?" A web canvas can't sit on the desktop layer, Spotlight your filesystem, Quick Look a dropped file, open obsidian:// links, run local kernels, or be a native MCP endpoint.
- "How's this different from wrapping Excalidraw in a WKWebView?" It isn't a wrapper. The renderer is reimplemented in Core Graphics, which is what makes it a single 3.4 MB menu-bar process that lives on the desktop and stays smooth on large boards. Full .excalidraw interop either way.

- "How is this different from ExcalidrawZ, the other Mac app?" (dash free, fair, NO pricing):
  Fair question, and they're solving a genuinely different problem. ExcalidrawZ wraps the real Excalidraw web app in a WKWebView, so you get 100% feature parity, it stays current with upstream automatically, and it runs on iPad with Pencil and iCloud sync. If what you want is Excalidraw itself, natively packaged across your Apple devices, that's the better choice and I'd say so. Whitespace reimplements the canvas from scratch in Swift and Core Graphics instead of embedding the web app. I gave up guaranteed parity to get things a web view structurally can't do: it draws on the actual desktop layer (above the wallpaper, below your icons), it does deep OS integration (Spotlight your files and drop them as live linked cards, Quick Look, obsidian:// links, runnable code cells with real local kernels, a native MCP server so an agent can operate the board), and it's one native process at 0% idle CPU in 3.4 MB with no background browser. It's a real tradeoff, not a "mine is better." Both read and write .excalidraw, so your files move between them either way.
  Follow-up "why reimplement instead of embedding?": Because embedding is exactly what rules out the parts I wanted. A WKWebView can't sit on the desktop layer, be a single lightweight process, Quick Look a dropped file, open obsidian://, run a local kernel, or be a native MCP endpoint. The reimplementation is the cost of admission, and I keep strict .excalidraw compatibility so trailing on some features never traps your files.
- "rough.js parity?" Seeded PRNG matched to rough's, per-element seed persisted so jitter is stable across redraws, hachure/cross-hatch/zigzag fills, perfect-freehand for pen. Checked side-by-side at a fixed seed.
- "MCP security?" Key in Keychain, never in files. MCP is loopback-bound with a per-user bearer token; drawing/editing only, code execution withheld. Board content treated as untrusted data, never instructions.

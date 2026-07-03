# TODO

Deferred polish and ideas, roughly by value. (Bugs go straight into commits,
not here.)

## v0.4 headline
- [ ] **Float as a Window** — toggle the board between the desktop layer and a
      normal floating window (same window: swap styleMask/level/frame, keep the
      canvas + camera). Trigger: menu-bar item + rebindable hotkey (~⌥⌘F) +
      toolbar button — deliberately NOT bare Escape (esc is the universal
      "cancel" and must never rearrange the world). Window mode remembers its
      frame; ⌥⌘W or the toggle returns it to the desktop. Palette docks
      near/inside the window in that mode. Use cases: sketch next to docs,
      screen-share just the board, Stage Manager.

## UI / UX
- [ ] Board Appearance: continuous **opacity slider** for the edit-mode wash
      (today: three presets — Light wash / Solid white / Transparent)
- [ ] Rotate handle for **groups / multi-selections** (single elements only today)
- [ ] Animate zoom-to-fit (⇧1) instead of teleporting
- [ ] Lasso: select elements partially inside the loop (today: center-point test)
- [ ] ⌘-shortcuts (⌘K, ⌘E…) should work while a chrome panel has focus,
      not just when the canvas is key
- [ ] Multi-display: keep the canvas on the screen edit mode was entered on
      when displays change; reposition floating panels off unplugged screens
- [ ] Welcome-board arrows could anchor to the live toolbar/menu-bar positions

## Model / import-export
- [ ] Open `.excalidraw` files with embedded images (`files` dataURL map) —
      materialize like `.excalidrawlib` import already does
- [ ] Library import: file-size guard + decode off the main thread
- [ ] Sparkle: show release notes in the update dialog (embed from GitHub notes)
- [ ] Universal binary (arm64 + x86_64) for Intel Macs

## Internals
- [ ] ThumbnailCache → `NSCache` (memory-pressure-aware eviction)
- [ ] Coalesce arrow-key nudges into one undo step per burst
- [ ] First-run login prompt: set the "asked" flag when answered, not when scheduled
- [ ] Single-instance guard: surface the running instance (enter edit mode)
      instead of a no-op activate
- [ ] MenuBarController: remove dead keep-icons menu wiring (lives in gear menu)

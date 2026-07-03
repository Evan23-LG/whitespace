# TODO

Deferred polish and ideas, roughly by value. (Bugs go straight into commits,
not here.)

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

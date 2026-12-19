import AppKit
import Darwin
import SwiftUI

/// Tiny in-process measurements for the dev diagnostics (`WS_DIAG`, `WS_BENCH`).
enum ProcessMetrics {
    /// Physical memory footprint (what Activity Monitor's "Memory" column shows).
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / (1024 * 1024) : -1
    }
    /// User + system CPU seconds consumed by this process so far.
    static func cpuSeconds() -> Double {
        var ru = rusage()
        getrusage(RUSAGE_SELF, &ru)
        return Double(ru.ru_utime.tv_sec) + Double(ru.ru_utime.tv_usec) / 1e6
            + Double(ru.ru_stime.tv_sec) + Double(ru.ru_stime.tv_usec) / 1e6
    }
}

/// Dev harness: `--render-calendar <png>` renders the calendar element's
/// snapshot — the original `CalendarRootView`, laid out off-screen in a real
/// window and captured with `cacheDisplay` (the exact bitmap the board draws)
/// — and writes it to a PNG. Prints the render time.
enum CalendarSample {
    @MainActor
    static func run(to path: String) {
        var payload: CalendarPayload = ProcessInfo.processInfo.environment["WS_PLAIN"] == "1"
            ? CalendarPayload() : CalendarPayload.demo()
        if let raw = ProcessInfo.processInfo.environment["WS_THEME"], let t = ThemeID(rawValue: raw) {
            payload.theme = t
        }
        if let f = ProcessInfo.processInfo.environment["WS_PAYLOAD"],
           let json = try? String(contentsOfFile: f, encoding: .utf8),
           let p = CalendarPayload(json: json) {
            payload = p
        }
        if let nRaw = ProcessInfo.processInfo.environment["WS_BENCH"], let n = Int(nRaw), n > 0 {
            // Performance probe: repeated snapshot renders in one process —
            // steady-state main-thread cost, and physical footprint growth
            // (leaked bitmaps / observers / scratch dirs).
            func footprint() -> Double { ProcessMetrics.footprintMB() }
            let before = footprint()
            let benchF = ProcessInfo.processInfo.environment["WS_SNAP_F"].flatMap(Double.init) ?? 1
            var times: [Double] = []
            var series: [String] = []
            var keep: NSImage?
            for i in 0..<n {
                // Drain per render like the app's run loop does; otherwise the
                // CLI's single autorelease pool would inflate the footprint.
                autoreleasepool {
                    let t0 = CFAbsoluteTimeGetCurrent()
                    let img = CalendarSnapshot.image(payload: payload, renderScale: CGFloat(benchF))
                    times.append((CFAbsoluteTimeGetCurrent() - t0) * 1000)
                    if i == n - 1 { keep = img }
                }
                series.append(String(format: "%.1f", footprint()))
            }
            // Let the run loop turn once so AppKit/SwiftUI finish tearing down
            // the throwaway hosts (as they do continuously in the real app).
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            let after = footprint()
            withExtendedLifetime(keep) {}
            let list = times.map { String(format: "%.0f", $0) }.joined(separator: ",")
            FileHandle.standardError.write(Data(String(format: "bench n=%d times=[%@]ms footprint %.1f -> %.1f MB series=[%@]\n", n, list, before, after, series.joined(separator: ",")).utf8))
            FileHandle.standardError.write(Data("stores alive at end: \(CalendarStore.liveCount)\n".utf8))
            _ = keep
            return
        }
        if ProcessInfo.processInfo.environment["WS_CONTRAST_TEST"] == "1" {
            // Auto-contrast decision table.
            var ok = true
            func check(_ theme: ThemeID, _ op: Double, _ bg: Double, _ mode: String, _ wantLight: Bool) {
                var p = CalendarPayload()
                p.theme = theme; p.backgroundOpacity = op; p.inkMode = mode
                let got = p.resolvedLightInk(backdropLuminance: bg)
                if got != wantLight { ok = false }
                FileHandle.standardError.write(Data(String(format: "%@ %@ op=%.0f%% backdrop=%.2f mode=%@ → lightInk=%@\n",
                    got == wantLight ? "PASS" : "FAIL", theme.rawValue, op * 100, bg, mode, got ? "true" : "false").utf8))
            }
            check(.paper, 0, 0.05, "auto", true)     // transparent on dark → light ink
            check(.paper, 0, 0.90, "auto", false)    // transparent on light → dark ink
            check(.paper, 1, 0.05, "auto", false)    // opaque paper keeps native dark ink
            // Paper is #F3EEE2. Over 5% gray, 50% paper reaches ~49%
            // brightness, while 35% paper only reaches ~36%.
            check(.paper, 0.5, 0.05, "auto", false)
            check(.paper, 0.35, 0.05, "auto", true)
            check(.glass, 1, 0.90, "auto", true)     // opaque glass keeps native light ink
            check(.glass, 0, 0.90, "auto", false)    // transparent glass on light → dark ink
            check(.glass, 0, 0.05, "auto", true)
            check(.paper, 0, 0.05, "dark", false)    // manual override
            check(.paper, 0, 0.90, "light", true)
            check(.bigwall, 0, 0.05, "auto", true)
            FileHandle.standardError.write(Data("contrast checks: \(ok ? "ALL PASS" : "FAILURES")\n".utf8))
            return
        }
        if let raw = ProcessInfo.processInfo.environment["WS_PEEK_TEST"] {
            // Renders the original ShiftPeekLayer inside the live view with the
            // hover point pinned to "x,y" in the 1400×880 design space.
            let parts = raw.split(separator: ",").compactMap { Double($0) }
            guard parts.count == 2 else { return }
            let bridge = WindowBridge(insets: EdgeInsets())
            let store = CalendarStore(inMemory: true)
            store.applyBoardPayload(payload)
            bridge.shiftHover.point = CGPoint(x: parts[0], y: parts[1])
            let host = NSHostingView(rootView: ScaledLiveCalendar(store: store, bridge: bridge))
            host.frame = CGRect(x: 0, y: 0, width: 1120, height: 704)
            let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 1120, height: 704),
                             styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.35))
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try! png.write(to: URL(fileURLWithPath: path))
                    FileHandle.standardError.write(Data("wrote peek \(path) \(rep.pixelsWide)x\(rep.pixelsHigh)\n".utf8))
                }
            }
            return
        }
        if ProcessInfo.processInfo.environment["WS_RESIZE_TEST"] == "1" {
            // Aspect-locked calendar resize: every handle must return the 1400:880 ratio
            // and pin the opposite corner / edge.
            let start = CGRect(x: 100, y: 100, width: 1120, height: 704)
            let ratio = CalendarAspect.ratio
            func check(_ name: String, _ h: Handle, _ anchor: CGPoint, _ p: CGPoint, _ pinned: CGPoint) {
                let r = CalendarAspect.lockedRect(handle: h, start: start, anchor: anchor, pointer: p)
                let rr = r.width / r.height
                // which corner/edge of r must sit on `pinned`?
                let px = h.movesRight ? r.minX : (h.movesLeft ? r.maxX : r.midX)
                let py = h.movesBottom ? r.minY : (h.movesTop ? r.maxY : r.midY)
                let ok = abs(rr - ratio) < 0.001 && abs(px - pinned.x) < 0.01 && abs(py - pinned.y) < 0.01
                FileHandle.standardError.write(Data(String(format: "%@ %@ rect=(%.1f,%.1f %.1f×%.1f) ratio=%.4f pinned=(%.1f,%.1f)\n",
                    ok ? "PASS" : "FAIL", name, r.minX, r.minY, r.width, r.height, rr, px, py).utf8))
            }
            check("bottomRight", .bottomRight, CGPoint(x: start.minX, y: start.minY), CGPoint(x: 1400, y: start.minY + 30), CGPoint(x: 100, y: 100))
            check("topLeft", .topLeft, CGPoint(x: start.maxX, y: start.maxY), CGPoint(x: 0, y: 0), CGPoint(x: 1220, y: 804))
            check("right", .right, CGPoint(x: start.minX, y: start.midY), CGPoint(x: 1400, y: 0), CGPoint(x: 100, y: 452))
            check("top", .top, CGPoint(x: start.midX, y: start.maxY), CGPoint(x: 0, y: start.maxY - 844.8), CGPoint(x: 660, y: 804))
            check("bottomLeft", .bottomLeft, CGPoint(x: start.maxX, y: start.minY), CGPoint(x: 1220 - 900, y: 100 + 200), CGPoint(x: 1220, y: 100))
            // min size clamp
            let tiny = CalendarAspect.lockedRect(handle: .bottomRight, start: start, anchor: CGPoint(x: start.minX, y: start.minY), pointer: CGPoint(x: start.minX + 1, y: start.minY + 1))
            FileHandle.standardError.write(Data(String(format: "minClamp %@ width=%.1f height=%.1f\n",
                (tiny.width >= CalendarAspect.minWidth && abs(tiny.width / tiny.height - ratio) < 0.001) ? "PASS" : "FAIL", tiny.width, tiny.height).utf8))
            return
        }
        if ProcessInfo.processInfo.environment["WS_PERSIST_TEST"] == "1" {
            // Skin / display changes inside the live store must reach the element payload.
            let store = CalendarStore(inMemory: true)
            store.applyBoardPayload(payload)
            var calls = 0
            store.onPersist = { calls += 1 }
            store.pickTheme(.paper)
            store.showAgenda = false
            let after = store.boardPayload()
            FileHandle.standardError.write(Data("persistCalls=\(calls) theme=\(after.theme.rawValue) showAgenda=\(after.showAgenda)\n".utf8))
            return
        }
        if ProcessInfo.processInfo.environment["WS_LIVE_TEST"] == "1" {
            // Typography parity check: render the live in-place view at the
            // element's on-screen size (1120×704) exactly as the overlay does.
            let store = CalendarStore(inMemory: true)
            store.applyBoardPayload(payload)
            let bridge = WindowBridge(insets: EdgeInsets())
            bridge.isEditing = true
            let host = NSHostingView(rootView: ScaledLiveCalendar(store: store, bridge: bridge))
            let lw = ProcessInfo.processInfo.environment["WS_W"].flatMap(Double.init) ?? 1120
            let lh = ProcessInfo.processInfo.environment["WS_H"].flatMap(Double.init) ?? 704
            let frame = CGRect(x: 0, y: 0, width: lw, height: lh)
            host.frame = frame
            let w = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: lw, height: lh),
                             styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
            host.layoutSubtreeIfNeeded()
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                let img = NSImage(size: host.bounds.size)
                img.addRepresentation(rep)
                if let tiff = img.tiffRepresentation, let r2 = NSBitmapImageRep(data: tiff),
                   let png = r2.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: path))
                    FileHandle.standardError.write(Data("wrote live-test \(path) \(r2.pixelsWide)x\(r2.pixelsHigh)\n".utf8))
                }
            }
            return
        }
        let t0 = CFAbsoluteTimeGetCurrent()
        var size = CalendarSnapshot.designSize
        if let w = ProcessInfo.processInfo.environment["WS_W"].flatMap(Double.init),
           let h = ProcessInfo.processInfo.environment["WS_H"].flatMap(Double.init), w > 50, h > 50 {
            size = CGSize(width: w, height: h)
        }
        let f = ProcessInfo.processInfo.environment["WS_SNAP_F"].flatMap(Double.init) ?? 1
        let lightInk: Bool? = ProcessInfo.processInfo.environment["WS_LIGHT_INK"].flatMap(Int.init).map { $0 != 0 }
        let image = CalendarSnapshot.image(payload: payload, size: size, renderScale: CGFloat(f), lightInk: lightInk)
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        FileHandle.standardError.write(Data(String(format: "snapshot %.0f ms — %@\n",
                                                   ms, image == nil ? "nil" : "ok").utf8))
        guard let image, let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            FileHandle.standardError.write(Data("render failed\n".utf8))
            return
        }
        try? png.write(to: URL(fileURLWithPath: path))
        FileHandle.standardError.write(Data("wrote \(path) (\(png.count) bytes, \(rep.pixelsWide)x\(rep.pixelsHigh))\n".utf8))
    }
}

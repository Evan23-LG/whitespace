import AppKit

// Dev harness: verify SMAppService login-item registration round-trips under
// this build's (ad-hoc) signing. Runs before the single-instance guard.
if CommandLine.arguments.contains("--login-test") {
    FileHandle.standardError.write(Data("initial status: \(LoginItem.isEnabled ? "enabled" : "disabled")\n".utf8))
    let on = LoginItem.setEnabled(true)
    FileHandle.standardError.write(Data("after register: \(on ? "enabled" : "disabled")\n".utf8))
    let off = LoginItem.setEnabled(false)
    FileHandle.standardError.write(Data("after unregister: \(off ? "enabled" : "disabled")\n".utf8))
    exit(0)
}

// Register the bundled hand-drawn font before anything renders text (the dev
// harness flags below render too, so this must come first).
Fonts.registerBundled()

// Dev harness: print how this binary resolved its bundle identity and data dir.
if CommandLine.arguments.contains("--print-env") {
    let info = "bundleID=\(Bundle.main.bundleIdentifier ?? "nil") isDemoBuild=\(AppPaths.isDemoBuild) supportDir=\(AppPaths.supportDir.path) keychain=\(KeychainStore.service)\n"
    FileHandle.standardError.write(Data(info.utf8))
    exit(0)
}

// Dev harness: `--render-sample <path>` renders rough shapes to a PNG and exits.
if let idx = CommandLine.arguments.firstIndex(of: "--render-sample"),
   idx + 1 < CommandLine.arguments.count {
    RenderSample.run(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--render-scene"),
   idx + 1 < CommandLine.arguments.count {
    RenderScene.run(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--render-stencils"),
   idx + 1 < CommandLine.arguments.count {
    StencilSheet.run(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--render-calendar"),
   idx + 1 < CommandLine.arguments.count {
    CalendarSample.run(to: CommandLine.arguments[idx + 1])
    exit(0)
}
// Excalidraw compatibility gate: open a fixture through the real load path,
// save it back through the real save path, assert nothing was lost.
if let idx = CommandLine.arguments.firstIndex(of: "--test-roundtrip"),
   idx + 1 < CommandLine.arguments.count {
    RoundTripTest.run(CommandLine.arguments[idx + 1])
}
if let idx = CommandLine.arguments.firstIndex(of: "--render-drop-anim"),
   idx + 1 < CommandLine.arguments.count {
    StencilSheet.renderDropAnimation(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--render-table"),
   idx + 1 < CommandLine.arguments.count {
    StencilSheet.renderTable(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--render-bg"),
   idx + 1 < CommandLine.arguments.count {
    StencilSheet.renderBackgrounds(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--render-dmg-bg"),
   idx + 1 < CommandLine.arguments.count {
    DMGBackground.run(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--render-welcome"),
   idx + 1 < CommandLine.arguments.count {
    let elements = WelcomeBoard.elements(center: CGPoint(x: 720, y: 420))
    let width = 1440, height = 840
    if let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                           bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.translateBy(x: 0, y: CGFloat(height)); ctx.scaleBy(x: 1, y: -1)
        BackgroundPattern.draw("dots", bounds: CGRect(x: 0, y: 0, width: width, height: height),
                               camera: Camera(), in: ctx)
        ElementRenderer().draw(scene: Scene(elements: elements), camera: Camera(), in: ctx)
        if let img = ctx.makeImage(),
           let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: CommandLine.arguments[idx + 1]))
        }
    }
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--test-agent-tools"),
   idx + 1 < CommandLine.arguments.count {
    AgentHarness.testTools(out: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--test-agent-live"),
   idx + 2 < CommandLine.arguments.count {
    let model = CommandLine.arguments[idx + 1]
    let out = CommandLine.arguments[idx + 2]
    var done = false
    Task { @MainActor in
        await AgentHarness.testLive(model: model, out: out)
        done = true
    }
    while !done { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    exit(0)
}
if CommandLine.arguments.contains("--test-resize") {
    func rot(_ p: CGPoint, _ c: CGPoint, _ a: CGFloat) -> CGPoint {
        let s = sin(a), co = cos(a), dx = p.x - c.x, dy = p.y - c.y
        return CGPoint(x: c.x + dx * co - dy * s, y: c.y + dx * s + dy * co)
    }
    // Rotated 100×60 box; drag its bottom-right corner outward. Top-left must stay put.
    let start = CGRect(x: 0, y: 0, width: 100, height: 60)
    let theta = CGFloat.pi / 6   // 30°
    let cOld = CGPoint(x: start.midX, y: start.midY)
    let anchorOldWorld = rot(CGPoint(x: start.minX, y: start.minY), cOld, theta)   // top-left, world
    // Pointer = drag BR to a new spot, expressed in world space then the resize math.
    let pWorld = rot(CGPoint(x: 160, y: 100), cOld, theta)                          // BR pulled out
    let pLocal = rot(pWorld, cOld, -theta)
    var r = start
    r.size.width = max(4, pLocal.x - r.minX)      // movesRight
    r.size.height = max(4, pLocal.y - r.minY)     // movesBottom
    let ax = start.minX, ay = start.minY          // anchor = top-left
    let anchorWorld = rot(CGPoint(x: ax, y: ay), cOld, theta)
    let m = CGPoint(x: r.midX, y: r.midY)
    let off = CGPoint(x: ax - m.x, y: ay - m.y)
    let rotOff = CGPoint(x: off.x * cos(theta) - off.y * sin(theta), y: off.x * sin(theta) + off.y * cos(theta))
    let cNew = CGPoint(x: anchorWorld.x - rotOff.x, y: anchorWorld.y - rotOff.y)
    let newBox = CGRect(x: cNew.x - r.width / 2, y: cNew.y - r.height / 2, width: r.width, height: r.height)
    let anchorNewWorld = rot(CGPoint(x: newBox.minX, y: newBox.minY), CGPoint(x: newBox.midX, y: newBox.midY), theta)
    let drift = hypot(anchorNewWorld.x - anchorOldWorld.x, anchorNewWorld.y - anchorOldWorld.y)
    FileHandle.standardError.write(Data(String(format: "new size: %.1f×%.1f\n", newBox.width, newBox.height).utf8))
    FileHandle.standardError.write(Data(String(format: "top-left drift after rotated resize: %.5f pt  (want ~0)\n", drift).utf8))
    exit(0)
}
if CommandLine.arguments.contains("--test-bind") {
    // A shape with a centered bound label; probe a point over the label.
    var rect = Element(type: "rectangle", x: 100, y: 100, width: 160, height: 90, seed: 1)
    rect.id = "rect"
    var label = Element(type: "text", x: 130, y: 133, width: 100, height: 24, seed: 2,
                        text: "Server", fontSize: 16)
    label.id = "label"; label.containerId = "rect"
    let els = [rect, label]                         // z-order: rect below, label on top
    let connectable: Set<String> = ["rectangle", "ellipse", "diamond", "text", "image", "cell"]
    let probe = CGPoint(x: 180, y: 145)             // center, over the label
    func pick(skipBoundText: Bool) -> String {
        for e in els.reversed() where connectable.contains(e.type) {
            if skipBoundText && e.type == "text" && e.containerId != nil { continue }
            if e.hitTest(probe, tolerance: 20) { return e.id }
        }
        return "none"
    }
    FileHandle.standardError.write(Data("bind target before fix: \(pick(skipBoundText: false))\n".utf8))
    FileHandle.standardError.write(Data("bind target after  fix: \(pick(skipBoundText: true))\n".utf8))
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--export-test"),
   idx + 1 < CommandLine.arguments.count {
    ExportTest.run(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--run-cell-test"),
   idx + 1 < CommandLine.arguments.count {
    RunCellTest.run(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--build-arch"),
   idx + 1 < CommandLine.arguments.count {
    ShowcaseBoard.buildAndSave(to: CommandLine.arguments[idx + 1])
    exit(0)
}
if let idx = CommandLine.arguments.firstIndex(of: "--build-demo"),
   idx + 1 < CommandLine.arguments.count {
    DemoBoard.buildAndSave(to: CommandLine.arguments[idx + 1])
    exit(0)
}

// Single-instance guard: a second copy can't register the global hotkeys (the
// first holds them), which looks like "the hotkey stopped working." If another
// instance is already running, hand off to it and exit.
if let bundleID = Bundle.main.bundleIdentifier {
    let mine = ProcessInfo.processInfo.processIdentifier
    // The two editions now share workspace.json and must not overwrite each
    // other's autosaves.
    let sharedIDs = [AppPaths.mainBundleID, AppPaths.demoBundleID]
    let ids = sharedIDs.contains(bundleID) ? sharedIDs : [bundleID]
    let others = ids.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
        .filter { $0.processIdentifier != mine }
    if let existing = others.first {
        existing.activate(options: [.activateAllWindows])
        exit(0)
    }
}

// Entry point. Whitespace is an accessory (menu-bar) app: no Dock icon, no
// standard window — it lives on the desktop layer plus a status-bar item.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

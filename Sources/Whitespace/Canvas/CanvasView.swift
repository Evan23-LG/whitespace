import AppKit
import Combine
import Quartz
import SwiftUI

/// The drawing surface: renders the scene under the camera and handles all
/// pointer/keyboard interaction (create, select, move, resize, pan, zoom).
final class CanvasView: NSView {
    private var cancellables = Set<AnyCancellable>()

    let scene: Scene
    let controller: CanvasController
    private let renderer = ElementRenderer()
    private var camera = Camera() {
        // Keep the in-place calendar editing view glued to its element.
        didSet {
            if liveCalendar != nil { layoutLiveCalendar() }
            if peekOverlay != nil { layoutPeekOverlay() }
            for (id, fb) in fallbackOverlays {
                if let e = scene.element(id) { layoutOverlay(fb, for: e) }
            }
            scheduleCalendarContrastUpdate()
        }
    }

    /// Element ids the sidebar search wants washed in place (the yellow highlight).
    private var searchHighlights: Set<String> = []

    var isEditing = false {
        didSet {
            needsDisplay = true
            if isEditing {
                startShiftPeekPolling()
            } else {
                if drag.holdsCalendarAppearance { drag = .none }
                stopShiftPeekPolling()
                commitText(); commitCellEdit()
                // Stop Drawing / leaving edit mode must NOT drop the live
                // calendar first: the cached bitmap below is still the previous
                // theme/content. Keep the live copy until the fresh bitmap
                // lands (same seamless wait as click-outside / Esc), otherwise
                // the old theme shows for a second and then flashes to the new.
                if liveCalendar != nil {
                    endLiveCalendar()
                } else {
                    closeCalendarSettings()
                }
            }
            // The backdrop changes with the mode (edit wash vs wallpaper):
            // auto-contrast must re-evaluate, not wait for another draw action.
            refreshCalendarSnapshots()
            updateLiveBackdropLuminance()
            updatePipeAnimation()
        }
    }

    /// Called after any scene mutation so the app can schedule an autosave.
    var onSceneChange: (() -> Void)?

    /// Called when "/" is pressed — opens the file-link search palette.
    var onSlashSearch: (() -> Void)?

    /// Called when a `.excalidraw` file is dropped/opened — load it as a board.
    var onOpenFile: ((URL) -> Void)?

    /// Called by the context menu's "Ask AI…" with the selected element ids —
    /// opens the assistant prompt scoped to that selection.
    var onAskAI: (([String]) -> Void)?

    /// Whiteboard backdrop opacity. Idle is *always* transparent — drawings float
    /// on the wallpaper — so leaving edit mode is a clean on/off flip. Only the
    /// edit-mode backdrop is configurable (light wash / solid / transparent).
    var idleBoardOpacity: CGFloat = 0 {
        didSet { if idleBoardOpacity != oldValue { backdropSettingsChanged() } }
    }
    var editBoardOpacity: CGFloat = Settings.editBoardOpacity {
        didSet { if editBoardOpacity != oldValue { backdropSettingsChanged() } }
    }

    /// Whiteboard background pattern drawn under the elements while editing:
    /// "dots", "grid", or "none". Follows pan/zoom.
    var boardPattern: String = Settings.boardPattern {
        didSet {
            if boardPattern != oldValue {
                needsDisplay = true
                refreshCalendarSnapshots()   // dot/grid texture changes the effective backdrop a little
            }
        }
    }

    // Interaction state
    private enum Drag {
        var holdsCalendarAppearance: Bool {
            switch self {
            case .move, .resize, .resizeGroup, .pan: return true
            default: return false
            }
        }

        case none
        case create(id: String)
        case line(id: String)
        case freedraw(id: String)
        case move(origins: [String: CGPoint])
        case resize(id: String, handle: Handle, start: CGRect)
        case resizeGroup(handle: Handle, start: CGRect)   // scale a whole multi-selection
        case vertex(id: String, index: Int)
        case marquee(startScene: CGPoint)
        case pan
        case erase
        case rotate(id: String, center: CGPoint, offset: CGFloat)
        case lasso
        case laser
    }
    private var drag: Drag = .none {
        didSet {
            if drag.holdsCalendarAppearance {
                contrastTimer?.invalidate()
                contrastTimer = nil
                CalendarSnapshotStore.shared.pauseRendering()
            } else if oldValue.holdsCalendarAppearance {
                refreshCalendarSnapshots()
                syncFallbackCalendars()
                needsDisplay = true
            }
        }
    }


    /// Per-element starting geometry captured when a group resize begins, so every
    /// member can be remapped from the group's original box to the dragged one.
    private struct ElementSnap { var rect: CGRect; var points: [CGPoint]?; var fontSize: Double? }
    private var groupSnap: [String: ElementSnap] = [:]

    /// A single freedraw's original points, captured when its resize begins.
    /// Remapping must run from this snapshot each frame — remapping from the
    /// live (already-scaled) points compounds distortion as the drag continues.
    private var resizeSnapPoints: [CGPoint]?
    /// A compact link label's original font size, captured at resize start, so
    /// scaling is measured against the original rather than the growing value.
    private var resizeSnapFont: Double?

    /// Last arrow-key nudge time — presses within a burst share one undo step.
    private var lastNudgeTime: CFTimeInterval = 0

    // Stencil-drop pop-in: the dropped ids scale/fade in about their center.
    private var dropAnim: (ids: Set<String>, center: CGPoint, start: CFTimeInterval)?
    private var dropAnimTimer: Timer?
    let dropAnimDuration: CFTimeInterval = 0.32

    func easeOutBack(_ t: CGFloat) -> CGFloat {
        let c1: CGFloat = 1.70158, c3 = c1 + 1
        return 1 + c3 * pow(t - 1, 3) + c1 * pow(t - 1, 2)
    }

    /// Kick off the pop-in for freshly added elements (60 fps repaint, then stop).
    private func startDropAnimation(ids: Set<String>) {
        let members = scene.elements.filter { ids.contains($0.id) }
        guard let first = members.first else { return }
        let box = members.dropFirst().reduce(first.boundingRect) { $0.union($1.boundingRect) }
        dropAnim = (ids, CGPoint(x: box.midX, y: box.midY), CACurrentMediaTime())
        dropAnimTimer?.invalidate()
        dropAnimTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let anim = self.dropAnim else { return }
                if CACurrentMediaTime() - anim.start >= self.dropAnimDuration {
                    self.dropAnim = nil
                    self.dropAnimTimer?.invalidate(); self.dropAnimTimer = nil
                }
                self.needsDisplay = true
            }
        }
    }
    private var dragStart: CGPoint = .zero
    private var lastPanPoint: CGPoint = .zero
    private var spaceDown = false
    private var marqueeRect: CGRect?
    /// The line/arrow currently being built by click-to-add-point placement (nil
    /// when not in multi-point mode). Its last point tracks the cursor as a preview.
    private var multiPointLineId: String?
    private var lassoPoints: [CGPoint] = []
    private var laserPoints: [CGPoint] = []
    private var laserFadeTimer: Timer?

    private var textEditor: TextBoxView?
    private var editingTextId: String?
    private var cellScroll: NSScrollView?
    private var cellEditor: NSTextView?
    private var editingCellId: String?
    private var runningCells: Set<String> = []
    private var pipeTimer: Timer?
    private var pipePulses: [String: Double] = [:]
    private var graphOrder: [String] = []
    private var graphOutputs: [String: String] = [:]
    private var execCounter = 0   // Jupyter-style [n], increments per cell run
    private var clipboard: [Element] = []
    private var clipboardChangeCount: Int = -1
    private let chartWheel = ChartWheelWindow()

    init(frame: NSRect, scene: Scene, controller: CanvasController) {
        self.scene = scene
        self.controller = controller
        super.init(frame: frame)
        scene.onChange = { [weak self] in
            guard let self else { return }
            // Keep calendar element snapshots in step with the scene (debounced
            // inside the store); the board repaints when a snapshot lands.
            CalendarSnapshotStore.shared.onUpdate = { [weak self] in self?.calendarSnapshotsDidUpdate() }
            refreshCalendarSnapshots()
            self.syncFallbackCalendars()
            self.needsDisplay = true
            self.onSceneChange?()
            self.updatePipeAnimation()
        }
        registerForDraggedTypes([.fileURL])
        wireController()
        // Existing boards loaded from disk arrive before `onChange` exists —
        // make sure their calendar snapshots start rendering right away (and
        // that the result is announced), and that a calendar without a bitmap
        // yet shows the live view immediately.
        CalendarSnapshotStore.shared.onUpdate = { [weak self] in self?.calendarSnapshotsDidUpdate() }
        refreshCalendarSnapshots()
        syncFallbackCalendars()

        // The original app observed this in `App.swift` (which wasn't ported):
        // the calendar's gear button / "Settings…" menu entries post it.
        NotificationCenter.default.addObserver(self, selector: #selector(holidaysUpdated(_:)),
                                               name: HolidaySubscriptions.changed, object: nil)
        for event in [Localization.changed, Notification.Name.NSCalendarDayChanged] {
            NotificationCenter.default.addObserver(self, selector: #selector(calendarEnvironmentChanged), name: event, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(calendarEnvironmentChanged),
                                                         name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(bigCalendarOpenSettings(_:)),
                                               name: .bigCalendarOpenSettings, object: nil)

        // Redraw when a background QuickLook thumbnail becomes available.
        NotificationCenter.default.addObserver(self, selector: #selector(thumbnailReady),
                                               name: ThumbnailCache.readyNotification, object: nil)

        // Switching to a non-select tool deselects, so the inspector reflects
        // the new tool (e.g. the text tool shows Font / Text size).
        controller.$tool
            .sink { [weak self] newTool in
                guard let self else { return }
                if self.multiPointLineId != nil { self.finishMultiPointLine() }
                guard newTool != .select, !self.scene.selection.isEmpty else { return }
                self.commitText()
                self.scene.selection.removeAll()
                self.controller.hasSelection = false
                self.controller.selectionType = nil
                self.needsDisplay = true
            }
            .store(in: &cancellables)
    }

    // MARK: Drag-and-drop (files / .excalidraw)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isEditing ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
              !urls.isEmpty else { return false }
        let scenePt = camera.viewToScene(convert(sender.draggingLocation, from: nil))
        for (i, url) in urls.enumerated() {
            let p = CGPoint(x: scenePt.x, y: scenePt.y + CGFloat(i) * 28)
            let ext = url.pathExtension.lowercased()
            if ext == "excalidraw" {
                onOpenFile?(url)
            } else if Self.imageExtensions.contains(ext) {
                addImage(path: url.path, at: p)
            } else {
                addLink(link: url.path, name: url.lastPathComponent, at: p)
            }
        }
        return true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { isEditing }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func wireController() {
        controller.applyStyleToSelection = { [weak self] in self?.applyStyleToSelection(changingFont: $0) }
        controller.deleteSelection = { [weak self] in self?.deleteSelectionAction() }
        controller.bringSelectionToFront = { [weak self] in
            guard let self else { return }
            self.scene.beginEdit()
            self.scene.selection.forEach { self.scene.bringToFront($0) }
        }
        controller.sendSelectionToBack = { [weak self] in
            guard let self else { return }
            self.scene.beginEdit()
            self.scene.selection.forEach { self.scene.sendToBack($0) }
        }
        controller.bringSelectionForward = { [weak self] in
            guard let self else { return }
            self.scene.beginEdit()
            self.scene.selection.forEach { self.scene.bringForward($0) }
        }
        controller.sendSelectionBackward = { [weak self] in
            guard let self else { return }
            self.scene.beginEdit()
            self.scene.selection.forEach { self.scene.sendBackward($0) }
        }
        controller.alignAction = { [weak self] mode in self?.align(mode) }
    }

    /// Align or distribute the selected elements (≥2).
    private func align(_ mode: String) {
        let ids = scene.selection
        guard ids.count >= 2 else { return }
        let boxes = scene.elements.filter { ids.contains($0.id) }.map { ($0.id, $0.boundingRect) }
        let union = boxes.dropFirst().reduce(boxes[0].1) { $0.union($1.1) }
        scene.beginEdit()
        func move(_ id: String, dx: CGFloat = 0, dy: CGFloat = 0) {
            scene.update(id: id) { $0.x += dx; $0.y += dy }
        }
        switch mode {
        case "left": boxes.forEach { move($0.0, dx: union.minX - $0.1.minX) }
        case "centerH": boxes.forEach { move($0.0, dx: union.midX - $0.1.midX) }
        case "right": boxes.forEach { move($0.0, dx: union.maxX - $0.1.maxX) }
        case "top": boxes.forEach { move($0.0, dy: union.minY - $0.1.minY) }
        case "middleV": boxes.forEach { move($0.0, dy: union.midY - $0.1.midY) }
        case "bottom": boxes.forEach { move($0.0, dy: union.maxY - $0.1.maxY) }
        case "distH":
            let sorted = boxes.sorted { $0.1.midX < $1.1.midX }
            let lo = sorted.first!.1.midX, hi = sorted.last!.1.midX
            let step = (hi - lo) / CGFloat(sorted.count - 1)
            for (i, b) in sorted.enumerated() { move(b.0, dx: lo + CGFloat(i) * step - b.1.midX) }
        case "distV":
            let sorted = boxes.sorted { $0.1.midY < $1.1.midY }
            let lo = sorted.first!.1.midY, hi = sorted.last!.1.midY
            let step = (hi - lo) / CGFloat(sorted.count - 1)
            for (i, b) in sorted.enumerated() { move(b.0, dy: lo + CGFloat(i) * step - b.1.midY) }
        default: break
        }
        rebuildArrowsBound(to: ids)
        syncBoundTexts(to: ids)
        updateSelectionState()
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        // Whiteboard backdrop — transparent when idle by default.
        let boardOpacity = isEditing ? editBoardOpacity : idleBoardOpacity
        if boardOpacity > 0 {
            ctx.setFillColor(NSColor.white.withAlphaComponent(boardOpacity).cgColor)
            ctx.fill(bounds)
        }
        if isEditing { BackgroundPattern.draw(boardPattern, bounds: bounds, camera: camera, in: ctx) }

        drawSearchHighlights(in: ctx)
        // The live editor paints marked text and deletions. Never paint the
        // saved copy underneath it, including on transparent boards.
        let editing = overlayHiddenIDs.union(editingTextId.map { [$0] } ?? [])
        if let anim = dropAnim {
            // Pop-in: freshly dropped stencil scales up about its center with a
            // slight overshoot while fading in; the rest draws normally.
            let t = min(1, (CACurrentMediaTime() - anim.start) / dropAnimDuration)
            renderer.draw(scene: scene, camera: camera, in: ctx, hiding: anim.ids.union(editing))
            let eased = easeOutBack(CGFloat(t))
            let animElements = scene.elements.filter { anim.ids.contains($0.id) && !editing.contains($0.id) }
            renderer.drawOverlay(elements: animElements, camera: camera, pivot: anim.center,
                                 scale: 0.55 + 0.45 * eased,
                                 alpha: min(1, CGFloat(t) * 3), in: ctx)
        } else {
            renderer.draw(scene: scene, camera: camera, in: ctx, hiding: editing)
        }

        if editingTextId == nil { drawSelection(in: ctx) }
        drawMarquee(in: ctx)
        drawLasso(in: ctx)
        drawLaser(in: ctx)
        drawEditBorder(in: ctx)
        if let live = liveCalendar { drawLiveCalendarHint(above: live.container.frame, in: ctx) }
    }

    private func drawEditBorder(in ctx: CGContext) {
        guard isEditing else { return }
        let inset = bounds.insetBy(dx: 3, dy: 3)
        ctx.setStrokeColor(NSColor(hex: 0x6965db).withAlphaComponent(0.5).cgColor)
        ctx.setLineWidth(3)
        ctx.stroke(inset)
    }

    private func selectionBounds() -> CGRect? {
        let sel = scene.elements.filter { scene.selection.contains($0.id) }
        guard let first = sel.first else { return nil }
        return sel.dropFirst().reduce(first.boundingRect) { $0.union($1.boundingRect) }
    }

    private func drawSelection(in ctx: CGContext) {
        guard isEditing, let bounds = selectionBounds() else { return }
        // While a live copy is mounted over an element (in-place editor, Shift
        // peek, first-bitmap fallback) the canvas bitmap beneath it is hidden;
        // its selection border/handles would otherwise show through a
        // transparent background — drop the selection chrome for that moment.
        if !scene.selection.isDisjoint(with: overlayHiddenIDs) { return }

        // Single line/arrow: show draggable point handles (and midpoint "ghost"
        // handles that insert a new bend when dragged) instead of a box.
        if scene.selection.count == 1,
           let e = scene.element(scene.selection.first!),
           e.type == "line" || e.type == "arrow" {
            let purple = NSColor(hex: 0x6965db)
            let pts = e.absolutePoints
            ctx.setLineWidth(1.5)
            // Midpoint ghosts first (drawn under the solid vertex handles).
            // Elbow arrows auto-route, so they don't take manual bends.
            if !e.elbowed && pts.count >= 2 {
                for i in 0..<(pts.count - 1) {
                    let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2,
                                      y: (pts[i].y + pts[i + 1].y) / 2)
                    let v = camera.sceneToView(mid)
                    let hr = CGRect(x: v.x - 4, y: v.y - 4, width: 8, height: 8)
                    ctx.setFillColor(NSColor.white.withAlphaComponent(0.9).cgColor)
                    ctx.fillEllipse(in: hr)
                    ctx.setStrokeColor(purple.withAlphaComponent(0.5).cgColor)
                    ctx.strokeEllipse(in: hr)
                }
            }
            // Real vertices (solid handles).
            ctx.setStrokeColor(purple.cgColor)
            for pt in pts {
                let v = camera.sceneToView(pt)
                let hr = CGRect(x: v.x - 5, y: v.y - 5, width: 10, height: 10)
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillEllipse(in: hr)
                ctx.strokeEllipse(in: hr)
            }
            return
        }

        let purple = NSColor(hex: 0x6965db).cgColor
        ctx.setStrokeColor(purple)
        ctx.setLineWidth(1.5)

        // Single non-linear element: rotated outline + rotation handle.
        if scene.selection.count == 1, let e = scene.element(scene.selection.first!) {
            let rect = e.boundingRect
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let a = CGFloat(e.angle)
            let cornersV = [
                CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
            ].map { camera.sceneToView(rotatePoint($0, around: c, by: a)) }
            ctx.move(to: cornersV[0])
            for i in 1..<4 { ctx.addLine(to: cornersV[i]) }
            ctx.closePath(); ctx.strokePath()

            // Resize handles at the (possibly rotated) corner + edge positions.
            for h in Handle.allCases {
                let cpt = rotatedHandleView(h, e)
                let hr = CGRect(x: cpt.x - 4, y: cpt.y - 4, width: 8, height: 8)
                ctx.setFillColor(NSColor.white.cgColor); ctx.fill(hr)
                ctx.setStrokeColor(purple); ctx.stroke(hr)
            }
            // Rotation handle above the top edge.
            let topMid = camera.sceneToView(rotatePoint(CGPoint(x: rect.midX, y: rect.minY), around: c, by: a))
            let knob = rotationKnobView(for: e)
            ctx.setStrokeColor(purple)
            ctx.move(to: topMid); ctx.addLine(to: knob); ctx.strokePath()
            let kr = CGRect(x: knob.x - 5, y: knob.y - 5, width: 10, height: 10)
            ctx.setFillColor(NSColor.white.cgColor); ctx.fillEllipse(in: kr)
            ctx.setStrokeColor(purple); ctx.strokeEllipse(in: kr)
            return
        }

        // Multi-selection / group: axis-aligned box with corner + edge handles
        // that scale the whole set.
        let r = viewRect(bounds).insetBy(dx: -4, dy: -4)
        ctx.stroke(r)
        for h in Handle.allCases {
            let hr = handleRect(h, in: r)
            ctx.setFillColor(NSColor.white.cgColor); ctx.fill(hr)
            ctx.setStrokeColor(purple); ctx.stroke(hr)
        }
    }

    private func rotatePoint(_ p: CGPoint, around c: CGPoint, by angle: CGFloat) -> CGPoint {
        let s = sin(angle), co = cos(angle)
        let dx = p.x - c.x, dy = p.y - c.y
        return CGPoint(x: c.x + dx * co - dy * s, y: c.y + dx * s + dy * co)
    }

    /// View-space position of an element's rotation knob.
    private func rotationKnobView(for e: Element) -> CGPoint {
        let rect = e.boundingRect
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let above = CGPoint(x: rect.midX, y: rect.minY - 26 / camera.zoom)
        return camera.sceneToView(rotatePoint(above, around: c, by: CGFloat(e.angle)))
    }

    /// View-space center of resize handle `h` on element `e`, rotated with the
    /// element and slightly outset from its box.
    private func rotatedHandleView(_ h: Handle, _ e: Element) -> CGPoint {
        let box = e.boundingRect
        let r = box.insetBy(dx: -4 / camera.zoom, dy: -4 / camera.zoom)
        let x = h.movesLeft ? r.minX : (h.movesRight ? r.maxX : r.midX)
        let y = h.movesTop ? r.minY : (h.movesBottom ? r.maxY : r.midY)
        let c = CGPoint(x: box.midX, y: box.midY)
        return camera.sceneToView(rotatePoint(CGPoint(x: x, y: y), around: c, by: CGFloat(e.angle)))
    }

    private func drawLasso(in ctx: CGContext) {
        guard lassoPoints.count > 1 else { return }
        let pts = lassoPoints.map { camera.sceneToView($0) }
        ctx.setStrokeColor(NSColor(hex: 0x6965db).cgColor)
        ctx.setLineWidth(1.5)
        ctx.setLineDash(phase: 0, lengths: [5, 4])
        ctx.move(to: pts[0]); pts.dropFirst().forEach { ctx.addLine(to: $0) }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
    }

    private func drawLaser(in ctx: CGContext) {
        guard laserPoints.count > 1 else { return }
        let pts = laserPoints.map { camera.sceneToView($0) }
        let n = pts.count
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        // Taper alpha and width from the tail (faint, thin) to the head (bright, thick).
        for i in 1..<n {
            let t = CGFloat(i) / CGFloat(n - 1)
            ctx.setStrokeColor(NSColor.systemRed.withAlphaComponent(0.12 + 0.88 * t).cgColor)
            ctx.setLineWidth(1.5 + 4 * t)
            ctx.move(to: pts[i - 1]); ctx.addLine(to: pts[i])
            ctx.strokePath()
        }
        let head = pts[n - 1]
        ctx.setFillColor(NSColor.systemRed.cgColor)
        ctx.fillEllipse(in: CGRect(x: head.x - 4, y: head.y - 4, width: 8, height: 8))
    }

    /// Hold the full trail briefly, then retract it from the tail toward the head.
    private func startLaserFade() {
        laserFadeTimer?.invalidate()
        laserFadeTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.retractLaser() }
        }
    }

    private func retractLaser() {
        laserFadeTimer?.invalidate()
        laserFadeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.laserPoints.count > 1 {
                    let step = max(1, self.laserPoints.count / 30)   // ~0.5s sweep
                    self.laserPoints.removeFirst(min(step, self.laserPoints.count - 1))
                    self.needsDisplay = true
                } else {
                    self.laserPoints = []
                    self.needsDisplay = true
                    self.laserFadeTimer?.invalidate()
                    self.laserFadeTimer = nil
                }
            }
        }
    }

    private func drawMarquee(in ctx: CGContext) {
        guard let m = marqueeRect else { return }
        let r = viewRect(m)
        ctx.setFillColor(NSColor(hex: 0x6965db, alpha: 0.08).cgColor)
        ctx.fill(r)
        ctx.setStrokeColor(NSColor(hex: 0x6965db).cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(r)
    }

    // MARK: Coordinate helpers

    private func viewPoint(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    private func scenePoint(_ e: NSEvent) -> CGPoint { camera.viewToScene(viewPoint(e)) }
    private func viewRect(_ scene: CGRect) -> CGRect {
        let o = camera.sceneToView(scene.origin)
        return CGRect(x: o.x, y: o.y, width: scene.width * camera.zoom, height: scene.height * camera.zoom)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard isEditing else { return }
        // A click on the canvas itself is outside the live calendar: finish the
        // in-place edit, then handle the click normally.
        if liveCalendar != nil { endLiveCalendar() }
        window?.makeFirstResponder(self)
        commitText()
        commitCellEdit()
        let p = scenePoint(event)

        // Placing points on a multi-point line: each click commits a vertex.
        if multiPointLineId != nil, controller.tool == .line || controller.tool == .arrow {
            handleMultiPointClick(at: p, doubleClick: event.clickCount == 2)
            return
        }

        // Double-click: open a linked element, edit a text element, or start a
        // new text box on empty canvas.
        if event.clickCount == 2 {
            if let hit = scene.hitTest(p, tolerance: 8 / camera.zoom) {
                if hit.type == "cell" { beginEditingCell(hit); return }
                if hit.type == "calendar" { beginLiveCalendar(hit); return }
                if let link = hit.link, !link.isEmpty { openLink(link); return }
                if hit.type == "text" { beginEditingText(hit, at: viewPoint(event)); return }
                if ["rectangle", "ellipse", "diamond"].contains(hit.type) {
                    beginContainerText(hit); return
                }
            }
            beginText(at: p)
            return
        }

        // Single click on a cell's run glyph (top-right of the header) runs it.
        if controller.tool == .select, let hit = scene.hitTest(p, tolerance: 8 / camera.zoom),
           hit.type == "cell", cellRunHitRect(hit).contains(p) {
            runCell(hit.id); return
        }

        dragStart = p
        lastPanPoint = viewPoint(event)

        if spaceDown { drag = .pan; return }

        let tool = controller.tool
        if tool == .hand {
            drag = .pan
        } else if tool == .eraser {
            scene.beginEdit()
            eraseAt(p)
            drag = .erase
        } else if tool == .select {
            beginSelectInteraction(at: p, viewPt: viewPoint(event), shift: event.modifierFlags.contains(.shift))
        } else if tool == .text {
            beginText(at: p)
        } else if tool == .freedraw {
            beginFreedraw(at: p)
        } else if tool == .line || tool == .arrow {
            beginLine(at: p, type: tool == .line ? "line" : "arrow",
                      elbow: tool == .arrow && controller.style.elbowArrow)
        } else if tool == .lasso {
            lassoPoints = [p]; drag = .lasso
        } else if tool == .laser {
            laserFadeTimer?.invalidate(); laserFadeTimer = nil
            laserPoints = [p]; drag = .laser
        } else {
            beginShape(at: p, type: tool.rawValue)  // rectangle / ellipse / diamond / frame
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isEditing else { return }
        let p = scenePoint(event)
        switch drag {
        case .pan:
            let v = viewPoint(event)
            camera.pan(byViewDelta: CGSize(width: v.x - lastPanPoint.x, height: v.y - lastPanPoint.y))
            lastPanPoint = v
            needsDisplay = true
        case .create(let id):
            scene.update(id: id) { e in
                e.width = p.x - dragStart.x
                e.height = p.y - dragStart.y
            }
        case .line(let id):
            scene.update(id: id) { e in
                e.points = [[0, 0], [p.x - e.x, p.y - e.y]]
            }
        case .freedraw(let id):
            scene.update(id: id) { e in
                e.points?.append([p.x - e.x, p.y - e.y])
            }
        case .move(let origins):
            let dx = p.x - dragStart.x, dy = p.y - dragStart.y
            for (id, origin) in origins {
                scene.update(id: id) { e in e.x = origin.x + dx; e.y = origin.y + dy }
            }
            rebuildArrowsBound(to: Set(origins.keys))
            syncBoundTexts(to: Set(origins.keys))
        case .resize(let id, let handle, let start):
            resize(id: id, handle: handle, start: start, to: p)
            rebuildArrowsBound(to: [id])
            syncBoundTexts(to: [id])
        case .resizeGroup(let handle, let start):
            resizeGroup(handle: handle, start: start, to: p)
            let ids = Set(groupSnap.keys)
            rebuildArrowsBound(to: ids)
            syncBoundTexts(to: ids)
        case .vertex(let id, let index):
            guard var pts = scene.element(id)?.absolutePoints, index < pts.count else { break }
            pts[index] = p
            setAbsolutePoints(id, pts)
            renderer.invalidate(id)
        case .marquee(let startScene):
            marqueeRect = CGRect(x: min(startScene.x, p.x), y: min(startScene.y, p.y),
                                 width: abs(p.x - startScene.x), height: abs(p.y - startScene.y))
            needsDisplay = true
        case .erase:
            eraseAt(p)
        case .rotate(let id, let center, let offset):
            let a = atan2(p.y - center.y, p.x - center.x)
            scene.update(id: id) { $0.angle = Double(a - offset) }
            // Keep the bound label co-rotated and attached arrows re-routed.
            syncBoundTexts(to: [id])
            rebuildArrowsBound(to: [id])
        case .lasso:
            lassoPoints.append(p); needsDisplay = true
        case .laser:
            laserPoints.append(p); needsDisplay = true
        case .none:
            break
        }
    }

    /// Keep container-bound text matching its shape's box as it moves/resizes.
    private func syncBoundTexts(to ids: Set<String>) {
        for t in scene.elements where t.type == "text" && t.containerId != nil && ids.contains(t.containerId!) {
            guard let container = scene.element(t.containerId!) else { continue }
            let r = container.rect
            scene.update(id: t.id) { e in
                e.x = r.minX; e.y = r.minY; e.width = r.width; e.height = r.height
                e.angle = container.angle   // label box matches the shape, so same pivot
            }
            renderer.invalidate(t.id)
        }
    }

    // MARK: Frames (containers)

    /// Ids of the elements that belong to the given frame.
    private func frameMembers(_ frameId: String) -> Set<String> {
        Set(scene.elements.filter { $0.frameId == frameId }.map(\.id))
    }

    /// Top-most frame whose rect contains the element's center, if any.
    private func enclosingFrame(of e: Element) -> Element? {
        let c = CGPoint(x: e.boundingRect.midX, y: e.boundingRect.midY)
        return scene.elements.reversed().first { $0.type == "frame" && $0.id != e.id && $0.rect.contains(c) }
    }

    /// After a move/create, update each affected element's frame membership
    /// based on whether it now sits inside a frame.
    private func reassignFrameMembership(_ ids: Set<String>) {
        for id in ids {
            guard let e = scene.element(id), e.type != "frame", e.containerId == nil else { continue }
            let newFrame = enclosingFrame(of: e)?.id
            if e.frameId != newFrame { scene.update(id: id) { $0.frameId = newFrame } }
        }
    }

    /// All element ids sharing the hit element's outermost group (or just it).
    private func groupMembers(of e: Element) -> Set<String> {
        guard let gid = e.groupIds.last else { return [e.id] }
        return Set(scene.elements.filter { $0.groupIds.contains(gid) }.map(\.id))
    }

    private func groupSelection() {
        guard scene.selection.count >= 2 else { return }
        scene.beginEdit()
        let gid = UUID().uuidString
        for id in scene.selection { scene.update(id: id) { $0.groupIds.append(gid) } }
        updateSelectionState()
    }

    private func ungroupSelection() {
        guard !scene.selection.isEmpty else { return }
        scene.beginEdit()
        for id in scene.selection {
            scene.update(id: id) { if !$0.groupIds.isEmpty { $0.groupIds.removeLast() } }
        }
        updateSelectionState()
    }

    private func eraseAt(_ p: CGPoint) {
        if let hit = scene.hitTest(p, tolerance: 6 / camera.zoom) {
            renderer.invalidate(hit.id)
            scene.remove(id: hit.id)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isEditing else { return }
        switch drag {
        case .create(let id):
            finalizeCreatedShape(id)
        case .move(let origins):
            reassignFrameMembership(Set(origins.keys))  // dropped into / out of a frame
        case .marquee:
            if let m = marqueeRect {
                scene.selection = Set(scene.elements(in: m).map(\.id))
            }
            marqueeRect = nil
            updateSelectionState()
            needsDisplay = true
        case .line(let id):
            // A press-release that barely moved is a click: begin multi-point
            // placement instead of finishing a (degenerate) one-segment line.
            if let e = scene.element(id), let a = e.absolutePoints.first, let b = e.absolutePoints.last,
               hypot(b.x - a.x, b.y - a.y) < 6 {
                beginMultiPoint(id)
            } else {
                finalizeLine(id)
            }
        case .vertex(let id, let index):
            // Only endpoints re-bind to shapes; interior bends are kept as-is.
            if let arrow = scene.element(id) {
                let count = arrow.absolutePoints.count
                if index == 0 || index == count - 1 {
                    let isStart = index == 0
                    let pt = isStart ? arrow.absolutePoints.first : arrow.absolutePoints.last
                    if let pt { bindEndpoint(id, isStart: isStart, at: pt) }
                    rebuildArrow(id)
                }
            }
        case .lasso:
            selectInLasso()
            lassoPoints = []
            needsDisplay = true
        case .laser:
            startLaserFade()  // trail retracts from tail → head, then clears
            needsDisplay = true
        case .freedraw(let id):
            reassignFrameMembership([id])
            controller.tool = .select   // revert to the pointer after placing
            updateSelectionState()
        case .resizeGroup:
            reassignFrameMembership(Set(groupSnap.keys))
            groupSnap = [:]
        case .rotate(let id, _, _):
            syncBoundTexts(to: [id])
            rebuildArrowsBound(to: [id])
        default:
            break
        }
        resizeSnapPoints = nil
        resizeSnapFont = nil
        drag = .none
    }

    /// Live preview: while placing a multi-point line, its trailing point tracks
    /// the cursor so the next segment rubber-bands as you move.
    override func mouseMoved(with event: NSEvent) {
        guard isEditing, let id = multiPointLineId, let e = scene.element(id) else { return }
        var pts = e.absolutePoints
        guard !pts.isEmpty else { return }
        pts[pts.count - 1] = scenePoint(event)
        setAbsolutePoints(id, pts)
        renderer.invalidate(id)
        needsDisplay = true
    }

    private func selectInLasso() {
        guard lassoPoints.count >= 3 else { return }
        let poly = lassoPoints
        let ids = scene.elements.filter { e in
            e.containerId == nil && Self.pointInPolygon(CGPoint(x: e.boundingRect.midX, y: e.boundingRect.midY), poly)
        }.map(\.id)
        scene.selection = Set(ids)
        updateSelectionState()
    }

    private static func pointInPolygon(_ p: CGPoint, _ poly: [CGPoint]) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            if (poly[i].y > p.y) != (poly[j].y > p.y),
               p.x < (poly[j].x - poly[i].x) * (p.y - poly[i].y) / (poly[j].y - poly[i].y) + poly[i].x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    // MARK: Interactions

    private func beginSelectInteraction(at p: CGPoint, viewPt: CGPoint, shift: Bool) {
        // Single non-linear element: grab the rotation knob.
        if scene.selection.count == 1, let id = scene.selection.first,
           let e = scene.element(id), e.type != "line", e.type != "arrow" {
            let knob = rotationKnobView(for: e)
            if hypot(viewPt.x - knob.x, viewPt.y - knob.y) <= 9 {
                scene.beginEdit()
                let c = CGPoint(x: e.boundingRect.midX, y: e.boundingRect.midY)
                drag = .rotate(id: id, center: c, offset: atan2(p.y - c.y, p.x - c.x) - CGFloat(e.angle))
                return
            }
        }
        // Single line/arrow: grab a point handle to adjust it, or a midpoint
        // ghost to insert a new bend and drag it.
        if scene.selection.count == 1, let id = scene.selection.first,
           let e = scene.element(id), e.type == "line" || e.type == "arrow" {
            let pts = e.absolutePoints
            // 1. Existing vertices (elbow arrows expose only their two endpoints).
            for (i, pt) in pts.enumerated() {
                if e.elbowed && i != 0 && i != pts.count - 1 { continue }
                let v = camera.sceneToView(pt)
                if hypot(viewPt.x - v.x, viewPt.y - v.y) <= 9 {
                    scene.beginEdit(); drag = .vertex(id: id, index: i); return
                }
            }
            // 2. Midpoint ghost → insert a new vertex there and drag it.
            if !e.elbowed && pts.count >= 2 {
                for i in 0..<(pts.count - 1) {
                    let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2,
                                      y: (pts[i].y + pts[i + 1].y) / 2)
                    let v = camera.sceneToView(mid)
                    if hypot(viewPt.x - v.x, viewPt.y - v.y) <= 9 {
                        scene.beginEdit()
                        var abs = pts; abs.insert(mid, at: i + 1)
                        setAbsolutePoints(id, abs)
                        renderer.invalidate(id)
                        drag = .vertex(id: id, index: i + 1); return
                    }
                }
            }
        }
        // Resize handle hit (single non-linear element) — rotation-aware.
        if scene.selection.count == 1, let id = scene.selection.first,
           let e = scene.element(id), e.type != "line", e.type != "arrow" {
            for h in Handle.allCases {
                let hp = rotatedHandleView(h, e)
                if hypot(viewPt.x - hp.x, viewPt.y - hp.y) <= 7 {
                    scene.beginEdit()
                    resizeSnapPoints = e.type == "freedraw" ? e.absolutePoints : nil
                    // Font-driven elements (compact link labels + free text) scale
                    // their font on resize; snapshot it so scaling doesn't compound.
                    resizeSnapFont = (e.type == "file" || e.type == "text") ? (e.fontSize ?? 16) : nil
                    drag = .resize(id: id, handle: h, start: e.boundingRect)
                    return
                }
            }
        }
        // Group / multi-selection resize: a handle on the shared bounding box
        // scales every selected element together.
        if scene.selection.count >= 2, let sb = selectionBounds() {
            let r = viewRect(sb).insetBy(dx: -4, dy: -4)
            for h in Handle.allCases where handleRect(h, in: r).insetBy(dx: -3, dy: -3).contains(viewPt) {
                scene.beginEdit()
                groupSnap = snapshotSelection()
                drag = .resizeGroup(handle: h, start: sb)
                return
            }
        }
        if let hit = scene.hitTest(p, tolerance: 8 / camera.zoom) {
            let members = groupMembers(of: hit)  // whole group, if grouped
            if shift {
                if scene.selection.isSuperset(of: members) { scene.selection.subtract(members) }
                else { scene.selection.formUnion(members) }
            } else if !scene.selection.contains(hit.id) {
                scene.selection = members
            } else {
                scene.selection.formUnion(members)
            }
            updateSelectionState()
            scene.beginEdit()
            // Moving a frame carries everything inside it.
            var movingIds = scene.selection
            for id in scene.selection where scene.element(id)?.type == "frame" {
                movingIds.formUnion(frameMembers(id))
            }
            let origins = Dictionary(uniqueKeysWithValues:
                scene.elements.filter { movingIds.contains($0.id) }.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) })
            drag = .move(origins: origins)
        } else {
            if !shift { scene.selection.removeAll() }
            updateSelectionState()
            drag = .marquee(startScene: p)
        }
        needsDisplay = true
    }

    private func beginShape(at p: CGPoint, type: String) {
        scene.beginEdit()
        var e = makeElement(type: type, x: p.x, y: p.y, width: 0, height: 0)
        if type == "rectangle" || type == "diamond" {
            e.roundness = controller.style.rounded ? Element.Roundness(type: 3) : nil
        } else if type == "frame" {
            e.text = L("Frame")
            e.backgroundColor = "transparent"
        }
        scene.add(e)
        drag = .create(id: e.id)
    }

    private func beginLine(at p: CGPoint, type: String, elbow: Bool = false) {
        scene.beginEdit()
        var e = makeElement(type: type, x: p.x, y: p.y, width: 0, height: 0)
        e.points = [[0, 0], [0, 0]]
        e.backgroundColor = "transparent"
        e.elbowed = elbow
        // Rounded by default so multi-point lines flow as a smooth curve; elbow
        // arrows stay sharp (right angles).
        e.roundness = elbow ? nil : Element.Roundness(type: 2)
        if type == "arrow" {
            let s = controller.style
            e.startArrowhead = s.startArrowhead == "none" ? nil : s.startArrowhead
            e.endArrowhead = s.endArrowhead == "none" ? nil : s.endArrowhead
        }
        scene.add(e)
        drag = .line(id: e.id)
    }

    /// On release, bind endpoints to any shapes under them and route the arrow.
    private func finalizeLine(_ id: String) {
        guard let arrow = scene.element(id) else { return }
        let abs = arrow.absolutePoints
        guard let start = abs.first, let end = abs.last else { return }
        if hypot(end.x - start.x, end.y - start.y) < 4 { scene.remove(id: id); return }
        // Generous binding radius so dropping NEAR a shape links it.
        bindEndpoint(id, isStart: true, at: start)
        bindEndpoint(id, isStart: false, at: end)
        rebuildArrow(id)
        scene.selection = [id]
        controller.tool = .select   // revert to the pointer after placing
        updateSelectionState()
    }

    private let connectableTypes: Set<String> = ["rectangle", "ellipse", "diamond", "text", "image", "cell", "calendar"]

    private func topShape(at p: CGPoint, excluding excludeId: String, tolerance: CGFloat = 4) -> Element? {
        for e in scene.elements.reversed()
        where e.id != excludeId && connectableTypes.contains(e.type) && !e.locked {
            // A shape's own bound label must not intercept the binding — it sits
            // on top of (and inside) its shape, so resolve to the shape beneath.
            if e.type == "text" && e.containerId != nil { continue }
            if e.hitTest(p, tolerance: tolerance) { return e }
        }
        return nil
    }

    /// Bind one end of an arrow to whatever shape sits under `absPoint`, recording
    /// the welded fixedPoint (or clearing the binding when there's no shape).
    private func bindEndpoint(_ arrowId: String, isStart: Bool, at absPoint: CGPoint) {
        let shape = topShape(at: absPoint, excluding: arrowId, tolerance: 20)
        let fixed = shape.map { ArrowBinding.fixedPoint(of: $0, at: absPoint) }
        scene.update(id: arrowId) { e in
            if isStart {
                e.startBindingId = shape?.id; e.startBindingPoint = fixed
            } else {
                e.endBindingId = shape?.id; e.endBindingPoint = fixed
            }
        }
    }

    /// Set a linear element's points from absolute scene coordinates, keeping the
    /// origin on the first point (points are stored relative to `x,y`).
    private func setAbsolutePoints(_ id: String, _ pts: [CGPoint]) {
        guard let first = pts.first else { return }
        scene.update(id: id) { e in
            e.x = first.x; e.y = first.y
            e.points = pts.map { [Double($0.x - first.x), Double($0.y - first.y)] }
        }
    }

    /// Recompute a bound arrow's endpoints (snapped to shape edges), preserving
    /// any interior bend points. Elbow arrows re-route orthogonally from scratch.
    private func rebuildArrow(_ id: String) {
        guard let arrow = scene.element(id), arrow.type == "arrow" || arrow.type == "line" else { return }
        var pts = arrow.absolutePoints
        guard pts.count >= 2 else { return }
        let startShape = arrow.startBindingId.flatMap { scene.element($0) }
        let endShape = arrow.endBindingId.flatMap { scene.element($0) }
        // Prefer the welded fixedPoint anchor; fall back to the center-ray edge.
        func startAttach(_ s: Element, toward: CGPoint) -> CGPoint {
            arrow.startBindingPoint.map { ArrowBinding.anchorPoint(of: s, fixed: $0) }
                ?? ArrowBinding.edgePoint(of: s, toward: toward)
        }
        func endAttach(_ e: Element, toward: CGPoint) -> CGPoint {
            arrow.endBindingPoint.map { ArrowBinding.anchorPoint(of: e, fixed: $0) }
                ?? ArrowBinding.edgePoint(of: e, toward: toward)
        }

        if arrow.elbowed {
            // Auto-routed: rebuild the whole dogleg between the two shape edges.
            var a = pts.first!, b = pts.last!
            let bCenter = endShape.map { CGPoint(x: $0.boundingRect.midX, y: $0.boundingRect.midY) } ?? b
            let aCenter = startShape.map { CGPoint(x: $0.boundingRect.midX, y: $0.boundingRect.midY) } ?? a
            if let s = startShape { a = startAttach(s, toward: bCenter) }
            if let e = endShape { b = endAttach(e, toward: aCenter) }
            setAbsolutePoints(id, ArrowBinding.elbowRoute(a, b))
        } else {
            // Move only the bound endpoints; aim each at its interior neighbor so
            // the arrow stays anchored to the shape edge while keeping its bends.
            let startTarget = pts.count > 2 ? pts[1]
                : endShape.map { CGPoint(x: $0.boundingRect.midX, y: $0.boundingRect.midY) } ?? pts.last!
            let endTarget = pts.count > 2 ? pts[pts.count - 2]
                : startShape.map { CGPoint(x: $0.boundingRect.midX, y: $0.boundingRect.midY) } ?? pts.first!
            if let s = startShape { pts[0] = startAttach(s, toward: startTarget) }
            if let e = endShape { pts[pts.count - 1] = endAttach(e, toward: endTarget) }
            setAbsolutePoints(id, pts)
        }
        renderer.invalidate(id)
    }

    // MARK: Multi-point line placement (click-to-add-point)

    /// Enter multi-point mode for a freshly-clicked line/arrow: its last point
    /// becomes a preview that follows the cursor until the next click.
    private func beginMultiPoint(_ id: String) {
        guard let e = scene.element(id), let start = e.absolutePoints.first else {
            scene.remove(id: id); return
        }
        multiPointLineId = id
        setAbsolutePoints(id, [start, start])  // committed start + preview point
        window?.acceptsMouseMovedEvents = true
        scene.selection = []
        updateSelectionState()
        renderer.invalidate(id)
        needsDisplay = true
    }

    /// A click while placing points: commit the preview as a real vertex (or
    /// finish if it lands on the last committed point / is a double-click).
    private func handleMultiPointClick(at p: CGPoint, doubleClick: Bool) {
        guard let id = multiPointLineId, let e = scene.element(id) else {
            multiPointLineId = nil; return
        }
        let pts = e.absolutePoints
        let committed = Array(pts.dropLast())   // all but the trailing preview
        if doubleClick || (committed.last.map { hypot(p.x - $0.x, p.y - $0.y) < 8 } ?? false) {
            finishMultiPointLine(); return
        }
        setAbsolutePoints(id, committed + [p, p])  // fix this vertex, start a new preview
        renderer.invalidate(id)
        needsDisplay = true
    }

    /// Commit the multi-point line: drop the trailing preview point, bind the
    /// endpoints to any shapes under them, and select it.
    private func finishMultiPointLine() {
        guard let id = multiPointLineId else { return }
        multiPointLineId = nil
        window?.acceptsMouseMovedEvents = false
        guard let e = scene.element(id) else { return }
        var pts = e.absolutePoints
        if pts.count >= 2 { pts.removeLast() }   // drop preview
        guard pts.count >= 2 else { scene.remove(id: id); needsDisplay = true; return }
        setAbsolutePoints(id, pts)
        bindEndpoint(id, isStart: true, at: pts.first!)
        bindEndpoint(id, isStart: false, at: pts.last!)
        rebuildArrow(id)
        scene.selection = [id]
        controller.tool = .select   // revert to the pointer after placing
        updateSelectionState()
        renderer.invalidate(id)
        needsDisplay = true
    }

    /// Re-route any arrow bound to a shape that just moved (but not arrows that
    /// are themselves being dragged).
    private func rebuildArrowsBound(to movedIds: Set<String>) {
        for e in scene.elements
        where (e.type == "arrow" || e.type == "line") && !movedIds.contains(e.id) {
            if let s = e.startBindingId, movedIds.contains(s) { rebuildArrow(e.id); continue }
            if let en = e.endBindingId, movedIds.contains(en) { rebuildArrow(e.id) }
        }
    }

    private func beginFreedraw(at p: CGPoint) {
        scene.beginEdit()
        var e = makeElement(type: "freedraw", x: p.x, y: p.y, width: 0, height: 0)
        e.points = [[0, 0]]
        e.backgroundColor = "transparent"
        e.simulatePressure = controller.style.pressureSensitive
        scene.add(e)
        drag = .freedraw(id: e.id)
    }

    private func finalizeCreatedShape(_ id: String) {
        guard let e = scene.element(id) else { return }
        // A click without a real drag creates nothing — otherwise the first
        // click of a double-click (to add text) would drop a stray shape.
        if abs(e.width) < 4 && abs(e.height) < 4 {
            scene.remove(id: id)
            return
        }
        // Normalize negative sizes into origin+positive extent.
        scene.update(id: id) { el in
            if el.width < 0 { el.x += el.width; el.width = -el.width }
            if el.height < 0 { el.y += el.height; el.height = -el.height }
        }
        if e.type == "frame" {
            scene.sendToBack(id)            // frames sit behind their contents
        } else {
            reassignFrameMembership([id])   // drawn inside a frame → becomes a member
        }
        scene.selection = [id]
        controller.tool = .select   // revert to the pointer after placing
        updateSelectionState()
    }

    private func resize(id: String, handle: Handle, start: CGRect, to p: CGPoint) {
        guard let element = scene.element(id) else { return }
        let theta = CGFloat(element.angle)
        let cOld = CGPoint(x: start.midX, y: start.midY)
        // Work in the shape's unrotated frame: bring the pointer into it, move the
        // dragged edges, clamp to a minimum size.
        let pLocal = theta == 0 ? p : rotatePoint(p, around: cOld, by: -theta)

        // Pin the opposite edge/corner in WORLD space so a rotated shape grows
        // from the side you grabbed, not from its center.
        let ax = handle.movesLeft ? start.maxX : (handle.movesRight ? start.minX : start.midX)
        let ay = handle.movesTop ? start.maxY : (handle.movesBottom ? start.minY : start.midY)

        var r = start
        if element.type == "calendar" {
            // Calendars scale as a whole: width and height grow together, keeping
            // the 1400 : 880 design ratio (no independent w/h stretch).
            r = CalendarAspect.lockedRect(handle: handle, start: start,
                                          anchor: CGPoint(x: ax, y: ay), pointer: pLocal)
        } else {
            if handle.movesLeft { let nx = min(pLocal.x, r.maxX - 4); r.size.width = r.maxX - nx; r.origin.x = nx }
            if handle.movesRight { r.size.width = max(4, pLocal.x - r.minX) }
            if handle.movesTop { let ny = min(pLocal.y, r.maxY - 4); r.size.height = r.maxY - ny; r.origin.y = ny }
            if handle.movesBottom { r.size.height = max(4, pLocal.y - r.minY) }
        }
        let anchorWorld = theta == 0 ? CGPoint(x: ax, y: ay)
                                     : rotatePoint(CGPoint(x: ax, y: ay), around: cOld, by: theta)
        let m = CGPoint(x: r.midX, y: r.midY)
        let off = CGPoint(x: ax - m.x, y: ay - m.y)
        let rot = theta == 0 ? off : CGPoint(x: off.x * cos(theta) - off.y * sin(theta),
                                             y: off.x * sin(theta) + off.y * cos(theta))
        let cNew = CGPoint(x: anchorWorld.x - rot.x, y: anchorWorld.y - rot.y)
        let newX = cNew.x - r.width / 2, newY = cNew.y - r.height / 2

        switch element.type {
        case "freedraw":
            // Remap every point from the old bounding box into the world-pinned
            // new box (newX/newY), so rotated strokes don't drift while resizing.
            // Source points come from the drag-start snapshot — using the live
            // (already-scaled) points would compound distortion each frame.
            let sx = start.width > 0.5 ? r.width / start.width : 1
            let sy = start.height > 0.5 ? r.height / start.height : 1
            let source = resizeSnapPoints ?? element.absolutePoints
            let pts = source.map { pt in
                CGPoint(x: newX + (pt.x - start.minX) * sx,
                        y: newY + (pt.y - start.minY) * sy)
            }
            guard let origin = pts.first else { return }
            scene.update(id: id) { e in
                e.x = origin.x; e.y = origin.y
                e.points = pts.map { [Double($0.x - origin.x), Double($0.y - origin.y)] }
            }
        case "file":
            // Preview cards scale by box (like image). Compact labels ignore
            // width/height when drawn, so scale their FONT with the drag and
            // refit the box to the new text — otherwise resizing does nothing.
            let isCard = (element.link.map { !$0.contains("://") } ?? false)
                && Settings.linkStyle == "preview"
            if isCard {
                scene.update(id: id) { e in
                    e.x = newX; e.y = newY; e.width = r.width; e.height = r.height
                }
            } else {
                let baseFont = resizeSnapFont ?? (element.fontSize ?? 16)
                let ratio = start.height > 0.5 ? Double(r.height / start.height) : 1
                let newSize = max(8, min(200, baseFont * ratio))
                let textOnly = Settings.linkStyle == "text"
                let label = (textOnly ? "" : element.linkDisplayIcon) + (element.text ?? "")
                let w = (label as NSString).size(
                    withAttributes: [.font: Fonts.handDrawn(size: CGFloat(newSize))]).width + 6
                scene.update(id: id) { e in
                    e.fontSize = newSize
                    e.x = newX; e.y = newY
                    e.width = Double(w); e.height = newSize * 1.3
                }
            }
        case "text" where element.containerId == nil:
            // Excalidraw free-text resize has two modes:
            //  • left/right side handle  → REFLOW: wrap the text to the new width,
            //    keep the font, mark autoResize=false.
            //  • corner / top / bottom  → SCALE the font proportionally.
            let sideOnly = (handle.movesLeft || handle.movesRight)
                && !handle.movesTop && !handle.movesBottom
            let family = element.fontFamily ?? 1
            let lineH = { (sz: Double) in sz * (element.lineHeight ?? 1.25) }
            if sideOnly {
                let fontSize = element.fontSize ?? 20
                let font = Fonts.font(family: family, size: CGFloat(fontSize))
                let source = element.originalText ?? element.text ?? ""
                let minW = 24.0
                let newWidth = max(minW, Double(r.width))
                let wrapped = wrapText(source, font: font, maxWidth: CGFloat(newWidth) - 4)
                let lines = wrapped.components(separatedBy: "\n")
                scene.update(id: id) { e in
                    e.text = wrapped
                    e.originalText = source
                    e.autoResize = false
                    e.width = newWidth
                    e.height = lineH(fontSize) * Double(max(1, lines.count))
                    e.x = newX; e.y = newY
                }
            } else {
                // Scale font by the height ratio (Excalidraw ties font to height).
                let baseFont = resizeSnapFont ?? (element.fontSize ?? 20)
                let ratio = start.height > 0.5 ? Double(r.height / start.height) : 1
                let newSize = max(6, min(400, baseFont * ratio))
                let font = Fonts.font(family: family, size: CGFloat(newSize))
                // A fixed-width (wrapped) box keeps wrapping at the scaled width;
                // an auto box hugs its content.
                if element.autoResize == false, element.width > 8 {
                    let source = element.originalText ?? element.text ?? ""
                    let scaledW = Double(r.width)
                    let wrapped = wrapText(source, font: font, maxWidth: CGFloat(scaledW) - 4)
                    let lines = wrapped.components(separatedBy: "\n")
                    scene.update(id: id) { e in
                        e.fontSize = newSize
                        e.text = wrapped
                        e.width = max(24, scaledW)
                        e.height = newSize * (element.lineHeight ?? 1.25) * Double(max(1, lines.count))
                        e.x = newX; e.y = newY
                    }
                } else {
                    let lines = (element.text ?? "").components(separatedBy: "\n")
                    let wMax = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
                    scene.update(id: id) { e in
                        e.fontSize = newSize
                        e.width = Double(wMax) + 8
                        e.height = newSize * (element.lineHeight ?? 1.25) * Double(max(1, lines.count))
                        e.x = newX; e.y = newY
                    }
                }
            }
        default:
            // Rectangle / ellipse / diamond / image. The renderer fits content
            // to the box.
            scene.update(id: id) { e in
                e.x = newX; e.y = newY; e.width = r.width; e.height = r.height
            }
        }
        renderer.invalidate(id)
    }

    /// Snapshot each selected element's starting geometry for a group resize.
    private func snapshotSelection() -> [String: ElementSnap] {
        var snap: [String: ElementSnap] = [:]
        for e in scene.elements where scene.selection.contains(e.id) {
            snap[e.id] = ElementSnap(rect: e.boundingRect,
                                     points: e.isLinear ? e.absolutePoints : nil,
                                     fontSize: e.fontSize)
        }
        return snap
    }

    /// Scale a whole multi-selection: derive the new group box from the dragged
    /// handle, then remap every member proportionally about the anchored corner.
    private func resizeGroup(handle: Handle, start: CGRect, to p: CGPoint) {
        var r = start
        if handle.movesLeft { let nx = min(p.x, r.maxX - 4); r.size.width = r.maxX - nx; r.origin.x = nx }
        if handle.movesRight { r.size.width = max(4, p.x - r.minX) }
        if handle.movesTop { let ny = min(p.y, r.maxY - 4); r.size.height = r.maxY - ny; r.origin.y = ny }
        if handle.movesBottom { r.size.height = max(4, p.y - r.minY) }
        let sx = start.width  > 0.5 ? r.width  / start.width  : 1
        let sy = start.height > 0.5 ? r.height / start.height : 1
        let fontScale = min(sx, sy)   // text can't distort, so scale uniformly
        for (id, snap) in groupSnap {
            if let pts0 = snap.points {   // line / arrow / freedraw: remap points
                let newPts = pts0.map { pt in
                    CGPoint(x: r.minX + (pt.x - start.minX) * sx,
                            y: r.minY + (pt.y - start.minY) * sy)
                }
                setAbsolutePoints(id, newPts)
            } else {
                scene.update(id: id) { e in
                    e.x = r.minX + (snap.rect.minX - start.minX) * sx
                    e.y = r.minY + (snap.rect.minY - start.minY) * sy
                    e.width  = max(1, snap.rect.width  * sx)
                    e.height = max(1, snap.rect.height * sy)
                    if e.type == "calendar" {
                        // Inside a group scale the calendar keeps its 1400 : 880 ratio too.
                        e.width = max(CalendarAspect.minWidth, e.width)
                        e.height = e.width / CalendarAspect.ratio
                    }
                    if e.type == "text", let fs = snap.fontSize { e.fontSize = max(4, fs * fontScale) }
                    // Compact link labels are font-driven (box is ignored when
                    // drawn) — scale the font and refit the box so they scale
                    // visually in a group too, not just the preview cards.
                    if e.type == "file", let fs = snap.fontSize,
                       !((e.link.map { !$0.contains("://") } ?? false) && Settings.linkStyle == "preview") {
                        let ns = max(8, fs * fontScale)
                        let textOnly = Settings.linkStyle == "text"
                        let label = (textOnly ? "" : e.linkDisplayIcon) + (e.text ?? "")
                        e.fontSize = ns
                        e.width = Double((label as NSString).size(
                            withAttributes: [.font: Fonts.handDrawn(size: CGFloat(ns))]).width) + 6
                        e.height = ns * 1.3
                    }
                }
            }
            renderer.invalidate(id)
        }
    }

    /// Clear everything on the current board (confirmed, undoable with ⌘Z).
    func clearBoard() {
        guard !scene.elements.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = L("Clear this board?")
        alert.informativeText = L("Removes everything on the current board. You can undo with ⌘Z.")
        alert.addButton(withTitle: L("Clear"))
        alert.addButton(withTitle: L("Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        teardownLiveCalendar()
        commitText()
        scene.beginEdit()
        renderer.invalidateAll()
        scene.removeAllElements()
        updateSelectionState()
    }

    /// Called after switching boards: drop cached paths and clear selection UI.
    /// Scene-space point at the visible center (for seeding content at launch).
    func sceneCenter() -> CGPoint {
        camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
    }

    // MARK: Agent surface (BYOK AI chat) — the minimal public API BoardTools
    // drives. One undo step per call; repaint + selection state handled here.

    /// Add elements as one undoable action; optionally select them.
    func agentAdd(_ els: [Element], select: Bool = true) {
        guard !els.isEmpty else { return }
        scene.beginEdit()
        for e in els { scene.add(e) }
        if select { scene.selection = Set(els.map(\.id)) }
        controller.tool = .select
        updateSelectionState()
        startDropAnimation(ids: Set(els.map(\.id)))
        needsDisplay = true
    }

    /// Arbitrary scene mutation as one undoable action.
    func agentMutate(_ body: () -> Void) {
        scene.beginEdit()
        body()
        renderer.invalidateAll()
        updateSelectionState()
        needsDisplay = true
    }

    func agentRunCell(_ id: String) { runCell(id) }
    func agentRebuildArrow(_ id: String) { rebuildArrow(id); renderer.invalidate(id); needsDisplay = true }

    /// Select the given elements and bring them into view.
    func agentShow(_ ids: [String]) {
        scene.selection = Set(ids)
        updateSelectionState()
        if let first = ids.first, ids.count == 1 { focusElement(first) } else { zoomToFit() }
        needsDisplay = true
    }

    func boardDidChange() {
        teardownLiveCalendar()
        renderer.invalidateAll()
        commitText()
        refreshCalendarSnapshots()
        syncFallbackCalendars()
        updateSelectionState()
        updatePipeAnimation()
        needsDisplay = true
    }

    /// The current pan/zoom, so each board tab can keep its own viewport.
    var cameraState: (offset: CGPoint, zoom: CGFloat) {
        get { (camera.offset, camera.zoom) }
        set {
            camera = Camera(offset: newValue.offset, zoom: newValue.zoom)
            needsDisplay = true
        }
    }

    /// Select an element (by id) and center the camera on it, keeping the current
    /// zoom. Used by cross-board search to jump straight to a hit.
    func focusElement(_ id: String) {
        guard let e = scene.element(id) else { return }
        scene.selection = [id]
        let r = e.boundingRect
        let center = CGPoint(x: r.midX, y: r.midY)
        // `offset` is the scene point at the view's top-left; place the element's
        // center at the view's center (zoom unchanged).
        camera.offset = CGPoint(x: center.x - bounds.midX / camera.zoom,
                                y: center.y - bounds.midY / camera.zoom)
        updateSelectionState()
        needsDisplay = true
    }

    /// Drop a linked file node at the center of the current view.
    func addFileNode(path: String) {
        addLink(link: path, name: (path as NSString).lastPathComponent)
    }

    /// Insert an image element from a file path, sized to fit ~320pt.
    func addImage(path: String, at point: CGPoint? = nil) {
        guard let img = NSImage(contentsOfFile: (path as NSString).expandingTildeInPath),
              img.size.width > 0 else { return }
        let maxDim: CGFloat = 320
        let scale = min(1, maxDim / max(img.size.width, img.size.height))
        let w = img.size.width * scale, h = img.size.height * scale
        let center = point ?? camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
        scene.beginEdit()
        var e = makeElement(type: "image", x: center.x - Double(w) / 2, y: center.y - Double(h) / 2,
                            width: Double(w), height: Double(h))
        e.link = path
        e.backgroundColor = "transparent"
        scene.add(e)
        scene.selection = [e.id]
        controller.tool = .select
        updateSelectionState()
    }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "tiff", "tif", "bmp", "webp"]

    /// Drop a link node at a scene point (default view center). How it renders —
    /// QuickLook preview card, icon + name, or colored text — follows the
    /// `Settings.linkStyle` preference (URLs are always compact).
    func addLink(link: String, name: String, at point: CGPoint? = nil) {
        let center = point ?? camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
        let isFilePath = !link.contains("://")
        scene.beginEdit()
        if isFilePath && Settings.linkStyle == "preview" {
            let w = 150.0, h = 172.0
            var e = makeElement(type: "file", x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
            e.text = name; e.link = link; e.backgroundColor = "#ffffff"
            scene.add(e); scene.selection = [e.id]
        } else {
            let size = 16.0
            var e = makeElement(type: "file", x: center.x, y: center.y, width: 10, height: size * 1.3)
            e.text = name; e.link = link; e.backgroundColor = "transparent"; e.fontSize = size
            let label = (Settings.linkStyle == "text" ? "" : e.linkDisplayIcon) + name
            let w = (label as NSString).size(withAttributes: [.font: Fonts.handDrawn(size: CGFloat(size))]).width
            e.x = center.x - Double(w) / 2; e.y = center.y - size * 1.3 / 2; e.width = Double(w) + 6
            scene.add(e); scene.selection = [e.id]
        }
        updateSelectionState()
    }

    /// Re-fit every file/link node to the current `Settings.linkStyle` (card vs
    /// compact), so toggling the preference updates existing nodes too.
    func restyleFileNodes() {
        let style = Settings.linkStyle
        scene.beginEdit()
        for e in scene.elements where e.type == "file" {
            let isFilePath = (e.link.map { !$0.contains("://") } ?? false)
            let center = CGPoint(x: e.rect.midX, y: e.rect.midY)
            if isFilePath && style == "preview" {
                let w = 150.0, h = 172.0
                scene.update(id: e.id) { el in
                    el.x = center.x - w / 2; el.y = center.y - h / 2; el.width = w; el.height = h
                    el.backgroundColor = "#ffffff"
                }
            } else {
                let size = CGFloat(e.fontSize ?? 16)
                let font = e.fontFamily.map { Fonts.font(family: $0, size: size) } ?? Fonts.handDrawn(size: size)
                let label = (style == "text" ? "" : e.linkDisplayIcon) + (e.text ?? "")
                let w = (label as NSString).size(withAttributes: [.font: font]).width
                scene.update(id: e.id) { el in
                    el.x = center.x - Double(w) / 2; el.y = center.y - Double(size) * 1.3 / 2
                    el.width = Double(w) + 6; el.height = Double(size) * 1.3
                    el.backgroundColor = "transparent"
                }
            }
            renderer.invalidate(e.id)
        }
        needsDisplay = true
    }

    private func openLink(_ link: String) {
        // Never hand executable/inline schemes to the OS opener — a planted
        // javascript:/data: link double-clicked would run.
        let lower = link.lowercased()
        for bad in ["javascript:", "data:", "vbscript:"] where lower.hasPrefix(bad) {
            NSSound.beep(); return
        }
        let url: URL? = link.contains("://")
            ? URL(string: link)
            : URL(fileURLWithPath: (link as NSString).expandingTildeInPath)
        if let url { NSWorkspace.shared.open(url) }
    }

    @objc private func thumbnailReady() { needsDisplay = true }

    // MARK: Finder — Quick Look & context menu

    /// The on-disk file URL of the single selected file/image node, if it exists.
    private func selectedFileURL() -> URL? {
        guard scene.selection.count == 1, let id = scene.selection.first, let e = scene.element(id),
              e.type == "file" || e.type == "image",
              let link = e.link, !link.contains("://") else { return nil }
        let path = (link as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    private var quickLookURL: URL?

    private func toggleQuickLook() {
        guard let url = selectedFileURL(), let panel = QLPreviewPanel.shared() else { return }
        quickLookURL = url
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    // These NSResponder overrides are delivered as nonisolated by the SDK, but
    // always run on the main thread — hop onto the main actor to touch the panel
    // and our state (an error under Swift 6.0, a warning under 6.3).
    override nonisolated func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override nonisolated func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.delegate = self
        }
    }
    override nonisolated func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { quickLookURL = nil }
    }

    private var contextPath: String?
    private var contextLink: String?

    override func menu(for event: NSEvent) -> NSMenu? {
        guard isEditing else { return nil }
        let p = camera.viewToScene(viewPoint(event))
        let hit = scene.hitTest(p, tolerance: 8 / camera.zoom)
        // Right-clicking an element outside the current selection retargets to
        // it; right-clicking inside a multi-selection keeps the group.
        if let hit, !scene.selection.contains(hit.id) {
            scene.selection = [hit.id]; updateSelectionState(); needsDisplay = true
        }
        // Locked elements are skipped by normal hit-testing (so a click can't
        // grab them) — scan them explicitly so a right-click can unlock one.
        contextLockId = scene.elements.reversed()
            .first { $0.locked && $0.hitTest(p, tolerance: 8 / camera.zoom) }?.id
        let menu = NSMenu()
        // Link-carrying elements expose file/URL actions.
        if let hit, let link = hit.link {
            contextLink = link
            let isURL = link.contains("://")
            let localPath = isURL ? nil : (link as NSString).expandingTildeInPath
            contextPath = localPath
            let fileExists = localPath.map { FileManager.default.fileExists(atPath: $0) } ?? false
            menu.addItem(withTitle: L("Open"), action: #selector(ctxOpen), keyEquivalent: "")
            if fileExists {
                menu.addItem(withTitle: L("Quick Look"), action: #selector(ctxQuickLook), keyEquivalent: "")
                menu.addItem(withTitle: L("Reveal in Finder"), action: #selector(ctxReveal), keyEquivalent: "")
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: L("Create QR Code"), action: #selector(ctxQRCode), keyEquivalent: "")
            menu.addItem(.separator())
        }
        // A QR image carries its encoded value in the PNG metadata — surface it.
        if let hit, hit.type == "image", let p = hit.link,
           let payload = QRCode.payload(fromPNGAt: (p as NSString).expandingTildeInPath) {
            contextQRPayload = payload
            menu.addItem(withTitle: L("Open QR Link"), action: #selector(ctxOpenQR), keyEquivalent: "")
            menu.addItem(withTitle: L("Copy QR Value"), action: #selector(ctxCopyQR), keyEquivalent: "")
            menu.addItem(.separator())
        }
        // Calendar widgets open their planner editor, and their skin can be
        // switched right here without entering edit mode.
        if let hit, hit.type == "calendar" {
            contextCalendarId = hit.id
            menu.addItem(withTitle: L("Edit Calendar…"), action: #selector(ctxEditCalendar), keyEquivalent: "")
            menu.addItem(withTitle: L("Calendar Settings…"), action: #selector(ctxCalendarSettings), keyEquivalent: "")
            let curPayload = CalendarPayload(json: hit.calendarData) ?? CalendarPayload()
            let current = curPayload.theme
            let lookItem = NSMenuItem(title: L("Calendar Look"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for t in ThemeID.allCases {
                let item = NSMenuItem(title: t.name, action: #selector(ctxCalendarTheme(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = t.rawValue
                item.state = t == current ? .on : .off
                sub.addItem(item)
            }
            lookItem.submenu = sub
            menu.addItem(lookItem)
            let ghostItem = menu.addItem(withTitle: L("Transparent Background"), action: #selector(ctxCalendarTransparent), keyEquivalent: "")
            ghostItem.state = curPayload.backgroundOpacity <= 0.01 ? .on : .off
            menu.addItem(.separator())
        }
        // Any selection (single hit or marquee) can be handed to the assistant.
        if !scene.selection.isEmpty {
            let n = scene.selection.count
            menu.addItem(withTitle: n == 1 ? L("Ask AI About This…") : L("Ask AI About These %@…", String(n)),
                         action: #selector(ctxAskAI), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: L("Duplicate"), action: #selector(ctxDuplicate), keyEquivalent: "d")
            menu.addItem(withTitle: L("Flip Horizontal"), action: #selector(ctxFlipH), keyEquivalent: "")
            menu.addItem(withTitle: L("Flip Vertical"), action: #selector(ctxFlipV), keyEquivalent: "")
            // Arrowhead swap only makes sense when an arrow is in the selection.
            if scene.selection.contains(where: { scene.element($0)?.type == "arrow" }) {
                menu.addItem(withTitle: L("Flip Arrowheads"), action: #selector(ctxFlipArrowheads), keyEquivalent: "")
            }
            menu.addItem(withTitle: L("Lock"), action: #selector(ctxLock), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: L("Delete"), action: #selector(ctxDelete), keyEquivalent: "")
        }
        // Unlock: this specific locked element, and/or everything if any are locked.
        if contextLockId != nil || scene.elements.contains(where: \.locked) {
            if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
            if contextLockId != nil {
                menu.addItem(withTitle: L("Unlock"), action: #selector(ctxUnlock), keyEquivalent: "")
            }
            if scene.elements.contains(where: \.locked) {
                menu.addItem(withTitle: L("Unlock All"), action: #selector(ctxUnlockAll), keyEquivalent: "")
            }
        }
        guard !menu.items.isEmpty else { return nil }
        menu.items.forEach { $0.target = self }
        return menu
    }

    private var contextQRPayload: String?
    private var contextCalendarId: String?
    @objc private func ctxEditCalendar() {
        guard let id = contextCalendarId else { return }
        editCalendar(id)
    }
    @objc private func ctxCalendarSettings() {
        guard let id = contextCalendarId else { return }
        showCalendarSettings(for: id, live: false)
    }
    /// Switch a calendar element's skin from the board (no edit mode needed):
    /// writes the new theme into the payload, exactly as the live editor does.
    /// One-click transparent background: toggles the calendar's paper / wall
    /// fully off (`backgroundOpacity = 0`) or back to solid.
    @objc private func ctxCalendarTransparent() {
        guard let id = contextCalendarId, let e = scene.element(id), e.type == "calendar" else { return }
        var payload = CalendarPayload(json: e.calendarData) ?? CalendarPayload()
        payload.backgroundOpacity = payload.backgroundOpacity > 0.01 ? 0 : 1
        scene.beginEdit()
        scene.update(id: id) { $0.calendarData = payload.jsonString() }
        needsDisplay = true
    }

    @objc private func ctxCalendarTheme(_ sender: NSMenuItem) {
        guard let id = contextCalendarId,
              let raw = sender.representedObject as? String,
              let t = ThemeID(rawValue: raw),
              let e = scene.element(id), e.type == "calendar" else { return }
        var payload = CalendarPayload(json: e.calendarData) ?? CalendarPayload()
        guard payload.theme != t else { return }
        payload.theme = t
        scene.beginEdit()
        scene.update(id: id) { $0.calendarData = payload.jsonString() }
        needsDisplay = true
    }
    @objc private func ctxOpenQR() { if let p = contextQRPayload { openLink(p) } }
    @objc private func ctxCopyQR() {
        guard let p = contextQRPayload else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(p, forType: .string)
    }

    @objc private func ctxOpen() {
        if let link = contextLink { openLink(link) }
    }
    @objc private func ctxQuickLook() { toggleQuickLook() }
    @objc private func ctxReveal() {
        if let p = contextPath { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
    }
    /// Generate a QR code image for the right-clicked element's link and drop it
    /// just to the right of that element.
    @objc private func ctxQRCode() {
        guard let link = contextLink, let png = QRCode.generatePNG(for: link) else { NSSound.beep(); return }
        let anchor = scene.selection.first.flatMap { scene.element($0) }
        let at = anchor.map { CGPoint(x: $0.boundingRect.maxX + 110, y: $0.boundingRect.midY) }
        addImage(path: png, at: at)
    }
    @objc private func ctxDelete() { deleteSelectionAction() }
    @objc private func ctxAskAI() { onAskAI?(Array(scene.selection)) }
    @objc private func ctxDuplicate() { duplicateSelection() }
    @objc private func ctxFlipH() { flipSelection(horizontal: true) }
    @objc private func ctxFlipV() { flipSelection(horizontal: false) }
    @objc private func ctxFlipArrowheads() { flipArrowheads() }
    @objc private func ctxLock() { setLocked(true, ids: scene.selection) }
    @objc private func ctxUnlock() { if let id = contextLockId { setLocked(false, ids: [id]) } }
    @objc private func ctxUnlockAll() {
        setLocked(false, ids: Set(scene.elements.filter(\.locked).map(\.id)))
    }

    private var contextLockId: String?

    // MARK: Lock / duplicate / flip

    /// Toggle the locked flag on a set of elements. Locking clears the selection
    /// (a locked element can no longer be selected); unlocking selects them so
    /// they're immediately usable.
    private func setLocked(_ locked: Bool, ids: Set<String>) {
        guard !ids.isEmpty else { return }
        scene.beginEdit()
        for id in ids { scene.update(id: id) { $0.locked = locked } }
        scene.selection = locked ? [] : ids
        updateSelectionState()
        needsDisplay = true
    }

    /// Copy the current selection (plus any container-bound labels) in place with
    /// a small offset, remapping ids so groups and labels stay wired to the copy.
    private func duplicateSelection() {
        let sel = scene.elements.filter { scene.selection.contains($0.id) }
        guard !sel.isEmpty else { return }
        // Pull in bound labels of any selected container so they duplicate too.
        let selIds = Set(sel.map(\.id))
        let labels = scene.elements.filter { $0.containerId.map(selIds.contains) == true }
        scene.beginEdit()
        var idMap: [String: String] = [:]
        for e in sel + labels where idMap[e.id] == nil { idMap[e.id] = UUID().uuidString }
        // Fresh group ids so the copies form their own independent group(s) rather
        // than merging back into the originals' group (which would make clicking
        // any copy also grab every original).
        var groupMap: [String: String] = [:]
        for e in sel + labels {
            for g in e.groupIds where groupMap[g] == nil { groupMap[g] = UUID().uuidString }
        }
        for e in sel + labels {
            var c = e
            c.id = idMap[e.id]!
            c.x += 20; c.y += 20
            c.version = 1
            c.groupIds = c.groupIds.map { groupMap[$0] ?? $0 }
            if let cid = c.containerId, let n = idMap[cid] { c.containerId = n }
            // Copied frame members follow the copied frame (if the frame itself is
            // in the selection); otherwise they stay in the original frame.
            if let fid = c.frameId, let n = idMap[fid] { c.frameId = n }
            // Duplicates aren't wired to whatever the originals were bound to.
            c.startBindingId = nil; c.endBindingId = nil
            c.startBindingPoint = nil; c.endBindingPoint = nil
            c.boundElements = c.boundElements?.compactMap { be in
                idMap[be.id].map { Element.BoundElement(id: $0, type: be.type) }
            }
            scene.add(c)
        }
        // Select the duplicated top-level elements (labels ride along invisibly).
        scene.selection = Set(sel.map { idMap[$0.id]! })
        controller.tool = .select
        updateSelectionState()
        needsDisplay = true
    }

    /// Mirror the selection about its combined bounding-box center. Box elements
    /// reflect their origin; linear/freedraw elements negate their point deltas.
    private func flipSelection(horizontal: Bool) {
        guard !scene.selection.isEmpty else { return }
        let sel = scene.elements.filter { scene.selection.contains($0.id) }
        guard let union = sel.map(\.boundingRect)
            .reduce(nil, { (acc: CGRect?, r) in acc.map { $0.union(r) } ?? r }) else { return }
        let cx = union.midX, cy = union.midY
        scene.beginEdit()
        // Pass 1 — flip every element's geometry.
        for id in scene.selection {
            scene.update(id: id) { e in
                if e.isLinear, var pts = e.points {
                    for i in pts.indices {
                        if horizontal { pts[i][0] = -pts[i][0] }
                        else if pts[i].count > 1 { pts[i][1] = -pts[i][1] }
                    }
                    e.points = pts
                    if horizontal { e.x = 2 * cx - e.x } else { e.y = 2 * cy - e.y }
                } else {
                    if horizontal { e.x = 2 * cx - e.x - e.width }
                    else { e.y = 2 * cy - e.y - e.height }
                }
            }
            renderer.invalidate(id)
        }
        // Pass 2 — rebuild arrows only after every shape sits in its final
        // position, so a bound arrow snaps to the flipped edge (not the old one).
        for id in scene.selection {
            if let t = scene.element(id)?.type, t == "arrow" || t == "line" { rebuildArrow(id) }
        }
        rebuildArrowsBound(to: scene.selection)
        syncBoundTexts(to: scene.selection)
        updateSelectionState()
        needsDisplay = true
    }

    /// Swap start/end arrowheads on every selected arrow.
    private func flipArrowheads() {
        let arrows = scene.selection.filter { scene.element($0)?.type == "arrow" }
        guard !arrows.isEmpty else { return }
        scene.beginEdit()
        for id in arrows {
            scene.update(id: id) { e in
                let s = e.startArrowhead; e.startArrowhead = e.endArrowhead; e.endArrowhead = s
            }
            renderer.invalidate(id)
        }
        updateSelectionState()
        needsDisplay = true
    }

    /// Bump the font size of selected text (and container labels) by `delta`,
    /// re-fitting free text boxes. ⌘⇧> / ⌘⇧<.
    private func adjustFontSize(_ delta: Double) {
        let textIds = scene.selection.filter {
            let t = scene.element($0)?.type
            return t == "text" || t == "file"
        }
        let labelIds = scene.elements
            .filter { $0.type == "text" && $0.containerId.map(scene.selection.contains) == true }
            .map(\.id)
        let all = Set(textIds + labelIds)
        guard !all.isEmpty else { NSSound.beep(); return }
        scene.beginEdit()
        for id in all {
            scene.update(id: id) { e in
                let ns = max(6, (e.fontSize ?? controller.style.fontSize) + delta)
                e.fontSize = ns
                // Free (unbound) text re-fits its box; bound labels are re-synced
                // to their container below, so leave their box alone.
                if e.type == "text", e.containerId == nil {
                    layoutText(&e, value: e.originalText ?? e.text ?? "")
                }
                // Compact link nodes (URLs) re-fit to the caption; file/folder
                // cards keep their box (matches applyStyleToSelection).
                if e.type == "file", (e.link.map { $0.contains("://") } ?? false) {
                    let font = Fonts.font(family: e.fontFamily ?? 5, size: CGFloat(ns))
                    let display = e.linkDisplayIcon + (e.text ?? "")
                    let w = (display as NSString).size(withAttributes: [.font: font]).width
                    e.width = Double(w) + 6
                    e.height = ns * 1.3
                }
            }
            renderer.invalidate(id)
        }
        if let first = textIds.first, let fs = scene.element(first)?.fontSize {
            controller.style.fontSize = fs
        }
        syncBoundTexts(to: scene.selection)
        updateSelectionState()
        needsDisplay = true
    }

    private func makeElement(type: String, x: Double, y: Double, width: Double, height: Double) -> Element {
        let s = controller.style
        return Element(
            type: type, x: x, y: y, width: width, height: height,
            strokeColor: s.strokeColor, backgroundColor: s.backgroundColor,
            fillStyle: s.fillStyle, strokeWidth: s.strokeWidth, strokeStyle: s.strokeStyle,
            roughness: s.roughness, opacity: s.opacity,
            updated: Date().timeIntervalSince1970 * 1000
        )
    }

    // MARK: Selection / style

    private func updateSelectionState() {
        controller.hasSelection = !scene.selection.isEmpty
        controller.selectionCount = scene.selection.count
        controller.selectionType = scene.selection.first.flatMap { scene.element($0)?.type }
        // Reflect the (first) selected element's style into the inspector.
        if let id = scene.selection.first, let e = scene.element(id) {
            controller.style.strokeColor = e.strokeColor
            controller.style.backgroundColor = e.backgroundColor
            controller.style.backgroundGradient = e.backgroundGradient
            if let ga = e.gradientAngle { controller.style.gradientAngle = ga }
            controller.style.fillStyle = e.fillStyle
            controller.style.strokeWidth = e.strokeWidth
            controller.style.strokeStyle = e.strokeStyle
            controller.style.roughness = e.roughness
            controller.style.opacity = e.opacity
            if let fs = e.fontSize { controller.style.fontSize = fs }
            if let ff = e.fontFamily { controller.style.fontFamily = ff }
            controller.style.rounded = e.roundness != nil
            controller.style.elbowArrow = e.elbowed
            // Only arrows carry arrowhead style — reflecting nil from shapes
            // would flip the default to "none" and new arrows would draw
            // headless from then on.
            if e.type == "arrow" {
                controller.style.startArrowhead = e.startArrowhead ?? "none"
                controller.style.endArrowhead = e.endArrowhead ?? "none"
            }
            if e.type == "freedraw" { controller.style.pressureSensitive = e.simulatePressure ?? true }
        }
    }

    private func applyStyleToSelection(changingFont: Bool) {
        guard !scene.selection.isEmpty else { return }
        scene.beginEdit()
        let s = controller.style
        for id in scene.selection {
            scene.update(id: id) { e in
                e.strokeColor = s.strokeColor
                e.backgroundColor = s.backgroundColor
                if ["rectangle", "ellipse", "diamond"].contains(e.type) {
                    e.backgroundGradient = s.backgroundGradient
                    e.gradientAngle = s.backgroundGradient == nil ? nil : (s.gradientAngle ?? 90)
                }
                e.fillStyle = s.fillStyle
                e.strokeWidth = s.strokeWidth
                e.strokeStyle = s.strokeStyle
                e.roughness = s.roughness
                e.opacity = s.opacity
                if e.type == "rectangle" || e.type == "diamond" {
                    e.roundness = s.rounded ? Element.Roundness(type: 3) : nil
                }
                if e.type == "arrow" {
                    e.elbowed = s.elbowArrow
                    e.startArrowhead = s.startArrowhead == "none" ? nil : s.startArrowhead
                    e.endArrowhead = s.endArrowhead == "none" ? nil : s.endArrowhead
                }
                if e.type == "line" || e.type == "arrow" {
                    // Edges toggle → smooth curve vs. sharp corners (elbow stays sharp).
                    e.roundness = (s.rounded && !e.elbowed) ? Element.Roundness(type: 2) : nil
                }
                if e.type == "freedraw" {
                    e.simulatePressure = s.pressureSensitive
                }
                if e.type == "text", changingFont {
                    e.fontSize = s.fontSize
                    e.fontFamily = s.fontFamily
                    layoutText(&e, value: e.originalText ?? e.text ?? "")
                }
                if e.type == "file" {
                    e.fontSize = s.fontSize
                    e.fontFamily = s.fontFamily
                    // Compact link nodes (URLs) re-fit to the new font; file/folder
                    // cards keep their box and just restyle the caption.
                    let isCard = (e.link.map { !$0.contains("://") } ?? false)
                    if !isCard {
                        let font = Fonts.font(family: s.fontFamily, size: CGFloat(s.fontSize))
                        let display = e.linkDisplayIcon + (e.text ?? "")
                        let w = (display as NSString).size(withAttributes: [.font: font]).width
                        e.width = Double(w) + 6
                        e.height = s.fontSize * 1.3
                    }
                }
            }
            renderer.invalidate(id)
            if let el = scene.element(id), el.type == "arrow" || el.type == "line" { rebuildArrow(id) }
        }
        // If a text element is being edited live, reflect color/size in the editor.
        if let id = editingTextId, scene.selection.contains(id), let tv = textEditor {
            if changingFont {
                tv.setCanvasFont(family: s.fontFamily, size: s.fontSize * camera.zoom,
                                 lineHeight: scene.element(id)?.lineHeight ?? 1.25)
            }
            tv.textColor = NSColor.excalidraw(s.strokeColor)
            tv.insertionPointColor = NSColor.excalidraw(s.strokeColor)
            focusTextEditor(tv)
        }
    }

    /// Toolbar undo/redo — same behavior as ⌘Z / ⇧⌘Z.
    func performUndo() {
        teardownLiveCalendar()
        scene.undo(); renderer.invalidateAll(); updateSelectionState(); needsDisplay = true
    }
    func performRedo() {
        teardownLiveCalendar()
        scene.redo(); renderer.invalidateAll(); updateSelectionState(); needsDisplay = true
    }

    private func deleteSelectionAction() {
        guard !scene.selection.isEmpty else { return }
        teardownLiveCalendar()
        scene.beginEdit()
        let sel = scene.selection
        sel.forEach { renderer.invalidate($0) }
        // Bound labels are cascade-deleted with their container — drop their
        // cached paths too so nothing ghosts.
        for t in scene.elements where t.containerId.map(sel.contains) == true {
            renderer.invalidate(t.id)
        }
        scene.removeSelected()
        updateSelectionState()
    }

    // MARK: Clipboard

    /// Copy selected elements to the in-app clipboard; also put any text on the
    /// system pasteboard so it can be pasted into other apps.
    private func copySelection() {
        let sel = scene.elements.filter { scene.selection.contains($0.id) }
        guard !sel.isEmpty else { return }
        clipboard = sel
        let texts = sel.compactMap(\.text).filter { !$0.isEmpty }
        if !texts.isEmpty {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(texts.joined(separator: "\n"), forType: .string)
        }
        // Remember the pasteboard state at copy time. If it changes (the user
        // copies something in another app), paste prefers the system pasteboard
        // instead of re-pasting this stale in-app selection.
        clipboardChangeCount = NSPasteboard.general.changeCount
    }

    /// Paste in-app elements (offset), or system-clipboard text as a text box.
    private func paste() {
        // NOTE: beginEdit happens per-branch — the chart-wheel path defers its
        // snapshot to the wheel's completion so a cancelled paste (or the wait
        // for a pick) doesn't leave a phantom no-op undo step.
        // The in-app clipboard only wins if nothing was copied elsewhere since.
        let systemChanged = NSPasteboard.general.changeCount != clipboardChangeCount
        if !clipboard.isEmpty && !systemChanged {
            scene.beginEdit()
            var newIds: [String] = []
            for var e in clipboard {
                e.id = UUID().uuidString
                e.x += 20; e.y += 20
                e.version = 1
                e.startBindingId = nil; e.endBindingId = nil // copies aren't linked
                e.startBindingPoint = nil; e.endBindingPoint = nil
                scene.add(e)
                newIds.append(e.id)
            }
            // Offset the buffer so repeated pastes cascade.
            clipboard = clipboard.map { var c = $0; c.x += 20; c.y += 20; return c }
            scene.selection = Set(newIds)
        } else if let str = NSPasteboard.general.string(forType: .string), !str.isEmpty {
            let center = camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
            // Tabular data → open the Liquid Glass wheel to pick a chart type.
            if let sheet = ChartMaker.parse(str) {
                chartWheel.present(options: chartWheelOptions()) { [weak self] choice in
                    guard let self, let choice else { return }   // cancelled
                    self.scene.beginEdit()
                    switch choice {
                    case "text":  self.insertTextBox(str, center: center)
                    case "table": self.insertTable(str, center: center)
                    default:      self.insertChart(sheet, type: choice, center: center)
                    }
                }
                return
            }
            scene.beginEdit()
            insertTextBox(str, center: center)
        }
        updateSelectionState()
    }

    private func insertTextBox(_ str: String, center: CGPoint) {
        // Match freshly-typed text: the user's current hand-drawn font + size, so
        // pasted text isn't rendered in a thin face that reads as "too small".
        let size = controller.style.fontSize
        let family = controller.style.fontFamily
        let font = Fonts.font(family: family, size: CGFloat(size))
        // Free text only renders its explicit newlines (Excalidraw never soft-
        // wraps it), so long pasted prose is reflowed to a readable column by
        // baking soft wraps into hard breaks. Short text is left untouched.
        let maxWidth: CGFloat = 480
        let longest = str.components(separatedBy: "\n")
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let didWrap = longest > maxWidth
        let body = didWrap ? wrapText(str, font: font, maxWidth: maxWidth) : str
        let lines = body.components(separatedBy: "\n")
        let width = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 80
        var e = makeElement(type: "text", x: center.x, y: center.y, width: 0, height: 0)
        e.text = body
        e.originalText = str            // unwrapped, so editing/resize can re-flow
        e.fontSize = size
        e.fontFamily = family
        e.strokeColor = controller.style.strokeColor
        // Wrapped prose becomes a fixed-width box (reflows on resize/edit);
        // short text stays auto-sized to its content.
        e.autoResize = didWrap ? false : nil
        e.width = didWrap ? Double(maxWidth) + 4 : Double(width) + 8
        e.height = size * 1.25 * Double(lines.count)
        scene.add(e)
        scene.selection = [e.id]
        updateSelectionState()
    }

    /// Reflow text so no line exceeds `maxWidth`, breaking at word boundaries
    /// (CoreText) and preserving existing paragraph breaks.
    private func wrapText(_ str: String, font: NSFont, maxWidth: CGFloat) -> String {
        var out: [String] = []
        for paragraph in str.components(separatedBy: "\n") {
            if paragraph.isEmpty { out.append(""); continue }
            let attr = NSAttributedString(string: paragraph, attributes: [.font: font])
            let ts = CTTypesetterCreateWithAttributedString(attr)
            let ns = paragraph as NSString
            let length = ns.length
            var start = 0
            while start < length {
                let count = CTTypesetterSuggestLineBreak(ts, start, Double(maxWidth))
                guard count > 0 else { break }
                let line = ns.substring(with: NSRange(location: start, length: count))
                out.append(line.trimmingCharacters(in: .whitespaces))
                start += count
            }
        }
        return out.joined(separator: "\n")
    }

    /// Chart types offered in the paste wheel, plus Table and a "paste as text".
    private func chartWheelOptions() -> [ChartWheelOption] {
        let titles = ["bar": L("Bar"), "line": AppLanguage.preferred == .english ? "Line" : L("Line chart"), "hbar": L("Horizontal"),
                      "step": L("Step"), "scatter": L("Scatter"), "lollipop": L("Lollipop")]
        return ChartMaker.types.map { ChartWheelOption(type: $0, title: titles[$0] ?? $0.capitalized) }
            + [ChartWheelOption(type: "table", title: L("Table")),
               ChartWheelOption(type: "text", title: L("Text"))]
    }

    /// Add a native hand-drawn table from pasted grid data, grouped and selected.
    private func insertTable(_ str: String, center: CGPoint) {
        guard let cells = ChartMaker.cells(str) else { insertTextBox(str, center: center); return }
        let els = TableMaker.elements(cells, center: center)
        guard !els.isEmpty else { insertTextBox(str, center: center); return }
        var ids = Set<String>()
        for e in els { scene.add(e); ids.insert(e.id) }
        scene.selection = ids
        controller.tool = .select
        updateSelectionState()
        startDropAnimation(ids: ids)
        needsDisplay = true
    }

    /// Add a generated chart's elements, grouped and selected.
    private func insertChart(_ sheet: ChartMaker.Spreadsheet, type: String, center: CGPoint) {
        let els = ChartMaker.elements(sheet, type: type, center: center)
        var ids = Set<String>()
        for e in els { scene.add(e); ids.insert(e.id) }
        scene.selection = ids
        controller.tool = .select
        updateSelectionState()
        needsDisplay = true
    }


    // MARK: Keyboard

    // Cmd-shortcuts arrive here (not keyDown). Without an app menu they'd
    // otherwise be dropped. Returning true marks them handled.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // While a text/code editor is focused, route clipboard + select-all +
        // undo to it (the canvas otherwise grabs ⌘C/V/X/A/Z for elements, and
        // there's no Edit menu to dispatch them, so paste would do nothing).
        if event.modifierFlags.contains(.command),
           let editor = window?.firstResponder as? NSText {
            switch event.charactersIgnoringModifiers {
            case "v": editor.paste(nil); return true
            case "c": editor.copy(nil); return true
            case "x": editor.cut(nil); return true
            case "a": editor.selectAll(nil); return true
            case "z":
                if event.modifierFlags.contains(.shift) { editor.undoManager?.redo() }
                else { editor.undoManager?.undo() }
                return true
            default: break
            }
        }
        guard isEditing, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let shift = event.modifierFlags.contains(.shift)
        switch event.charactersIgnoringModifiers {
        case "z": shift ? scene.redo() : scene.undo()
                  renderer.invalidateAll(); updateSelectionState(); return true
        case "c": copySelection(); return true
        case "x": copySelection(); deleteSelectionAction(); return true
        case "v": paste(); return true
        case "a": scene.selection = Set(scene.elements.map(\.id))
                  updateSelectionState(); needsDisplay = true; return true
        case "d": duplicateSelection(); return true
        case ">", "<": adjustFontSize(event.charactersIgnoringModifiers == ">" ? 2 : -2); return true
        case "g": shift ? ungroupSelection() : groupSelection(); needsDisplay = true; return true
        case "\r": shift ? runGraph() : runSelectedCell(); return true   // ⌘↵ cell, ⌘⇧↵ whole graph
        default: return super.performKeyEquivalent(with: event)
        }
    }

    override func keyDown(with event: NSEvent) {
        guard isEditing else { return super.keyDown(with: event) }
        // While placing a multi-point line, Return / Enter / Esc finish it.
        if multiPointLineId != nil, [36, 76, 53].contains(event.keyCode) {
            finishMultiPointLine(); return
        }
        if event.keyCode == 49 { // space → Quick Look a selected file, else arm pan
            if selectedFileURL() != nil { toggleQuickLook(); return }
            spaceDown = true; return
        }
        let cmd = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        let option = event.modifierFlags.contains(.option)
        // "?" opens the shortcuts window; "/" opens the file-link search.
        // (charactersIgnoringModifiers keeps Shift, so ⇧/ reads as "?", not "/".)
        if event.charactersIgnoringModifiers == "?" { controller.openShortcutsAction?(); return }
        if event.charactersIgnoringModifiers == "/" { onSlashSearch?(); return }
        // ⇧1 fits the whole board to the view.
        if shift, event.keyCode == 18 { zoomToFit(); return }
        if cmd, let ch = event.charactersIgnoringModifiers {
            switch ch {
            case "z": shift ? scene.redo() : scene.undo()
                      renderer.invalidateAll(); updateSelectionState(); return
            case "c": copySelection(); return
            case "x": copySelection(); deleteSelectionAction(); return
            case "v": paste(); return
            case "a": scene.selection = Set(scene.elements.map(\.id)); updateSelectionState(); needsDisplay = true; return
            case "0": resetZoom(); return
            case "=", "+":
                camera.zoom(by: 1.1, around: CGPoint(x: bounds.midX, y: bounds.midY)); needsDisplay = true; return
            case "-":
                camera.zoom(by: 1 / 1.1, around: CGPoint(x: bounds.midX, y: bounds.midY)); needsDisplay = true; return
            case "k": controller.linkURLAction?(); return
            // ⌘B (board rail) and ⌘F (search sidebar) are handled app-wide in
            // AppDelegate's key monitor so they also CLOSE while a panel is key.
            case "e": controller.openExportAction?(); return
            case "d": duplicateSelection(); return
            case ">", "<": adjustFontSize(ch == ">" ? 2 : -2); return   // ⌘⇧> / ⌘⇧<
            default: break
            }
        }
        // Rebindable in-app shortcuts (Configure Hotkeys): save now / new board.
        let eventMods = Shortcut.carbonMods(event.modifierFlags)
        if eventMods != 0 {
            if UInt32(event.keyCode) == Settings.saveKeyCode && eventMods == Settings.saveMods {
                controller.saveNowAction?(); return
            }
            if UInt32(event.keyCode) == Settings.newBoardKeyCode && eventMods == Settings.newBoardMods {
                controller.addTab?(); return
            }
        }
        // ⌥Arrow nudges the camera around the canvas.
        if option {
            switch event.keyCode {
            case 123: panCanvas(40, 0); return   // left
            case 124: panCanvas(-40, 0); return  // right
            case 126: panCanvas(0, 40); return   // up
            case 125: panCanvas(0, -40); return  // down
            default: break
            }
        }
        // Plain arrows nudge the selection (1pt, ⇧ = 10pt). A burst of presses
        // coalesces into one undo step.
        if !scene.selection.isEmpty, !cmd, !option,
           [123, 124, 125, 126].contains(Int(event.keyCode)) {
            let step: Double = shift ? 10 : 1
            let (dx, dy): (Double, Double) = switch Int(event.keyCode) {
            case 123: (-step, 0)
            case 124: (step, 0)
            case 126: (0, -step)
            default:  (0, step)
            }
            let now = CACurrentMediaTime()
            if now - lastNudgeTime > 0.8 { scene.beginEdit() }
            lastNudgeTime = now
            for id in scene.selection {
                scene.update(id: id) { $0.x += dx; $0.y += dy }
            }
            rebuildArrowsBound(to: scene.selection)
            syncBoundTexts(to: scene.selection)
            needsDisplay = true
            return
        }
        switch event.keyCode {
        case 51, 117: deleteSelectionAction(); return // delete / fwd-delete
        case 53: scene.selection.removeAll(); updateSelectionState(); needsDisplay = true; return // esc
        case 36, 76: editSelectedText(); return       // return / enter → edit selected text
        default: break
        }
        if let ch = event.charactersIgnoringModifiers?.first,
           let tool = Tool.allCases.first(where: { $0.key == ch }) {
            controller.tool = tool
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceDown = false }
    }

    // MARK: Zoom & pan shortcuts

    /// Fit every element on the board into the view (⇧1), with a little padding.
    private func zoomToFit() {
        guard bounds.width > 0, bounds.height > 0, let content = Export.contentBounds(scene.elements) else { return }
        let z = max(Camera.minZoom, min(Camera.maxZoom,
                    min(bounds.width / (content.width + 80), bounds.height / (content.height + 80))))
        camera.zoom = z
        camera.offset = CGPoint(x: content.midX - (bounds.width / 2) / z,
                                y: content.midY - (bounds.height / 2) / z)
        needsDisplay = true
    }

    /// Reset to 1× while keeping whatever's at the view center in place (⌘0).
    private func resetZoom() {
        let c = camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
        camera.zoom = 1
        camera.offset = CGPoint(x: c.x - bounds.midX, y: c.y - bounds.midY)
        needsDisplay = true
    }

    /// Nudge the camera by a view-space delta (⌥Arrow).
    private func panCanvas(_ dx: CGFloat, _ dy: CGFloat) {
        camera.pan(byViewDelta: CGSize(width: dx, height: dy))
        needsDisplay = true
    }

    /// Return / Enter on a single selected element edits its text.
    private func editSelectedText() {
        guard scene.selection.count == 1, let id = scene.selection.first, let e = scene.element(id) else { return }
        if e.type == "text" { beginEditingText(e) }
        else if ["rectangle", "ellipse", "diamond"].contains(e.type) { beginContainerText(e) }
        else if e.type == "cell" { beginEditingCell(e) }
        else if e.type == "calendar" { beginLiveCalendar(e) }
    }

    override func scrollWheel(with event: NSEvent) {
        guard isEditing else { return }
        if event.modifierFlags.contains(.command) {
            let factor = 1 - event.scrollingDeltaY * 0.01
            camera.zoom(by: factor, around: viewPoint(event))
        } else {
            camera.pan(byViewDelta: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        }
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        guard isEditing else { return }
        camera.zoom(by: 1 + event.magnification, around: viewPoint(event))
        needsDisplay = true
    }

    // MARK: Text editing

    private func beginText(at p: CGPoint) {
        scene.beginEdit()
        var e = makeElement(type: "text", x: p.x, y: p.y, width: 0, height: 0)
        e.text = ""
        e.fontSize = controller.style.fontSize
        e.fontFamily = controller.style.fontFamily
        e.strokeColor = controller.style.strokeColor
        scene.add(e)
        scene.selection = [e.id]
        presentTextEditor(for: e)
    }

    /// Add/edit text bound inside a shape (centered, wrapping to the shape).
    private func beginContainerText(_ shape: Element) {
        if let existing = scene.elements.first(where: { $0.type == "text" && $0.containerId == shape.id }) {
            beginEditingText(existing)
            return
        }
        scene.beginEdit()
        let r = shape.rect
        var e = makeElement(type: "text", x: r.minX, y: r.minY, width: r.width, height: r.height)
        e.text = ""
        e.fontSize = controller.style.fontSize
        e.fontFamily = controller.style.fontFamily
        e.strokeColor = controller.style.strokeColor
        e.containerId = shape.id
        e.textAlign = "center"
        e.verticalAlign = "middle"
        scene.add(e)
        scene.selection = [shape.id]
        presentTextEditor(for: e)
    }

    /// Edit an existing text element in place (double-click).
    private func beginEditingText(_ e: Element, at click: CGPoint? = nil) {
        scene.beginEdit()
        scene.selection = [e.id]
        updateSelectionState()
        presentTextEditor(for: e, click: click)
    }

    private func focusTextEditor(_ editor: TextBoxView) {
        guard let window else { return }
        if window.isVisible && !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        window.makeKey()
        if window.makeFirstResponder(editor), window.firstResponder === editor { return }
        // A panel may still be resigning its field editor. Retry once, only
        // while this edit is current and no other control has taken focus.
        DispatchQueue.main.async { [weak self, weak editor, weak window] in
            guard let self, let editor, let window, self.isEditing,
                  self.textEditor === editor, editor.window === window,
                  window.firstResponder === self || window.firstResponder === window ||
                  window.firstResponder == nil else { return }
            window.makeFirstResponder(editor)
        }
    }

    private func presentTextEditor(for e: Element, click: CGPoint? = nil) {
        if let current = textEditor {
            if editingTextId == e.id { focusTextEditor(current); return }
            commitText()
        }
        let size = CGFloat(e.fontSize ?? 20) * camera.zoom
        let lineH = size * 1.25
        // Edit the UNWRAPPED text; a fixed-width box re-wraps it live (the editor
        // tracks the box width) and on commit.
        let existing = e.originalText ?? e.text ?? ""
        let displayLines = max(1, (e.text ?? existing).components(separatedBy: "\n").count)
        let bound = e.containerId != nil
        let fixedWidth = !bound && e.autoResize == false && e.width > 8
        let frame: NSRect
        if bound {
            // Centered inside the container's box.
            let origin = camera.sceneToView(CGPoint(x: e.x, y: e.y))
            frame = NSRect(x: origin.x + 6, y: origin.y + 2,
                           width: max(40, e.width * camera.zoom - 12),
                           height: max(lineH + 8, e.height * camera.zoom - 4))
        } else {
            let origin = camera.sceneToView(CGPoint(x: e.x, y: e.y))
            let w = fixedWidth ? e.width * camera.zoom : max(240, e.width * camera.zoom + 40)
            frame = NSRect(x: origin.x, y: origin.y,
                           width: w, height: lineH * CGFloat(displayLines) + 8)
        }
        // Build the text view via its designated initializer with an explicit
        // container so it lays out and edits reliably outside a scroll view
        // (a bare `init(frame:)` left the container unsized — the editor showed
        // up empty/unusable, which is why double-click "did nothing").
        let container = NSTextContainer(size: NSSize(width: frame.width, height: 1_000_000))
        container.widthTracksTextView = true
        let layout = NSLayoutManager()
        layout.addTextContainer(container)
        let storage = NSTextStorage()
        storage.addLayoutManager(layout)
        let tv = TextBoxView(frame: frame, textContainer: container)
        tv.minSize = NSSize(width: 0, height: frame.height)
        tv.maxSize = NSSize(width: frame.width, height: 1_000_000)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.string = existing
        tv.isRichText = false
        tv.alignment = bound ? .center : .left
        tv.setCanvasFont(family: e.fontFamily ?? 1, size: size, lineHeight: e.lineHeight ?? 1.25)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.allowsUndo = true
        tv.textContainerInset = NSSize(width: 2, height: 2)
        // Match the board backdrop so the editor blends (transparent/wash/white).
        tv.drawsBackground = editBoardOpacity > 0.02
        tv.backgroundColor = NSColor.white.withAlphaComponent(editBoardOpacity)
        tv.textColor = NSColor.excalidraw(e.strokeColor)
        tv.insertionPointColor = NSColor.excalidraw(e.strokeColor)
        tv.onCommit = { [weak self] in self?.commitText() }
        addSubview(tv)
        textEditor = tv
        editingTextId = e.id
        focusTextEditor(tv)
        var insertion = (existing as NSString).length
        // Preserve append-at-end for short notes. On tall notes the end may
        // be outside the canvas, so start at the double-click instead.
        if let click, tv.frame.maxY > visibleRect.maxY {
            insertion = tv.characterIndexForInsertion(at: tv.convert(click, from: self))
        }
        tv.setSelectedRange(NSRange(location: insertion, length: 0))
        needsDisplay = true
    }

    private func layoutText(_ e: inout Element, value: String) {
        e.originalText = value
        e.text = value
        guard e.containerId == nil else { return }
        let size = e.fontSize ?? 20
        let font = Fonts.font(family: e.fontFamily ?? 1, size: size)
        let fixed = e.autoResize == false && e.width > 8
        let display = fixed ? wrapText(value, font: font, maxWidth: e.width - 4) : value
        e.text = display
        let lines = display.components(separatedBy: "\n")
        if !fixed {
            let width = lines.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            e.width = width + 8
        }
        e.height = size * (e.lineHeight ?? 1.25) * Double(lines.count)
    }

    private func commitText() {
        guard let tv = textEditor, let id = editingTextId else { return }
        let value = tv.string
        if value.isEmpty {
            scene.remove(id: id)
        } else {
            scene.update(id: id) { e in layoutText(&e, value: value) }
            renderer.invalidate(id)
        }
        tv.removeFromSuperview()
        if isEditing { window?.makeFirstResponder(self) }
        textEditor = nil
        editingTextId = nil
        controller.tool = .select
        needsDisplay = true
    }

    // MARK: Live cells

    private static func starterCode(_ lang: String) -> String {
        switch lang {
        case "python": return "import platform\nprint('Hello from', platform.system())\nprint('squares:', [x*x for x in range(8)])"
        case "javascript": return "console.log('Hello from Node', process.version)"
        case "ruby": return "puts \"Hello from Ruby #{RUBY_VERSION}\""
        default: return "echo \"Hello from Whitespace\"\ndate \"+%A %H:%M\""
        }
    }

    /// Drop a runnable cell at the view center.
    // MARK: Search highlight + library stencils

    /// Replace the set of search-highlighted elements and repaint if it changed.
    func setSearchHighlights(_ ids: Set<String>) {
        guard ids != searchHighlights else { return }
        searchHighlights = ids
        needsDisplay = true
    }

    /// Yellow wash behind every element the sidebar search matched (current board).
    private func drawSearchHighlights(in ctx: CGContext) {
        guard !searchHighlights.isEmpty else { return }
        ctx.saveGState()
        ctx.setFillColor(NSColor(hex: 0xffd43b).withAlphaComponent(0.38).cgColor)
        for id in searchHighlights {
            guard let e = scene.element(id) else { continue }
            let r = e.boundingRect
            let a = camera.sceneToView(CGPoint(x: r.minX, y: r.minY))
            let b = camera.sceneToView(CGPoint(x: r.maxX, y: r.maxY))
            let vr = CGRect(x: min(a.x, b.x) - 4, y: min(a.y, b.y) - 3,
                            width: abs(b.x - a.x) + 8, height: abs(a.y - b.y) + 6)
            ctx.fill(vr)
        }
        ctx.restoreGState()
    }

    /// Drop a Library stencil (by id) at the current view center and select it.
    func insertStencil(_ id: String) {
        switch id {
        case "python", "shell", "javascript", "ruby": insertCell(language: id); return
        case "test": insertTestCell(); return
        case "chart":
            let center = camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
            if let sheet = ChartMaker.parse("Quarter\tValue\nQ1\t12\nQ2\t19\nQ3\t9\nQ4\t23") {
                insertChart(sheet, type: "bar", center: center)
            }
            return
        default: break
        }
        // Bundled hand-drawn architecture components (System Design library).
        if let comp = StencilLibrary.component(id: id) { dropComponent(comp.elements); return }
        // User-saved stencils (Library → Personal).
        if let cs = controller.customStencils.first(where: { $0.id == id }) { dropComponent(cs.elements); return }

        let center = camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
        scene.beginEdit()
        var added: [String] = []
        func drop(_ type: String, _ w: Double, _ h: Double, rounded: Bool = false) {
            var e = makeElement(type: type, x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
            if rounded && (type == "rectangle" || type == "diamond") { e.roundness = Element.Roundness(type: 3) }
            scene.add(e); added.append(e.id)
        }
        switch id {
        case "rectangle": drop("rectangle", 140, 90)
        case "rounded":   drop("rectangle", 140, 90, rounded: true)
        case "ellipse":   drop("ellipse", 130, 90)
        case "diamond":   drop("diamond", 130, 100)
        case "pill":      drop("rectangle", 150, 52, rounded: true)
        case "decision":  drop("diamond", 140, 100)
        case "connector", "curved":
            var e = makeElement(type: "arrow", x: center.x - 70, y: center.y, width: 140, height: 0)
            e.endArrowhead = "arrow"
            if id == "curved" {
                e.roundness = Element.Roundness(type: 2)
                e.points = [[0, 0], [70, -34], [140, 0]]
            } else {
                e.points = [[0, 0], [140, 0]]
            }
            scene.add(e); added.append(e.id)
        default: drop("rectangle", 140, 90)
        }
        scene.selection = Set(added)
        controller.tool = .select
        updateSelectionState()
        startDropAnimation(ids: Set(added))
        needsDisplay = true
    }

    /// Snapshot the current selection as reusable stencil elements: copies of the
    /// selected elements translated so their combined bounding box is centered on
    /// the origin (matching the bundled stencils). Returns nil if nothing's picked.
    func captureSelectionAsStencil() -> [Element]? {
        let sel = scene.elements.filter { scene.selection.contains($0.id) }
        guard let first = sel.first else { return nil }
        let box = sel.dropFirst().reduce(first.boundingRect) { $0.union($1.boundingRect) }
        let cx = box.midX, cy = box.midY
        return sel.map { var c = $0; c.x -= cx; c.y -= cy; return c }
    }

    /// Drop a multi-element stencil (bundled or user-saved): clone its elements
    /// to the view center with fresh ids and a shared group id, then select them.
    private func dropComponent(_ elements: [Element]) {
        let center = camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
        scene.beginEdit()
        let gid = UUID().uuidString
        let now = Date().timeIntervalSince1970 * 1000
        // Fresh id per element, keeping internal cross-references intact (a bound
        // text's containerId, arrow bindings, boundElements) so composites that
        // reference each other survive the clone.
        let idMap = Dictionary(uniqueKeysWithValues: elements.map { ($0.id, UUID().uuidString) })
        var added: [String] = []
        for var e in elements {
            e.id = idMap[e.id] ?? UUID().uuidString
            e.x += center.x
            e.y += center.y
            e.groupIds = [gid]
            e.containerId = e.containerId.flatMap { idMap[$0] }
            e.startBindingId = e.startBindingId.flatMap { idMap[$0] }
            e.endBindingId = e.endBindingId.flatMap { idMap[$0] }
            e.boundElements = e.boundElements?.compactMap { b in
                idMap[b.id].map { Element.BoundElement(id: $0, type: b.type) }
            }
            e.versionNonce = Int.random(in: 1...2_000_000_000)
            e.updated = now
            scene.add(e); added.append(e.id)
        }
        scene.selection = Set(added)
        controller.tool = .select
        updateSelectionState()
        startDropAnimation(ids: Set(added))
        needsDisplay = true
    }

    func insertCell(language: String = "shell") {
        let center = camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
        scene.beginEdit()
        var e = makeElement(type: "cell", x: center.x - 230, y: center.y - 110, width: 460, height: 220)
        e.cellLanguage = language
        e.text = Self.starterCode(language)
        e.backgroundColor = "transparent"
        scene.add(e)
        scene.selection = [e.id]
        controller.tool = .select
        updateSelectionState()
        needsDisplay = true
    }

    /// Drop a calendar widget at the view center. It is a snapshot of the
    /// original Big Desktop Calendar (`CalendarRootView`); double-click it (or
    /// Return) to open the same UI live in a window and edit it.
    func insertCalendar(preset: String = "") {
        let center = camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
        let size = CGSize(width: 1120, height: 704)   // 1400 × 880 design ratio
        scene.beginEdit()
        var e = makeElement(type: "calendar",
                            x: center.x - size.width / 2, y: center.y - size.height / 2,
                            width: size.width, height: size.height)
        e.calendarData = CalendarPayload().jsonString()
        e.backgroundColor = "transparent"
        scene.add(e)
        scene.selection = [e.id]
        controller.tool = .select
        updateSelectionState()
        needsDisplay = true
    }

    @objc private func holidaysUpdated(_ note: Notification) {
        guard let source = note.object as? HolidaySource else { return }
        CalendarSnapshotStore.shared.invalidateHolidays(source)
        refreshCalendarSnapshots()
        syncFallbackCalendars()
        needsDisplay = true
    }

    @objc private func calendarEnvironmentChanged() {
        wallpaperLumCache.removeAll()
        imageLumCache.removeAll()
        liveCalendar?.store.dayChanged()
        CalendarSnapshotStore.shared.invalidate()
        backdropSettingsChanged()
        syncFallbackCalendars()
    }

    private var hasAdaptiveSnapshots = false
    private var contrastTimer: Timer?

    // Move overlays immediately, but sample the final viewport only after the
    // gesture settles. A camera change cannot affect fixed ink or opaque paper.
    private func scheduleCalendarContrastUpdate() {
        guard !drag.holdsCalendarAppearance else { return }
        let store = liveCalendar?.store
        guard hasAdaptiveSnapshots || (store?.inkMode == "auto" && (store?.backgroundOpacity ?? 1) < 1) else { return }
        if let timer = contrastTimer, timer.isValid {
            timer.fireDate = Date(timeIntervalSinceNow: 0.08)
            return
        }
        contrastTimer = Timer.scheduledTimer(timeInterval: 0.08, target: self,
                                             selector: #selector(cameraDidSettle(_:)), userInfo: nil, repeats: false)
    }

    @objc private func cameraDidSettle(_ timer: Timer) {
        contrastTimer = nil
        if hasAdaptiveSnapshots { refreshCalendarSnapshots() }
        if let store = liveCalendar?.store, store.backgroundOpacity < 1, store.inkMode == "auto" {
            updateLiveBackdropLuminance()
        }
    }

    private func refreshCalendarSnapshots() {
        guard !drag.holdsCalendarAppearance else { return }
        hasAdaptiveSnapshots = false
        CalendarSnapshotStore.shared.refresh(scene.elements) { e in
            // The snapshot store requests a backdrop only for adaptive ink.
            hasAdaptiveSnapshots = true
            return backdropLuminance(for: e.rect, elementID: e.id)
        }
    }

    // MARK: In-place calendar editing

    /// State for a calendar element being edited **in place** on the board: the
    /// original Big Desktop Calendar view (`CalendarRootView`) mounted as a
    /// subview exactly over the element, so there is no separate window.
    private struct LiveCalendar {
        let id: String
        let store: CalendarStore
        let bridge: WindowBridge
        let container: NSView
        let host: NSView
        /// Edit finished, but the board bitmap hasn't caught up yet: keep the
        /// live view up (no flicker back to the previous skin) until it lands.
        var exiting = false
    }
    private var liveCalendar: LiveCalendar?
    private var liveEscMonitor: Any?
    private let calendarSettings = CalendarSettingsWindowController()
    // Auto-contrast: cached, downscaled desktop wallpaper luminance per file.
    private struct WallpaperLum { let aspect: CGFloat; let cells: [Double] }
    private var wallpaperLumCache: [String: WallpaperLum] = [:]
    private var imageLumCache: [String: [Double]] = [:]
    private var calendarSettingsStore: CalendarStore?

    /// Start editing a calendar element in place (context-menu / demo hook).
    func editCalendar(_ id: String) {
        guard let e = scene.element(id), e.type == "calendar" else { return }
        beginLiveCalendar(e)
    }

    /// Mount the live original calendar over `e`. Double-click, Return, or the
    /// context menu land here. Clicking outside the calendar or pressing Esc
    /// finishes; every edit was already written onto the element as it happened.
    private func beginLiveCalendar(_ e: Element) {
        guard isEditing, liveCalendar?.id != e.id else { return }
        endPeekOverlay()
        if liveCalendar != nil { teardownLiveCalendar() }
        commitText(); commitCellEdit()
        scene.selection = [e.id]
        controller.tool = .select
        updateSelectionState()

        // No camera change here: the original layout is scale-proportional
        // (`calendarScale`), so the live view is laid out at the element's own
        // on-screen size — same geometry and text wrapping as its snapshot, so
        // entering/leaving edit doesn't jump or hide anything on the board.

        let payload = CalendarPayload(json: e.calendarData) ?? CalendarPayload()
        let bridge = WindowBridge(insets: EdgeInsets())
        let store = CalendarStore(inMemory: true)
        store.applyBoardPayload(payload)
        store.behindLuminance = backdropLuminance(for: e.rect, elementID: e.id)
        let elementID = e.id
        store.onPersist = { [weak self] in
            guard let self, let s = self.liveCalendar?.store else { return }
            let data = s.boardPayload().jsonString()
            self.scene.beginEdit()
            self.scene.update(id: elementID) { $0.calendarData = data }
            self.needsDisplay = true
        }

        // Laid out at 1400×880 and scaled as one piece — same layout pass as
        // the snapshot, so text never reflows / changes truncation in edit mode.
        bridge.isEditing = true
        let host = NSHostingView(rootView: ScaledLiveCalendar(store: store, bridge: bridge))
        bridge.editor = host
        host.frame = NSRect(origin: .zero, size: CalendarSnapshot.designSize)
        host.autoresizingMask = [.width, .height]

        let container = LiveEditorContainerView(frame: .zero)
        container.wantsLayer = true
        container.layer?.masksToBounds = true
        container.layer?.cornerRadius = 16
        container.addSubview(host)
        addSubview(container)

        liveCalendar = LiveCalendar(id: e.id, store: store, bridge: bridge, container: container, host: host)
        // The bitmap snapshot under the overlay is irrelevant while editing; skip
        // re-rendering it for every change (on exit, the fresh one is rendered).
        CalendarSnapshotStore.shared.suppressed.insert(e.id)
        removeFallback(e.id)
        layoutLiveCalendar()

        liveEscMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .rightMouseDown]) { [weak self] event in
            guard let self, let live = self.liveCalendar, !live.exiting, event.window === self.window else { return event }
            if event.type == .rightMouseDown {
                let frame = live.container.frame
                let point = self.viewPoint(event)
                guard frame.contains(point), frame.width > 0 else { return event }
                let k = CalendarSnapshot.designSize.width / frame.width
                let local = CGPoint(x: (point.x - frame.minX) * k, y: (point.y - frame.minY) * k)
                return live.bridge.rightClick?(event, local) == true ? nil : event
            }
            guard event.keyCode == 53 else { return event }
            if live.bridge.overlayOpen || live.store.searchActive || live.store.editingStickyID != nil {
                NotificationCenter.default.post(name: .bigCalendarEscape, object: live.bridge)
            } else {
                self.endLiveCalendar()
            }
            return nil
        }
        window?.makeFirstResponder(host)
        needsDisplay = true
    }

    /// Finish the in-place edit (click outside / Esc). Every change was already
    /// written onto the element, so what remains is the board bitmap catching up:
    /// if it is stale, keep the live view on screen until the fresh bitmap lands
    /// and then swap — the board never flashes the previous skin back.
    private func endLiveCalendar() {
        guard let live = liveCalendar, !live.exiting else { return }
        guard let e = scene.element(live.id), e.type == "calendar" else {
            teardownLiveCalendar()
            return
        }
        if CalendarSnapshotStore.shared.isCurrent(live.id, data: e.calendarData) {
            teardownLiveCalendar()
            return
        }
        liveCalendar?.exiting = true
        live.bridge.isEditing = false
        (live.container as? LiveEditorContainerView)?.passesThrough = true
        if let m = liveEscMonitor { NSEvent.removeMonitor(m); liveEscMonitor = nil }
        CalendarSnapshotStore.shared.suppressed.remove(live.id)
        refreshCalendarSnapshots()
        // Safety net: whatever happens, the overlay may not outlive its snapshot.
        let id = live.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, self.liveCalendar?.id == id, self.liveCalendar?.exiting == true else { return }
            self.teardownLiveCalendar()
        }
    }

    /// Remove the live view right now (board switch, undo, delete, leaving edit
    /// mode, or once the fresh bitmap has landed).
    private func teardownLiveCalendar() {
        endPeekOverlay()
        // A settings panel bound to the live store (or to an element that may
        // be changing) must not outlive the editing session.
        closeCalendarSettings()
        guard let live = liveCalendar else { return }
        live.bridge.shiftHover.point = nil
        live.bridge.rightClick = nil
        live.container.removeFromSuperview()
        liveCalendar = nil
        if let m = liveEscMonitor { NSEvent.removeMonitor(m); liveEscMonitor = nil }
        CalendarSnapshotStore.shared.suppressed.remove(live.id)
        refreshCalendarSnapshots()
        syncFallbackCalendars()
        if window?.firstResponder === live.host { window?.makeFirstResponder(self) }
        needsDisplay = true
    }

    /// A snapshot landed (or cache changed): repaint, and if an exited edit was
    /// waiting for its fresh bitmap, finish the swap now.
    private func calendarSnapshotsDidUpdate() {
        syncFallbackCalendars()
        needsDisplay = true
        guard let live = liveCalendar, live.exiting, let e = scene.element(live.id) else { return }
        if CalendarSnapshotStore.shared.isCurrent(live.id, data: e.calendarData) {
            teardownLiveCalendar()
        }
    }

    /// Keep the live view glued to its element as the camera pans / zooms.
    private func layoutLiveCalendar() {
        guard let live = liveCalendar, let e = scene.element(live.id) else { return }
        let dest = calendarImageRectInView(e.rect)
        guard live.container.frame != dest else { return }
        live.container.frame = dest
        // Same corner rounding as the snapshot, scaled with the element.
        live.container.layer?.cornerRadius = 20 * dest.width / CalendarSnapshot.designSize.width
        live.host.frame = NSRect(origin: .zero, size: dest.size)
        needsDisplay = true
    }

    /// Where the calendar's bitmap (1400 × 880 design) lands inside the element,
    /// in view coordinates — aspect-fit, the same box `drawCalendar` fills.
    private func calendarImageRectInView(_ r: CGRect) -> CGRect {
        let design = CalendarSnapshot.designSize
        let k = min(r.width / design.width, r.height / design.height)
        let w = design.width * k, h = design.height * k
        let sceneRect = CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
        let o = camera.sceneToView(sceneRect.origin)
        return CGRect(x: o.x, y: o.y, width: sceneRect.width * camera.zoom, height: sceneRect.height * camera.zoom)
    }

    /// Elements whose cached bitmap must not be painted because a live copy
    /// (in-place editor, Shift peek, or first-bitmap fallback) is mounted
    /// exactly over them — with a transparent calendar background the stale
    /// bitmap underneath would otherwise show through as a ghost / double.
    private var overlayHiddenIDs: Set<String> {
        var ids = Set<String>()
        if let live = liveCalendar { ids.insert(live.id) }
        if let pk = peekOverlay { ids.insert(pk.id) }
        for id in fallbackOverlays.keys { ids.insert(id) }
        return ids
    }

    /// The board wash (白板 opacity) or wallpaper changed: auto-contrast has to
    /// re-evaluate both for the snapshot and for a live in-place editor.
    private func backdropSettingsChanged() {
        refreshCalendarSnapshots()
        updateLiveBackdropLuminance()
        needsDisplay = true
    }

    private func updateLiveBackdropLuminance() {
        guard let live = liveCalendar, let e = scene.element(live.id) else { return }
        let l = backdropLuminance(for: e.rect, elementID: e.id)
        if l != live.store.behindLuminance { live.store.behindLuminance = l }
    }

    // MARK: Auto-contrast: brightness behind a calendar element

    // Sample a grid across the actual footprint. Each foreground layer is
    // composited only at covered points, including alpha in linked PNGs.
    private func backdropLuminance(for rect: CGRect, elementID: String) -> Double {
        let wash = min(1, max(0, Double(isEditing ? editBoardOpacity : idleBoardOpacity)))
        let origin = camera.sceneToView(rect.origin)
        let viewRect = CGRect(origin: origin, size: CGSize(width: rect.width * camera.zoom, height: rect.height * camera.zoom))
        let screenRect = window?.convertToScreen(convert(viewRect, to: nil)) ?? .zero
        let screens = wash < 1 ? NSScreen.screens.filter { $0.frame.intersects(screenRect) } : []
        let walls = screens.map { ($0.frame, wallpaperLum(for: $0)) }
        let points = (0..<96).map { i in
            CGPoint(x: (CGFloat(i % 12) + 0.5) / 12, y: (CGFloat(i / 12) + 0.5) / 8)
        }
        var levels = points.map { p -> Double in
            let pt = CGPoint(x: screenRect.minX + p.x * screenRect.width, y: screenRect.maxY - p.y * screenRect.height)
            // Appearance is independent of the wallpaper. Default to dark text.
            guard let (frame, grid) = walls.first(where: { $0.0.contains(pt) }), let grid else { return wash + (1 - wash) * 0.8 }
            let w = max(frame.width, frame.height * grid.aspect), h = w / grid.aspect
            let x = (pt.x - frame.midX) / w + 0.5, y = (frame.midY - pt.y) / h + 0.5
            return wash + (1 - wash) * grid.cells[Self.sampleIndex(x, y)]
        }
        for el in scene.elements {
            if el.id == elementID { break }
            let r = el.rect
            guard !el.isDeleted, r.intersects(rect), r.width > 0, r.height > 0 else { continue }
            let opacity = Double(el.opacity) / 100
            var pixels: [Double]?
            var value = 0.0, alpha = 1.0
            if el.type == "image", let path = el.link, !path.contains("://") {
                if imageLumCache[path] == nil {
                    if imageLumCache.count >= 64 { imageLumCache.removeAll() }
                    imageLumCache[path] = sampleImage(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))?.cells ?? []
                }
                guard let cells = imageLumCache[path], !cells.isEmpty else { continue }
                pixels = cells
            } else {
                guard ["rectangle", "ellipse", "diamond", "frame"].contains(el.type),
                      let color = NSColor.excalidraw(el.backgroundColor)?.usingColorSpace(.sRGB) else { continue }
                alpha = Double(color.alphaComponent)
                value = Double(0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent) * alpha
            }
            for (i, p) in points.enumerated() {
                let x = (rect.minX + p.x * rect.width - r.minX) / r.width
                let y = (rect.minY + p.y * rect.height - r.minY) / r.height
                guard (0...1).contains(x), (0...1).contains(y) else { continue }
                let dx = abs(x - 0.5), dy = abs(y - 0.5)
                if el.type == "ellipse" && dx * dx + dy * dy > 0.25 { continue }
                if el.type == "diamond" && dx + dy > 0.5 { continue }
                if let pixels {
                    let index = Self.sampleIndex(x, y)
                    value = pixels[index]
                    alpha = pixels[index + 1]
                }
                levels[i] += opacity * (value - alpha * levels[i])
            }
        }
        return levels.reduce(0, +) / Double(levels.count)
    }

    private static func sampleIndex(_ x: CGFloat, _ y: CGFloat) -> Int {
        2 * (min(19, max(0, Int(y * 20))) * 32 + min(31, max(0, Int(x * 32))))
    }

    private func wallpaperLum(for screen: NSScreen) -> WallpaperLum? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        if let hit = wallpaperLumCache[url.path] { return hit }
        let result = sampleImage(url)
        wallpaperLumCache[url.path] = result
        return result
    }

    private func sampleImage(_ url: URL) -> WallpaperLum? {
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 32, height: 20, bitsPerComponent: 8, bytesPerRow: 128,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 32, height: 20))
        guard let ptr = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var cells = [Double]()
        for i in stride(from: 0, to: 32 * 20 * 4, by: 4) {
            let luma = 0.2126 * Double(ptr[i]) + 0.7152 * Double(ptr[i+1]) + 0.0722 * Double(ptr[i+2])
            cells.append(luma / 255)
            cells.append(Double(ptr[i+3]) / 255)
        }
        return WallpaperLum(aspect: CGFloat(cg.width) / CGFloat(cg.height), cells: cells)
    }

    // MARK: Calendar settings

    /// Original `openSettings(_:)` posts `.bigCalendarOpenSettings`; wire it to
    /// the settings panel. While editing in place the panel edits the live
    /// store (changes show immediately + persist through `onPersist`); from the
    /// board it edits a store that writes the element's payload on every change.
    @objc private func bigCalendarOpenSettings(_ note: Notification) {
        let tab = (note.object as? String).flatMap(SettingsTab.init(rawValue:)) ?? .general
        if let live = liveCalendar {
            showCalendarSettings(for: live.id, live: true, tab: tab)
            return
        }
        let cals = scene.elements.filter { $0.type == "calendar" && !$0.isDeleted }
        guard let e = cals.first(where: { scene.selection.contains($0.id) }) ?? cals.first else { return }
        showCalendarSettings(for: e.id, live: false, tab: tab)
    }

    private func showCalendarSettings(for id: String, live: Bool, tab: SettingsTab = .general) {
        let store: CalendarStore
        if live, let liveStore = liveCalendar?.store {
            store = liveStore
        } else {
            guard let e = scene.element(id), e.type == "calendar" else { return }
            let s = CalendarStore(inMemory: true)
            s.applyBoardPayload(CalendarPayload(json: e.calendarData) ?? CalendarPayload())
            s.behindLuminance = backdropLuminance(for: e.rect, elementID: e.id)
            s.onPersist = { [weak self, weak s] in
                guard let self, let s else { return }
                let data = s.boardPayload().jsonString()
                self.scene.beginEdit()
                self.scene.update(id: id) { $0.calendarData = data }
                self.needsDisplay = true
            }
            store = s
            calendarSettingsStore = s
        }
        calendarSettings.show(store: store, tab: tab) { [weak self] in
            self?.calendarSettingsStore = nil
        }
    }

    private func closeCalendarSettings() {
        calendarSettings.close()
        calendarSettingsStore = nil
    }

    // MARK: Shift peek

    /// Board-level peek overlay (normal, non-editing mode): a click-through
    /// live copy of one calendar element whose bridge drives the same original
    /// `ShiftPeekLayer` so holding Shift shows the day bubble on the board too.
    private struct PeekOverlay {
        let id: String
        let data: String?
        let store: CalendarStore
        let bridge: WindowBridge
        let container: NSView
        let host: NSView
    }
    private var peekOverlay: PeekOverlay?
    private var shiftPeekTimer: Timer?
    private var shiftHeldSince: Date?

    /// Port of the original app's 20 Hz `pollShift()` from `App.swift` (not
    /// ported wholesale): holding Shift **alone** for ≥ 0.18 s — not while
    /// typing a capital in a text field — drives `bridge.shiftHover.point`,
    /// which is what the original `ShiftPeekLayer` draws from. Coordinates are
    /// the root's design space (1400 × 880), because `ScaledLiveCalendar`
    /// lays the original root out at that size and scales it as one piece.
    private func startShiftPeekPolling() {
        guard shiftPeekTimer == nil else { return }
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollShiftPeek() }
        }
        RunLoop.main.add(t, forMode: .common)
        shiftPeekTimer = t
    }

    private func stopShiftPeekPolling() {
        shiftPeekTimer?.invalidate()
        shiftPeekTimer = nil
        shiftHeldSince = nil
        endPeekOverlay()
        liveCalendar?.bridge.shiftHover.point = nil
    }

    private func pollShiftPeek() {
        guard isEditing, let win = window else { return }
        let flags = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .function, .numericPad])
        let typing = NSApp.isActive && (win.firstResponder is NSText || NSApp.keyWindow?.firstResponder is NSText)
        if flags == .shift && !typing {
            if shiftHeldSince == nil { shiftHeldSince = Date() }
        } else {
            shiftHeldSince = nil
        }
        let held = shiftHeldSince.map { Date().timeIntervalSince($0) >= 0.18 } ?? false
        let mouse = NSEvent.mouseLocation
        let vp = convert(win.convertPoint(fromScreen: mouse), from: nil)

        // 1) In-place editing: feed the live original calendar's ShiftPeekLayer.
        if let live = liveCalendar {
            if peekOverlay != nil { endPeekOverlay() }
            var point: CGPoint?
            if held, !live.exiting, !live.bridge.overlayOpen, live.store.editingStickyID == nil {
                let frame = live.container.frame
                if frame.width > 1, frame.contains(vp) {
                    let k = frame.width / CalendarSnapshot.designSize.width
                    point = CGPoint(x: (vp.x - frame.minX) / k, y: (vp.y - frame.minY) / k)
                }
            }
            if live.bridge.shiftHover.point != point { live.bridge.shiftHover.point = point }
            return
        }

        // 2) Board mode: Shift held over a calendar element peeks into it.
        guard held else {
            endPeekOverlay()
            for fb in fallbackOverlays.values where fb.bridge.shiftHover.point != nil {
                fb.bridge.shiftHover.point = nil
            }
            return
        }
        let sceneP = camera.viewToScene(vp)
        guard let e = scene.elements.last(where: { el in
            el.type == "calendar" && !el.isDeleted && el.hitTest(sceneP, tolerance: 0)
        }) else { endPeekOverlay(); return }

        // If a first-bitmap fallback overlay already shows this element, drive
        // its original ShiftPeekLayer instead of mounting a second live copy.
        if let fb = fallbackOverlays[e.id], fb.data == e.calendarData {
            if peekOverlay != nil {
                for other in fallbackOverlays.values where other.bridge.shiftHover.point != nil {
                    other.bridge.shiftHover.point = nil
                }
                endPeekOverlay()
            }
            var point: CGPoint?
            if !fb.bridge.overlayOpen, fb.store.editingStickyID == nil {
                let frame = fb.container.frame
                if frame.width > 1, frame.contains(vp) {
                    let k = frame.width / CalendarSnapshot.designSize.width
                    point = CGPoint(x: (vp.x - frame.minX) / k, y: (vp.y - frame.minY) / k)
                }
            }
            if fb.bridge.shiftHover.point != point { fb.bridge.shiftHover.point = point }
            return
        }

        if peekOverlay?.id != e.id || peekOverlay?.data != e.calendarData {
            // Only peek at an up-to-date snapshot; otherwise wait for it.
            guard CalendarSnapshotStore.shared.isCurrent(e.id, data: e.calendarData) else { endPeekOverlay(); return }
            beginPeekOverlay(e)
        }
        guard let pk = peekOverlay else { return }
        layoutPeekOverlay()
        var point: CGPoint?
        if !pk.bridge.overlayOpen, pk.store.editingStickyID == nil {
            let frame = pk.container.frame
            if frame.width > 1, frame.contains(vp) {
                let k = frame.width / CalendarSnapshot.designSize.width
                point = CGPoint(x: (vp.x - frame.minX) / k, y: (vp.y - frame.minY) / k)
            }
        }
        if pk.bridge.shiftHover.point != point { pk.bridge.shiftHover.point = point }
    }

    /// Mount a read-only, click-through live calendar over `e`'s box (the same
    /// 1400×880 layout the bitmap uses, so it can stand in for it invisibly).
    private func makeLiveOverlay(for e: Element) -> PeekOverlay {
        defer { needsDisplay = true }   // the underlying bitmap is hidden while it is up
        let payload = CalendarPayload(json: e.calendarData) ?? CalendarPayload()
        let bridge = WindowBridge(insets: EdgeInsets())
        let store = CalendarStore(inMemory: true)
        store.applyBoardPayload(payload)
        store.behindLuminance = backdropLuminance(for: e.rect, elementID: e.id)
        let host = PassthroughHostingView(rootView: ScaledLiveCalendar(store: store, bridge: bridge))
        host.frame = NSRect(origin: .zero, size: CalendarSnapshot.designSize)
        host.autoresizingMask = [.width, .height]
        let container = PassthroughContainerView(frame: .zero)
        container.wantsLayer = true
        container.layer?.masksToBounds = true
        container.addSubview(host)
        addSubview(container)
        let overlay = PeekOverlay(id: e.id, data: e.calendarData, store: store, bridge: bridge, container: container, host: host)
        layoutOverlay(overlay, for: e)
        if ProcessInfo.processInfo.environment["WS_DIAG"] != nil {
            Log.write("cal live-overlay mount \(e.id.prefix(6))")
        }
        return overlay
    }

    private func layoutOverlay(_ overlay: PeekOverlay, for e: Element) {
        let dest = calendarImageRectInView(e.rect)
        if overlay.container.frame != dest {
            overlay.container.frame = dest
            overlay.container.layer?.cornerRadius = 20 * dest.width / CalendarSnapshot.designSize.width
            overlay.host.frame = NSRect(origin: .zero, size: dest.size)
        }
    }

    private func beginPeekOverlay(_ e: Element) {
        endPeekOverlay()
        peekOverlay = makeLiveOverlay(for: e)
    }

    private func endPeekOverlay() {
        guard let pk = peekOverlay else { return }
        pk.bridge.shiftHover.point = nil
        pk.container.removeFromSuperview()
        peekOverlay = nil
        needsDisplay = true
    }

    private func layoutPeekOverlay() {
        guard let pk = peekOverlay, let e = scene.element(pk.id) else {
            endPeekOverlay()
            return
        }
        layoutOverlay(pk, for: e)
    }

    // MARK: Live fallback until the first bitmap lands

    /// A freshly inserted calendar (or the first launch) has no bitmap for the
    /// first ~0.6 s. Instead of a flat placeholder card, a passthrough live
    /// view is mounted right away and swapped for the bitmap the moment it
    /// lands — same layout pass, so the swap is invisible; the board shows the
    /// real calendar from the very first frame.
    private var fallbackOverlays: [String: PeekOverlay] = [:]

    private func removeFallback(_ id: String) {
        if let fb = fallbackOverlays[id] {
            fb.container.removeFromSuperview()
            fallbackOverlays[id] = nil
            needsDisplay = true
            if ProcessInfo.processInfo.environment["WS_DIAG"] != nil {
                Log.write("cal fallback removed \(id.prefix(6))")
            }
        }
    }

    private func syncFallbackCalendars() {
        let cals = scene.elements.filter { $0.type == "calendar" && !$0.isDeleted }
        let ids = Set(cals.map(\.id))
        for id in fallbackOverlays.keys where !ids.contains(id) { removeFallback(id) }

        for e in cals {
            if liveCalendar?.id == e.id {
                removeFallback(e.id)
                continue
            }
            if CalendarSnapshotStore.shared.image(for: e.id) != nil {
                removeFallback(e.id)
                continue
            }
            if let fb = fallbackOverlays[e.id] {
                // Keep it; refresh only if the content changed while waiting.
                if fb.data != e.calendarData {
                    removeFallback(e.id)
                    fallbackOverlays[e.id] = makeLiveOverlay(for: e)
                } else {
                    layoutOverlay(fb, for: e)
                }
            } else {
                fallbackOverlays[e.id] = makeLiveOverlay(for: e)
            }
        }
    }

    /// Small pill above the live calendar: how to finish.
    private func drawLiveCalendarHint(above frame: CGRect, in ctx: CGContext) {
        let text = L("Editing calendar in place — click outside or press Esc to finish")
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let padX: CGFloat = 11, padY: CGFloat = 6
        let w = size.width + padX * 2, h = size.height + padY * 2
        // Below the calendar by default (titles / notes usually sit above it).
        var y = frame.maxY + 8
        if y + h > bounds.height - 8 { y = frame.minY - h - 8 }
        let x = min(max(frame.minX, 8), max(8, bounds.width - w - 8))
        let pill = CGRect(x: x, y: y, width: w, height: h)
        let path = NSBezierPath(roundedRect: pill, xRadius: h / 2, yRadius: h / 2)
        NSColor(hex: 0x6965db).setFill()
        path.fill()
        str.draw(at: CGPoint(x: pill.minX + padX, y: pill.minY + padY))
    }

    /// A test cell: passes if it runs without raising; the header shows PASS/FAIL.
    /// Wire an upstream cell into it and assert on `IN`.
    func insertTestCell() {
        let center = camera.viewToScene(CGPoint(x: bounds.midX, y: bounds.midY))
        scene.beginEdit()
        var e = makeElement(type: "cell", x: center.x - 210, y: center.y - 80, width: 420, height: 160)
        e.cellLanguage = "python"
        e.cellKind = "test"
        e.text = "# Passes unless an assert fails. `IN` = upstream output.\nassert 1 + 1 == 2, \"math is broken\"\nprint(\"ok\")"
        e.backgroundColor = "transparent"
        scene.add(e)
        scene.selection = [e.id]
        controller.tool = .select
        updateSelectionState()
        needsDisplay = true
    }

    /// Drop imported notebook cells onto the board and select them.
    func addImportedCells(_ cells: [Element]) {
        guard !cells.isEmpty else { return }
        scene.beginEdit()
        for e in cells { scene.add(e) }
        scene.selection = Set(cells.map(\.id))
        controller.tool = .select
        updateSelectionState()
        needsDisplay = true
    }

    /// The scene-space hit area for a cell's run glyph (header, top-right).
    private func cellRunHitRect(_ e: Element) -> CGRect {
        let r = e.rect
        return CGRect(x: r.maxX - 38, y: r.minY, width: 38, height: 28)
    }

    private func runSelectedCell() {
        if let id = editingCellId { commitCellEdit(); runCell(id); return }
        if let id = scene.selection.first(where: { scene.element($0)?.type == "cell" }) { runCell(id) }
    }

    /// Run one cell, piping its upstream cells' current output into its stdin.
    private func runCell(_ id: String) {
        guard let e = scene.element(id), e.type == "cell" else { return }
        let ups = incomingCells(of: id)
        let input = ups.map { scene.element($0)?.cellOutput ?? "" }.joined(separator: "\n")
        ups.forEach { pulsePipe(from: $0, to: id) }
        runningCells.insert(id)
        scene.update(id: id) { $0.cellOutput = "running…"; $0.cellFailed = nil }
        renderer.invalidate(id); needsDisplay = true
        Kernels.shared.run(language: e.cellLanguage ?? "shell", code: e.text ?? "", input: input) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.execCounter += 1
                let n = self.execCounter
                self.runningCells.remove(id)
                self.scene.update(id: id) {
                    $0.cellOutput = result.text; $0.cellFailed = result.failed; $0.cellExecCount = n
                    $0.cellOutputType = result.mimeType; $0.cellOutputData = result.mimeData
                }
                self.renderer.invalidate(id)
                self.needsDisplay = true
                self.onSceneChange?()
            }
        }
    }

    // MARK: Dataflow graph

    private func cellIdSet() -> Set<String> { Set(scene.elements.filter { $0.type == "cell" }.map(\.id)) }

    /// Upstream cell ids feeding `id` (arrows bound cell→cell ending at `id`).
    private func incomingCells(of id: String) -> [String] {
        let cells = cellIdSet()
        return scene.elements.compactMap { a in
            guard a.type == "arrow" || a.type == "line", a.endBindingId == id,
                  let s = a.startBindingId, cells.contains(s) else { return nil }
            return s
        }
    }

    private func pipeArrowId(from: String, to: String) -> String? {
        scene.elements.first {
            ($0.type == "arrow" || $0.type == "line") && $0.startBindingId == from && $0.endBindingId == to
        }?.id
    }

    /// Kick a data pulse along the pipe from `from` to `to`.
    private func pulsePipe(from: String, to: String) {
        guard let aid = pipeArrowId(from: from, to: to) else { return }
        pipePulses[aid] = 0.0001
        renderer.pipePulses = pipePulses.mapValues { CGFloat($0) }
        updatePipeAnimation()
        needsDisplay = true
    }

    /// Run the whole graph: every cell in topological order, piping each cell's
    /// output into its downstream cells' stdin (⌘⇧↵).
    func runGraph() {
        let cells = cellIdSet()
        guard !cells.isEmpty else { return }
        var edges: [(String, String)] = []
        for a in scene.elements where a.type == "arrow" || a.type == "line" {
            if let s = a.startBindingId, let t = a.endBindingId, cells.contains(s), cells.contains(t) {
                edges.append((s, t))
            }
        }
        graphOrder = Self.topoSort(Array(cells), edges)
        graphOutputs = [:]
        runGraphStep(0)
    }

    private static func topoSort(_ nodes: [String], _ edges: [(String, String)]) -> [String] {
        var indeg = Dictionary(uniqueKeysWithValues: nodes.map { ($0, 0) })
        var adj: [String: [String]] = [:]
        for (s, t) in edges { adj[s, default: []].append(t); indeg[t, default: 0] += 1 }
        var queue = nodes.filter { indeg[$0] == 0 }
        var order: [String] = []
        while !queue.isEmpty {
            let n = queue.removeFirst(); order.append(n)
            for m in adj[n] ?? [] { indeg[m]! -= 1; if indeg[m] == 0 { queue.append(m) } }
        }
        for n in nodes where !order.contains(n) { order.append(n) }   // cycle leftovers
        return order
    }

    private func runGraphStep(_ i: Int) {
        guard i < graphOrder.count else { needsDisplay = true; return }
        let id = graphOrder[i]
        guard let cell = scene.element(id), cell.type == "cell" else { runGraphStep(i + 1); return }
        let ups = incomingCells(of: id)
        let input = ups.map { graphOutputs[$0] ?? "" }.joined(separator: "\n")
        ups.forEach { pulsePipe(from: $0, to: id) }
        scene.update(id: id) { $0.cellOutput = "running…"; $0.cellFailed = nil }
        renderer.invalidate(id); needsDisplay = true
        Kernels.shared.run(language: cell.cellLanguage ?? "shell", code: cell.text ?? "", input: input) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.execCounter += 1
                let n = self.execCounter
                self.graphOutputs[id] = result.text
                self.scene.update(id: id) {
                    $0.cellOutput = result.text; $0.cellFailed = result.failed; $0.cellExecCount = n
                    $0.cellOutputType = result.mimeType; $0.cellOutputData = result.mimeData
                }
                self.renderer.invalidate(id); self.needsDisplay = true; self.onSceneChange?()
                // Brief pause so the pulse into the next cell reads clearly.
                Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.runGraphStep(i + 1) }
                }
            }
        }
    }

    private func beginEditingCell(_ e: Element) {
        commitText(); commitCellEdit()
        scene.beginEdit()   // snapshot so the committed code change is undoable
        scene.selection = [e.id]
        updateSelectionState()
        let r = e.rect
        let topLeft = camera.sceneToView(CGPoint(x: r.minX, y: r.minY + 26))
        let w = e.width * camera.zoom
        let codeH = max(60, (e.height - 26) * camera.zoom * 0.62)
        let scroll = NSScrollView(frame: NSRect(x: topLeft.x, y: topLeft.y, width: w, height: codeH))
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(hex: 0x1e1e2e)
        let tv = CodeTextView(frame: NSRect(origin: .zero, size: scroll.frame.size))
        tv.string = e.text ?? ""
        tv.font = NSFont.monospacedSystemFont(ofSize: 12.5 * camera.zoom, weight: .regular)
        tv.textColor = NSColor(hex: 0xe4e4ef)
        tv.backgroundColor = NSColor(hex: 0x1e1e2e)
        tv.insertionPointColor = .white
        tv.isRichText = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.allowsUndo = true
        tv.isVerticallyResizable = true
        tv.textContainerInset = NSSize(width: 6, height: 4)
        tv.onRun = { [weak self] in self?.runSelectedCell() }
        scroll.documentView = tv
        addSubview(scroll)
        window?.makeFirstResponder(tv)
        cellScroll = scroll; cellEditor = tv; editingCellId = e.id
    }

    /// True when any arrow connects two cells (a live data pipe).
    private func hasLivePipes() -> Bool {
        let cells = Set(scene.elements.filter { $0.type == "cell" }.map(\.id))
        guard !cells.isEmpty else { return false }
        return scene.elements.contains { e in
            guard e.type == "arrow" || e.type == "line",
                  let s = e.startBindingId, let t = e.endBindingId else { return false }
            return cells.contains(s) && cells.contains(t)
        }
    }

    /// Run a low-rate timer that animates the marching-ants flow on live pipes,
    /// only while at least one exists.
    private func updatePipeAnimation() {
        let live = hasLivePipes()
        if live, pipeTimer == nil {
            pipeTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.renderer.pipePhase += 0.9
                    if !self.pipePulses.isEmpty {
                        for (k, v) in self.pipePulses {
                            let nv = v + 0.045
                            if nv >= 1 { self.pipePulses[k] = nil } else { self.pipePulses[k] = nv }
                        }
                        self.renderer.pipePulses = self.pipePulses.mapValues { CGFloat($0) }
                    }
                    self.needsDisplay = true
                }
            }
        } else if !live, let t = pipeTimer {
            t.invalidate(); pipeTimer = nil
        }
    }

    private func commitCellEdit() {
        guard let tv = cellEditor, let id = editingCellId else { return }
        let value = tv.string
        scene.update(id: id) { $0.text = value }
        renderer.invalidate(id)
        cellScroll?.removeFromSuperview()
        cellScroll = nil; cellEditor = nil; editingCellId = nil
        needsDisplay = true
    }
}

extension CanvasView: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { quickLookURL == nil ? 0 : 1 }
    }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { quickLookURL as NSURL? }
    }
}

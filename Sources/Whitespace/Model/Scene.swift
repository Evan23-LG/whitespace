import CoreGraphics
import Foundation

/// Runtime document state: the ordered element list (back-to-front), the
/// selection, and a snapshot-based undo/redo stack. Mutations bump the
/// element's `version` so the render cache knows to regenerate its path.
final class Scene {
    private(set) var elements: [Element]
    var selection: Set<String> = []

    private var undoStack: [[Element]] = []
    private var redoStack: [[Element]] = []
    private let undoLimit = 200

    var onChange: (() -> Void)?

    init(elements: [Element] = []) {
        self.elements = elements
    }

    // MARK: Undo grouping

    /// Snapshot current state before a discrete edit so it can be undone.
    func beginEdit() {
        undoStack.append(elements)
        if undoStack.count > undoLimit { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(elements)
        elements = prev
        selection.formIntersection(Set(elements.map(\.id)))
        notify()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(elements)
        elements = next
        notify()
    }

    /// Replace all elements (switching boards). Clears selection and history.
    func load(_ newElements: [Element]) {
        elements = newElements
        selection.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
        notify()
    }

    // MARK: Mutations

    func add(_ element: Element) {
        elements.append(element)
        notify()
    }

    func replaceLast(_ element: Element) {
        guard !elements.isEmpty else { return }
        elements[elements.count - 1] = element
        notify()
    }

    func update(id: String, _ mutate: (inout Element) -> Void) {
        guard let i = elements.firstIndex(where: { $0.id == id }) else { return }
        mutate(&elements[i])
        elements[i].version += 1
        elements[i].versionNonce = Int.random(in: 1...2_000_000_000)
        notify()
    }

    func remove(id: String) {
        elements.removeAll { $0.id == id }
        selection.remove(id)
        notify()
    }

    /// Remove every element (undoable — call `beginEdit()` first).
    func removeAllElements() {
        elements.removeAll()
        selection.removeAll()
        notify()
    }

    func removeSelected() {
        guard !selection.isEmpty else { return }
        // Bound labels aren't independently selectable, so they must ride with
        // their container — otherwise they'd be orphaned and undeletable.
        let doomed = selection
        elements.removeAll {
            doomed.contains($0.id) || $0.containerId.map { doomed.contains($0) } == true
        }
        selection.removeAll()
        notify()
    }

    func index(of id: String) -> Int? { elements.firstIndex { $0.id == id } }

    func element(_ id: String) -> Element? { elements.first { $0.id == id } }

    func bringToFront(_ id: String) {
        guard let i = index(of: id) else { return }
        let e = elements.remove(at: i)
        elements.append(e)
        notify()
    }

    func sendToBack(_ id: String) {
        guard let i = index(of: id) else { return }
        let e = elements.remove(at: i)
        elements.insert(e, at: 0)
        notify()
    }

    func sendBackward(_ id: String) {
        guard let i = index(of: id), i > 0 else { return }
        elements.swapAt(i, i - 1)
        notify()
    }

    func bringForward(_ id: String) {
        guard let i = index(of: id), i < elements.count - 1 else { return }
        elements.swapAt(i, i + 1)
        notify()
    }

    /// True only for labels whose container still exists — an orphaned label
    /// (container deleted by an older build) must stay clickable or it could
    /// never be selected or removed.
    private func isBoundLabel(_ e: Element, live ids: Set<String>) -> Bool {
        e.containerId.map { ids.contains($0) } == true
    }

    /// Topmost element hit by a scene-space point. Bound (container) text is
    /// skipped so clicks land on its container shape.
    func hitTest(_ p: CGPoint, tolerance: CGFloat) -> Element? {
        let ids = Set(elements.map(\.id))
        for e in elements.reversed() where !e.locked && !isBoundLabel(e, live: ids) {
            if e.hitTest(p, tolerance: tolerance) { return e }
        }
        return nil
    }

    /// Elements whose bounding box intersects a scene-space marquee rect.
    /// Locked elements and bound labels are excluded (same rules as hitTest),
    /// so a marquee can't move what a click can't.
    func elements(in rect: CGRect) -> [Element] {
        let ids = Set(elements.map(\.id))
        return elements.filter {
            !$0.locked && !isBoundLabel($0, live: ids) && rect.intersects($0.boundingRect)
        }
    }

    private func notify() { onChange?() }
}

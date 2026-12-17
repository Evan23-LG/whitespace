import AppKit
import SwiftUI

/// Key-capable panel so the chat input accepts typing.
private final class ChatPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    // Accessory app: there is no Edit menu, so ⌘C/V/X/A/Z never resolve to a
    // menu item. Route the standard editing actions to the responder chain.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.command) {
            let action: Selector? = switch event.charactersIgnoringModifiers {
            case "c": #selector(NSText.copy(_:))
            case "v": #selector(NSText.paste(_:))
            case "x": #selector(NSText.cut(_:))
            case "a": #selector(NSText.selectAll(_:))
            case "z": mods.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
            default: nil
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// The AI assistant surface. A sparkle bubble sits bottom-right; pressing it
/// summons a floating Liquid Glass prompt capsule at the bottom-center of the
/// screen. While the agent works, the capsule shows a marching rainbow border
/// and shimmering status (the Claude Code effort animation); the reply grows
/// upward out of the capsule when it lands. BYOK — configured via the gear.
@MainActor
final class ChatWindow {
    let panel: NSPanel
    let engine: AgentEngine
    private let state = ChatUIState()
    private let bubbleSize = CGSize(width: 52, height: 52)
    private let promptWidth: CGFloat = 500

    init(engine: AgentEngine) {
        self.engine = engine
        let root = ChatRoot(engine: engine, state: state)
        let host = NSHostingController(rootView: root)
        panel = ChatPanel(contentViewController: host)
        panel.styleMask = [.borderless, .nonactivatingPanel]
        panel.becomesKeyOnlyIfNeeded = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.hasShadow = false
        panel.collectionBehavior = [.moveToActiveSpace, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.appearance = NSAppearance(named: .aqua)

        state.onToggle = { [weak self] in self?.toggle() }
        state.onLayout = { [weak self] in self?.reframe() }
        state.onModeChange = { [weak self] in
            // Jump the panel to the new spot; SwiftUI cross-fades the content.
            guard let self, self.panel.isVisible else { return }
            self.panel.setFrame(self.targetFrame(), display: true)
        }
    }

    private func targetFrame() -> NSRect {
        let loc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(loc, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        switch state.mode {
        case .bubble:
            return NSRect(x: visible.maxX - bubbleSize.width - 18,
                          y: visible.minY + 18,
                          width: bubbleSize.width, height: bubbleSize.height)
        case .prompt:
            // Bottom edge stays put; extra height (reply/settings) grows upward.
            let width: CGFloat = state.compact ? 310 : promptWidth
            let height: CGFloat = state.tall ? 340 : 52
            return NSRect(x: visible.midX - width / 2,
                          y: visible.minY + visible.height * 0.12,
                          width: width, height: height)
        }
    }

    func show() {
        panel.setFrame(targetFrame(), display: true)
        panel.orderFront(nil)
    }

    func hide() { panel.orderOut(nil) }
    var isVisible: Bool { panel.isVisible }

    /// Open the prompt capsule directly, optionally scoped to selected elements
    /// (the canvas context menu's "Ask AI" path).
    func openPrompt(selection: [String] = []) {
        engine.pendingSelection = selection
        if state.mode != .prompt { state.mode = .prompt }
        show()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
    }

    func toggle() {
        state.mode = state.mode == .bubble ? .prompt : .bubble
        if state.mode == .prompt {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKey()
        } else {
            state.tall = false
            panel.resignKey()
        }
    }

    /// Global hotkey (⌘I): summon the prompt from anywhere; collapse if open.
    func toggleFromHotkey() {
        if panel.isVisible, state.mode == .prompt {
            toggle()
        } else {
            openPrompt()
        }
    }

    private func reframe() {
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.30
            // Ease-out-quint — fast start, soft landing.
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(targetFrame(), display: true)
        }
    }
}

/// Bridges panel-level actions into SwiftUI; layout changes reframe the panel.
@MainActor
final class ChatUIState: ObservableObject {
    enum Mode { case bubble, prompt }
    /// Mode swaps reposition the panel instantly and let the content fade —
    /// animating the frame would visibly fly the box across the screen.
    @Published var mode: Mode = .bubble { didSet { onModeChange?() } }
    @Published var tall = false { didSet { onLayout?() } }
    /// While the agent runs there's no input field — shrink the capsule so it
    /// isn't a mostly-empty bar.
    @Published var compact = false { didSet { onLayout?() } }
    var onToggle: (() -> Void)?
    var onLayout: (() -> Void)?
    var onModeChange: (() -> Void)?
}

struct ChatRoot: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: AgentEngine
    @ObservedObject var state: ChatUIState

    var body: some View {
        ZStack {
            switch state.mode {
            case .bubble:
                Button { state.onToggle?() } label: {
                    MagicCrayon(size: 30)
                        .frame(width: 52, height: 52)
                }
                .buttonStyle(.plain)
                .chatGlass(cornerRadius: 26)
                .help(L("AI assistant (⌘I)"))
                .transition(.opacity)
            case .prompt:
                PromptCapsule(engine: engine, state: state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        // easeInOut so the fade-out eases *out* slowly too — a plain easeOut
        // collapses opacity fast at the start and only looks slow near zero.
        .animation(.easeInOut(duration: 0.45), value: state.mode)
    }
}

private extension View {
    /// The shared Liquid Glass panel plus a whisper of dark tint and a hairline
    /// border — pure glass washes out white-on-white over the blank canvas.
    func chatGlass(cornerRadius: CGFloat = 26) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(shape.fill(Color.black.opacity(0.05)))
            .liquidGlassPanel(cornerRadius: cornerRadius)
            .overlay(shape.strokeBorder(Color.black.opacity(0.12), lineWidth: 1))
    }
}

/// The floating prompt capsule: input row at the bottom, reply/settings grow
/// upward above it. While busy, the border marches rainbow and the status
/// shimmers.
private struct PromptCapsule: View {
    @ObservedObject private var localization = Localization.shared
    @ObservedObject var engine: AgentEngine
    @ObservedObject var state: ChatUIState

    @State private var input = ""
    @State private var showSettings = false
    @FocusState private var focused: Bool

    private var latestReply: ChatEntry? {
        engine.entries.last { $0.kind == .assistant || $0.kind == .error }
    }

    var body: some View {
        VStack(spacing: 0) {
            if showSettings {
                AISettingsView(done: {
                    showSettings = false
                    state.tall = false
                })
                Divider().opacity(0.35)
            } else if state.tall, !engine.busy, let reply = latestReply {
                replyView(reply)
                Divider().opacity(0.35)
            }
            inputRow
        }
        .chatGlass(cornerRadius: 24)
        .overlay { if engine.busy { RainbowBorder(cornerRadius: 24) } }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: engine.busy)
        .onExitCommand { state.onToggle?() }
        .onAppear { focused = true }
        .onChange(of: engine.busy) { busy in
            state.compact = busy
            if !busy, latestReply != nil, !showSettings { state.tall = true }
            if !busy { focused = true }
        }
    }

    private func replyView(_ reply: ChatEntry) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                MagicCrayon(size: 15)
                Text(L("Assistant")).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let usage = engine.lastUsage {
                    Text(usage).font(.system(size: 10))
                        .foregroundStyle(.secondary.opacity(0.7))
                }
                Spacer()
                Button {
                    state.tall = false
                } label: {
                    Image(systemName: "xmark").font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }.buttonStyle(.plain).help(L("Dismiss"))
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
            ScrollView {
                MarkdownText(reply.text,
                             color: reply.kind == .error ? Color(hex: 0xe03131) : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 12)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var inputRow: some View {
        HStack(spacing: 9) {
            if engine.busy {
                MorphingGlyph(size: 18)
                BusyStatus(raw: engine.statusLine)
                Spacer()
                Button { engine.cancel() } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }.buttonStyle(.plain).help(L("Stop"))
            } else {
                MagicCrayon(size: 20)
                TextField("", text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...3)
                    .focused($focused)
                    .onSubmit(submit)
                    .overlay(alignment: .leading) {
                        // Animated placeholder — types/erases rotating prompt
                        // ideas while the field is empty.
                        if input.isEmpty { TypingPlaceholder().allowsHitTesting(false) }
                    }
                if !engine.pendingSelection.isEmpty {
                    Text(L("%@ selected", String(engine.pendingSelection.count)))
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color(hex: 0x6965db).opacity(0.15), in: Capsule())
                        .foregroundStyle(Color(hex: 0x6965db))
                }
                Button { showSettings.toggle(); state.tall = showSettings } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                        .foregroundStyle(showSettings ? Color(hex: 0x6965db) : .secondary)
                }.buttonStyle(.plain).help(L("Provider settings (BYOK)"))
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 19))
                        .foregroundStyle(input.isEmpty ? Color.secondary : Color(hex: 0x6965db))
                }
                .buttonStyle(.plain)
                .disabled(input.isEmpty)
            }
            Button { state.onToggle?() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary.opacity(0.7))
            }.buttonStyle(.plain).help(L("Close (Esc)"))
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
    }

    private func submit() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !engine.busy else { return }
        input = ""
        state.tall = false
        showSettings = false
        engine.send(text)
    }
}

// MARK: - BYOK settings

private struct AISettingsView: View {
    @ObservedObject private var localization = Localization.shared
    let done: () -> Void

    @State private var provider = Settings.aiProvider
    @State private var model = Settings.aiModel
    @State private var baseURL = Settings.aiBaseURL
    @State private var customProtocol = Settings.aiCustomProtocol
    @State private var apiKey = ""
    @State private var keySaved = false
    @State private var note: String?

    private var needsKey: Bool { provider != "ollama" }
    private var modelPlaceholder: String {
        switch provider {
        case "anthropic": return "claude-opus-4-8"
        case "openai": return "gpt-4o"
        case "ollama": return L("llama3.1  (ollama list shows yours)")
        default: return L("model id")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Bring your own key")).font(.system(size: 13, weight: .semibold))
            Text(L("Your key is stored in the macOS Keychain and only ever sent to the provider you choose. Ollama runs locally — no key needed."))
                .font(.system(size: 11)).foregroundStyle(.secondary)

            Picker(L("Provider"), selection: $provider) {
                Text("Anthropic").tag("anthropic")
                Text("OpenAI").tag("openai")
                Text(L("Ollama (local)")).tag("ollama")
                Text(L("Custom")).tag("custom")
            }
            .onChange(of: provider) { _ in refreshKeyState() }

            TextField(modelPlaceholder, text: $model)
                .textFieldStyle(.roundedBorder).font(.system(size: 12))

            if provider == "ollama" || provider == "custom" {
                TextField(provider == "ollama" ? "http://localhost:11434/v1" : L("Base URL (…/v1)"),
                          text: $baseURL)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12))
            }
            if provider == "custom" {
                Picker(L("Protocol"), selection: $customProtocol) {
                    Text(L("OpenAI-compatible")).tag("openai")
                    Text("Anthropic").tag("anthropic")
                }
            }
            if needsKey {
                SecureField(keySaved ? L("•••••••• (saved — type to replace)") : L("API key"),
                            text: $apiKey)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12))
            }

            if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary) }

            HStack {
                Spacer()
                Button(L("Save")) { save() }
                    .keyboardShortcut(.defaultAction)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxHeight: .infinity)
        .onAppear { refreshKeyState() }
    }

    private func refreshKeyState() {
        keySaved = needsKey && !(KeychainStore.key(for: provider) ?? "").isEmpty
        apiKey = ""
        note = nil
    }

    private func save() {
        Settings.aiProvider = provider
        Settings.aiModel = model.trimmingCharacters(in: .whitespaces)
        Settings.aiBaseURL = baseURL.trimmingCharacters(in: .whitespaces)
        Settings.aiCustomProtocol = customProtocol
        if needsKey, !apiKey.isEmpty {
            KeychainStore.setKey(apiKey.trimmingCharacters(in: .whitespaces), for: provider)
            apiKey = ""
        }
        refreshKeyState()
        note = AgentConfig.current() == nil
            ? L("⚠️ Not ready — check the fields above.")
            : L("✓ Saved. Ready to chat.")
        if note?.hasPrefix("✓") == true {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { done() }
        }
    }
}

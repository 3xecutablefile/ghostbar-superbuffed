import AppKit
import SwiftUI

@MainActor
final class VoiceNotch {
    enum Phase: String {
        case listening = "Listening"
        case thinking = "Checking screen and web"
        case answering = "Answering"
        case speaking = "Speaking"
        case transcribing = "Transcribing"
        case cleaning = "Cleaning up"
        case inserting = "Inserting"
        case acting = "Working"
        case done = "Answer"
        case error = "Voice assistant unavailable"

        var active: Bool { self != .done && self != .error }
    }

    var onDismiss: (() -> Void)?
    private let state = NotchState()
    private var panel: NSPanel?
    private var display: NSScreen?
    private var expanded = false

    // Start a new turn here. Late updates after dismissal cannot reopen the panel.
    func show(on screen: NSScreen? = nil) {
        hide()
        guard let screen = screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        display = screen
        let window = VoicePanel(contentRect: frame(on: screen),
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.level = ChatWindow.pinnedLevel
        window.backgroundColor = .clear
        window.isOpaque = false
        window.sharingType = .none
        window.onCancel = { [weak self] in self?.dismiss() }
        let host = NSHostingView(rootView: VoiceCard(state: state) { [weak self] in self?.dismiss() })
        host.sizingOptions = []
        window.contentView = host
        panel = window
        window.orderFrontRegardless()
    }

    // Pass the full answer so far, including any corrections from the model.
    func update(_ phase: Phase, answer: String? = nil) {
        guard let panel, let display else { return }
        if state.phase != phase { state.phase = phase }
        guard let answer, answer != state.answer else { return }
        if !expanded && !answer.isEmpty {
            expanded = true
            panel.setFrame(frame(on: display), display: true)
        }
        state.answer = answer
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        display = nil
        expanded = false
        state.answer = ""
        state.phase = .listening
    }

    private func dismiss() {
        guard panel != nil else { return }
        hide()
        onDismiss?()
    }

    private func frame(on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        let top = min(visible.maxY, screen.frame.maxY - screen.safeAreaInsets.top)
        let width = min(440, visible.width - 16)
        let height = expanded ? min(230, visible.height - 16) : 54
        let x = max(visible.minX, min(screen.frame.midX - width / 2, visible.maxX - width))
        return NSRect(x: x.rounded(), y: top - height, width: width, height: height)
    }
}

private final class VoicePanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class NotchState: ObservableObject {
    @Published var phase = VoiceNotch.Phase.listening
    @Published var answer = ""
}

private struct VoiceCard: View {
    @ObservedObject var state: NotchState
    let dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VoiceWave(moving: state.phase.active && !reduceMotion)
                    .frame(width: 76, height: 30)
                    .accessibilityHidden(true)
                Text(state.phase.rawValue).font(.headline)
                Spacer(minLength: 0)
                Button(action: dismiss) {
                    Image(systemName: "xmark.circle.fill").font(.title2)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop and dismiss voice assistant")
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16).frame(height: 54)
            if !state.answer.isEmpty {
                ScrollViewReader { reader in
                    ScrollView {
                        Text(verbatim: state.answer)
                            .font(.system(size: 16)).lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(height: 1).id("end")
                    }
                    .onChange(of: state.answer) { _ in reader.scrollTo("end", anchor: .bottom) }
                }
                .padding(.horizontal, 20).padding(.bottom, 16)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: -6)))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundColor(.white)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state.answer.isEmpty)
        .accessibilityAction(.escape, dismiss)
    }
}

// Decorative activity indicator, independent of microphone access or network latency.
private struct VoiceWave: View {
    let moving: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { tick in
            Canvas { context, size in
                let time = moving ? tick.date.timeIntervalSinceReferenceDate : 0
                let gradient = Gradient(colors: [.mint, .cyan, .indigo])
                let fill = GraphicsContext.Shading.linearGradient(gradient, startPoint: .zero,
                    endPoint: CGPoint(x: size.width, y: 0))
                for index in 0..<17 {
                    let i = Double(index)
                    let pulse = abs(sin(time * 7 + i * 0.62) * cos(time * 3 - i * 0.29))
                    let h = 4 + (size.height - 4) * CGFloat(pulse * sin(.pi * (i + 1) / 18))
                    let bar = CGRect(x: CGFloat(index) * (size.width - 3) / 16,
                                     y: (size.height - h) / 2, width: 3, height: h)
                    context.fill(Path(roundedRect: bar, cornerRadius: 1.5), with: fill)
                }
            }
        }
    }
}

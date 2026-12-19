import AppKit

// Add to the Settings form. The caller persists values only when Settings is saved.
final class VoiceOptInView: NSStackView {
    private let toggle = NSButton(checkboxWithTitle: "Enable OpenVoiceOS voice assistant", target: nil, action: nil)
    private let phrase = NSTextField()
    var isEnabledForVoice: Bool { toggle.state == .on }
    var wakePhrase: String { phrase.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isValid: Bool { !isEnabledForVoice || !wakePhrase.isEmpty }

    init(enabled: Bool = false, wakePhrase: String = "") {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 8
        toggle.state = enabled ? .on : .off
        toggle.target = self
        toggle.action = #selector(syncControls)
        let note = NSTextField(wrappingLabelWithString:
            "OpenVoiceOS listens for your wake phrase. Each voice request sends your question and a fresh screenshot, including visible private information, to the selected model. GhostBar also searches the web and reads the answer aloud.")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        phrase.stringValue = wakePhrase
        phrase.placeholderString = "Wake phrase configured in OpenVoiceOS"
        phrase.setAccessibilityLabel("OpenVoiceOS wake phrase")
        phrase.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [toggle, note, phrase] as [NSView] {
            addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        syncControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func syncControls() { phrase.isEnabled = isEnabledForVoice }
}

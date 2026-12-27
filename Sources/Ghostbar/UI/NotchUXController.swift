import AppKit

@MainActor
final class NotchUXController {
    private let hover = NotchHoverLine()
    private let tasks = NotchTaskList()
    private let pointer = UIPointerOverlay()
    private let highlightOverlay = ScreenHighlightOverlay.shared
    var openChat: (() -> Void)?

    func start() {
        hover.onTrigger = { [weak self] in self?.openChat?() }
        hover.onOpenTasks = { [weak self] in self?.toggleTasks() }
        hover.start()
    }

    func stop() {
        hover.stop()
        tasks.hide()
        pointer.dismiss()
        highlightOverlay.dismissAll()
    }

    func reload() {
        hover.reload()
        if !OpenSuiteConfig.snapshot(from: .standard).taskListEnabled {
            tasks.hide()
        } else {
            tasks.reloadFromDisk()
        }
    }

    func toggleTasks() {
        guard OpenSuiteConfig.snapshot(from: .standard).taskListEnabled else { return }
        tasks.toggle()
    }

    func showTasks() {
        guard OpenSuiteConfig.snapshot(from: .standard).taskListEnabled else { return }
        tasks.show()
    }

    @discardableResult
    func addTask(_ title: String) -> NotchTask {
        let task = tasks.add(title)
        if OpenSuiteConfig.snapshot(from: .standard).taskListEnabled {
            tasks.show()
        }
        return task
    }

    func point(at point: PointD, label: String) {
        let stealth = OpenSuiteConfig.snapshot(from: .standard).stealthMode
        pointer.point(at: point, label: label, stealth: stealth)
    }

    func highlight(rect: RectD, label: String) {
        pointer.dismiss()
        let stealth = OpenSuiteConfig.snapshot(from: .standard).stealthMode
        highlightOverlay.highlight(appKitRect: rect, label: label, stealth: stealth)
    }

    func highlight(query: String) async -> String {
        guard PermissionsGate.shared.ensureReady() else {
            return "Allow Accessibility, Microphone, and Screen Recording so Ghostbar can highlight on-screen controls."
        }
        do {
            let hit = try await HighlightLocator.locate(query: query)
            highlight(rect: hit.rect, label: hit.label)
            return hit.message
        } catch {
            return error.localizedDescription
        }
    }

    func showClickRing(at point: PointD) {
        highlightOverlay.showClickRing(at: point)
    }

    func dismissPointer() {
        pointer.dismiss()
        highlightOverlay.dismissAll()
    }
}

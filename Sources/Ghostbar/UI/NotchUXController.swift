import AppKit

@MainActor
final class NotchUXController {
    private let hover = NotchHoverLine()
    private let tasks = NotchTaskList()
    private let pointer = UIPointerOverlay()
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

    func dismissPointer() {
        pointer.dismiss()
    }
}

import Foundation

enum HandsLoopStopReason: String, Equatable {
    case done
    case aborted
    case stopped
    case stepCap
    case failed
}

struct HandsLoop: Equatable {
    static let maxSteps = 15

    private(set) var step = 0
    private(set) var running = false
    private(set) var stopReason: HandsLoopStopReason?
    private(set) var history: [String] = []

    var shouldContinue: Bool { running && stopReason == nil && step < Self.maxSteps }

    var statusStepText: String {
        "step \(min(step + 1, Self.maxSteps))/\(Self.maxSteps)"
    }

    mutating func start() {
        step = 0
        running = true
        stopReason = nil
        history = []
    }

    mutating func beginStep() -> Int? {
        guard shouldContinue else {
            if running && step >= Self.maxSteps {
                running = false
                stopReason = .stepCap
            }
            return nil
        }
        step += 1
        return step
    }

    mutating func record(_ line: String) {
        history.append(line)
        if history.count > Self.maxSteps { history.removeFirst(history.count - Self.maxSteps) }
    }

    mutating func finishDone() {
        running = false
        stopReason = .done
    }

    mutating func abort() {
        guard running else { return }
        running = false
        stopReason = .aborted
    }

    mutating func stopByUser() {
        guard running else { return }
        running = false
        stopReason = .stopped
    }

    mutating func fail() {
        running = false
        stopReason = .failed
    }

    mutating func enforceCap() {
        if running && step >= Self.maxSteps {
            running = false
            stopReason = .stepCap
        }
    }
}

enum HandsAbort {
    static let mouseThreshold: Double = 10

    static func mouseMoved(from start: PointD, to current: PointD, threshold: Double = mouseThreshold) -> Bool {
        let dx = current.x - start.x
        let dy = current.y - start.y
        return (dx * dx + dy * dy) >= threshold * threshold
    }

    static func shouldIgnoreSynthesizedMove(synthesizing: Bool) -> Bool {
        synthesizing
    }
}

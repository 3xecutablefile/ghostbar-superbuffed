import Foundation

struct NotchTask: Equatable, Codable {
    var id: String
    var title: String
    var done: Bool
    var createdAt: Double
}

enum TaskCommand: Equatable {
    case add(String)
    case show
}

struct TaskListStore: Equatable {
    var url: URL
    var items: [NotchTask]

    static var defaultURL: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".config/opensuite/ghostbar-tasks.json")
    }

    static var applicationSupportURL: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return root.appendingPathComponent("Ghostbar/ghostbar-tasks.json")
    }

    init(url: URL = TaskListStore.defaultURL) {
        self.url = url
        self.items = Self.load(from: url)
    }

    static func load(from url: URL) -> [NotchTask] {
        if let items = decode(url) { return items }
        if url == defaultURL, let fallback = decode(applicationSupportURL) { return fallback }
        return []
    }

    mutating func add(_ title: String) -> NotchTask {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let task = NotchTask(id: UUID().uuidString, title: cleaned, done: false,
                             createdAt: Date().timeIntervalSince1970)
        if !cleaned.isEmpty { items.append(task) }
        return task
    }

    @discardableResult
    mutating func setDone(id: String, done: Bool) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items[index].done = done
        return true
    }

    mutating func remove(id: String) {
        items.removeAll { $0.id == id }
    }

    func save() throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let payload: [String: Any] = [
            "schemaVersion": 1,
            "tasks": items.map { item -> [String: Any] in
                ["id": item.id, "title": item.title, "done": item.done, "createdAt": item.createdAt]
            }
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
        if url == Self.defaultURL {
            let support = Self.applicationSupportURL
            try FileManager.default.createDirectory(at: support.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: support, options: .atomic)
        }
    }

    private static func decode(_ url: URL) -> [NotchTask]? {
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              data.count <= 1_048_576,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = json["tasks"] as? [[String: Any]] else { return nil }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let title = row["title"] as? String else { return nil }
            let done = (row["done"] as? Bool) ?? (row["done"] as? NSNumber)?.boolValue ?? false
            let created = (row["createdAt"] as? Double) ?? (row["createdAt"] as? NSNumber)?.doubleValue ?? 0
            return NotchTask(id: id, title: title, done: done, createdAt: created)
        }
    }
}

extension TaskCommand {
    static func parse(_ utterance: String) -> TaskCommand? {
        let trimmed = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))
        let lowered = trimmed.lowercased()
        if ["what's on my list", "whats on my list", "show my list", "show my tasks",
            "what is on my list", "open my list", "show the task list"].contains(where: { lowered.contains($0) }) {
            return .show
        }
        let prefixes = ["add ", "put ", "remind me to "]
        guard prefixes.contains(where: { lowered.hasPrefix($0) }) || lowered.contains(" to my list")
                || lowered.contains(" to the list") || lowered.contains(" to my tasks") else { return nil }
        var body = trimmed
        for prefix in ["Add ", "add ", "Put ", "put ", "Remind me to ", "remind me to "] {
            if body.hasPrefix(prefix) { body = String(body.dropFirst(prefix.count)); break }
        }
        for suffix in [" to my list", " to the list", " to my tasks", " to my task list", " on my list"] {
            if body.lowercased().hasSuffix(suffix) {
                body = String(body.dropLast(suffix.count))
                break
            }
        }
        body = body.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'“”‘’."))
        guard !body.isEmpty, body.split(separator: " ").count <= 24 else { return nil }
        if lowered.hasPrefix("add ") || lowered.contains(" to my list") || lowered.contains(" to the list")
            || lowered.contains(" to my tasks") {
            return .add(body)
        }
        return nil
    }
}

import Foundation

struct WakeWordMatch: Equatable {
    var phrase: String
    var command: String
}

enum WakeWordMatcher {
    static let defaultPhrase = "Hey Ghost"
    static let builtInAliases = [
        "hey ghost", "ghost", "hey ultron", "ultron", "hey ghostbar", "ghostbar"
    ]

    static func phrases(configured: String) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in [configured] + builtInAliases {
            let normalized = normalize(raw)
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            result.append(normalized)
        }
        return result.sorted { $0.count > $1.count }
    }

    static func match(_ utterance: String, configuredPhrase: String = defaultPhrase) -> WakeWordMatch? {
        match(utterance, phrases: phrases(configured: configuredPhrase))
    }

    static func match(_ utterance: String, phrases: [String]) -> WakeWordMatch? {
        let original = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return nil }
        let tokens = tokenize(original)
        guard !tokens.isEmpty else { return nil }

        let ranked = phrases.map(normalize).filter { !$0.isEmpty }.sorted { $0.count > $1.count }
        for phrase in ranked {
            let phraseTokens = phrase.split(separator: " ").map(String.init)
            guard tokens.count >= phraseTokens.count else { continue }
            let head = tokens.prefix(phraseTokens.count).map { normalize($0) }
            guard head == phraseTokens else { continue }
            let command = originalRemainder(original, droppingTokens: phraseTokens.count)
            return WakeWordMatch(phrase: phrase, command: command)
        }
        return nil
    }

    static func containsWakeWord(_ utterance: String, configuredPhrase: String = defaultPhrase) -> Bool {
        match(utterance, configuredPhrase: configuredPhrase) != nil
            || phrases(configured: configuredPhrase).contains { phrase in
                let haystack = " " + normalize(utterance) + " "
                return haystack.contains(" " + phrase + " ")
            }
    }

    static func commandAfterWakeWord(_ utterance: String, configuredPhrase: String = defaultPhrase) -> String? {
        if let match = match(utterance, configuredPhrase: configuredPhrase) {
            return match.command
        }
        let normalized = normalize(utterance)
        for phrase in phrases(configured: configuredPhrase) {
            guard let range = normalized.range(of: phrase) else { continue }
            let after = normalized[range.upperBound...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if range.lowerBound == normalized.startIndex || normalized[..<range.lowerBound].trimmingCharacters(in: .whitespaces).isEmpty {
                return after
            }
        }
        return nil
    }

    static func normalize(_ text: String) -> String {
        let scalars = text.lowercased().unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) { return Character(scalar) }
            return " "
        }
        return String(scalars).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func tokenize(_ text: String) -> [String] {
        text.split { isSeparator($0) }.map(String.init).filter { !$0.isEmpty }
    }

    private static func originalRemainder(_ original: String, droppingTokens count: Int) -> String {
        var index = original.startIndex
        var dropped = 0
        while dropped < count, index < original.endIndex {
            while index < original.endIndex, isSeparator(original[index]) {
                index = original.index(after: index)
            }
            guard index < original.endIndex else { break }
            while index < original.endIndex, !isSeparator(original[index]) {
                index = original.index(after: index)
            }
            dropped += 1
        }
        while index < original.endIndex, isSeparator(original[index]) {
            index = original.index(after: index)
        }
        var remainder = String(original[index...])
        while let last = remainder.last, last.isWhitespace || (last.isPunctuation && last != "'" && last != "’") {
            remainder.removeLast()
        }
        return remainder.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isSeparator(_ character: Character) -> Bool {
        if character == "'" || character == "’" { return false }
        return character.isWhitespace || character.isPunctuation || character.isSymbol
    }
}

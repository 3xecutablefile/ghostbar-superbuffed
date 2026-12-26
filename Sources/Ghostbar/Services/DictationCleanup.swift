import Foundation

enum DictationCleanup {
    private static let fillers: Set<String> = [
        "um", "uh", "erm", "er", "ah", "hmm", "mm", "mmm", "uhh", "umm"
    ]
    private static let phrases = ["you know", "i mean", "kind of", "sort of"]

    // Local cleanup never sends audio or text off the Mac. Technical tokens stay intact.
    static func local(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        for phrase in phrases {
            text = text.replacingOccurrences(of: "\\b\(phrase)\\b[, ]*", with: "", options: [.regularExpression, .caseInsensitive])
        }
        let tokens = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var kept: [String] = []
        for token in tokens {
            let bare = token.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).lowercased()
            if fillers.contains(bare) { continue }
            if bare == "like", isFillerLike(token, previous: kept.last, nextIndex: kept.count, tokens: tokens) { continue }
            kept.append(token)
        }
        text = kept.joined(separator: " ")
            .replacingOccurrences(of: "\\s+([,.;:!?])", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return punctuate(text)
    }

    static func looksTechnical(_ token: String) -> Bool {
        let bare = token.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"'()[]{}"))
        guard !bare.isEmpty else { return false }
        if bare.contains(where: { $0.isNumber }) { return true }
        if bare.contains(where: { "./:_-#".contains($0) }) { return true }
        let letters = bare.filter(\.isLetter)
        if letters.count >= 2, letters == letters.uppercased() { return true }
        let chars = Array(bare)
        return chars.dropFirst().contains(where: \.isUppercase)
    }

    private static func isFillerLike(_ token: String, previous: String?, nextIndex: Int, tokens: [String]) -> Bool {
        let bare = token.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).lowercased()
        guard bare == "like" else { return false }
        if looksTechnical(token) { return false }
        if previous == nil { return true }
        if nextIndex + 1 < tokens.count {
            let next = tokens[nextIndex + 1].trimmingCharacters(in: CharacterSet.alphanumerics.inverted).lowercased()
            if ["um", "uh", "you"].contains(next) { return true }
        }
        return token.hasSuffix(",")
    }

    private static func punctuate(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let chars = Array(text)
        var output = ""
        var capitalize = true
        for (index, character) in chars.enumerated() {
            if capitalize, character.isLetter {
                output.append(contentsOf: String(character).uppercased())
                capitalize = false
            } else {
                output.append(character)
            }
            // Dots inside filenames, versions, and paths are not sentence boundaries.
            if ".!?".contains(character) {
                let next = index + 1 < chars.count ? chars[index + 1] : nil
                if next == nil || next?.isWhitespace == true { capitalize = true }
            }
        }
        if let last = output.last, last.isLetter || last.isNumber, output.contains(" ") {
            output.append(".")
        }
        return output
    }
}

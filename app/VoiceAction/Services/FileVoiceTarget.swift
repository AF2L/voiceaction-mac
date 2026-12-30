import Foundation

/// Les noms écrits « Mon-projet.txt » sont souvent transcrits « mon projet ».
/// Seuls les noms du dossier autorisé peuvent devenir une cible.
enum FileVoiceTarget {
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    static func isOpening(_ goal: String) -> Bool {
        let politeness: Set<String> = ["s", "il", "te", "plait", "peux", "tu", "est", "ce", "que", "je", "veux", "voudrais", "bien", "merci"]
        guard let first = words(goal).first(where: { !politeness.contains($0) }) else { return false }
        return ["ouvre", "ouvrir", "retrouve", "retrouver", "cherche", "chercher"].contains(first)
    }

    static func matches(_ goal: String, filenames: [String]) -> [String] {
        let normalized = goal.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
        let exact = filenames.filter { filename in
            let name = filename.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            let pattern = #"(?<![\p{L}\p{N}_.-])"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\p{L}\p{N}_-])"#
            return normalized.range(of: pattern, options: .regularExpression) != nil
        }
        if !exact.isEmpty { return exact }
        let possessives: Set<String> = ["mon", "ma", "mes", "le", "la", "les", "de", "des", "du", "pour", "l", "d"]
        // Avec une extension prononcée, comparer tout le nom demandé :
        // « projet absent point txt » ne doit pas ouvrir « Projet.txt ».
        if hasExplicitExtension(goal) {
            if normalized.contains(".txt") { return [] }
            let tokens = words(goal)
            guard let point = tokens.firstIndex(of: "point") else { return [] }
            let prefix = Array(tokens[..<point])
            let boundary = prefix.lastIndex(where: { ["fichier", "document"].contains($0) })
                ?? prefix.firstIndex(where: { ["ouvre", "ouvrir", "retrouve", "cherche"].contains($0) })
            let target = Array(prefix.dropFirst(boundary.map { $0 + 1 } ?? 0)).filter { !possessives.contains($0) }
            return filenames.filter { filename in
                words((filename as NSString).deletingPathExtension).filter { !possessives.contains($0) } == target
            }
        }
        let spoken = Set(words(goal))
        return filenames.filter { filename in
            let stem = (filename as NSString).deletingPathExtension
            let meaningful = Set(words(stem)).subtracting(possessives)
            return !meaningful.isEmpty && meaningful.isSubset(of: spoken)
        }
    }

    static func hints(_ filenames: [String]) -> [String] {
        Array((["Je valide", "Reprends", "Stop", "Coupe le micro"]
            + filenames.flatMap { [$0, words(($0 as NSString).deletingPathExtension).joined(separator: " ")] }).prefix(100))
    }

    static func hasExplicitExtension(_ text: String) -> Bool {
        let normalized = text.lowercased()
        let tokens = words(text).joined(separator: " ")
        return normalized.contains(".txt") || tokens.contains("point txt") || tokens.contains("point t x t") || tokens.hasSuffix(" txt") || tokens.hasSuffix(" t x t")
    }
}

import Foundation

/// Qui exécute une consigne vocale : VoiceAction seul, ou Claude / Yukkai qui réfléchit puis renvoie
/// des consignes en texte (formulaires, réponses à trouver). L'humain choisit : un mode par défaut
/// dans le menu 🎙️, et un choix à la voix pour une seule consigne (« Avec Claude, … », « Seul, … »).
enum PilotMode: String, CaseIterable {
    case solo, assistant
    static let key = "pilotMode"
    static var current: PilotMode {
        get { PilotMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .solo }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

enum PilotRoute: Equatable {
    /// VoiceAction exécute seul (préfixe « seul » retiré).
    case solo(String)
    /// Confier à Claude ou Yukkai ; texte vide = la dernière consigne non traitée.
    case assistant(String)
}

enum PilotRouting {
    private static let toAssistant = [
        "avec claude", "avec yukkai", "avec l'ia", "avec l ia", "avec l'assistant",
        "demande a claude", "demande a yukkai", "confie a claude", "confie a yukkai",
        "claude prends le relais", "yukkai prends le relais", "prends le relais",
        "with claude", "with yukkai", "ask claude", "ask yukkai",
    ]
    private static let toSolo = ["tout seul", "toi meme", "seul", "solo", "by yourself", "on your own"]

    static func route(_ raw: String, mode: PilotMode) -> PilotRoute {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let rest = strip(text, toAssistant) { return .assistant(rest) }
        if let rest = strip(text, toSolo), !rest.isEmpty { return .solo(rest) }
        return mode == .assistant ? .assistant(text) : .solo(text)
    }

    /// Le reste après un préfixe en tête (« Avec Claude, remplis… » → « remplis… »), ou nil.
    private static func strip(_ text: String, _ prefixes: [String]) -> String? {
        let folded = ApplicationCommandParser.normalized(text)
        guard folded.utf16.count == text.utf16.count else { return nil }
        for prefix in prefixes.sorted(by: { $0.count > $1.count }) {
            guard folded.hasPrefix(prefix) else { continue }
            let end = folded.index(folded.startIndex, offsetBy: prefix.count)
            // mot entier : « seul » ≠ « seulement »
            if end < folded.endIndex, folded[end].isLetter { continue }
            let offset = folded.distance(from: folded.startIndex, to: end)
            let rest = String(text[text.index(text.startIndex, offsetBy: offset)...])
            return rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?-—\n"))
        }
        return nil
    }
}

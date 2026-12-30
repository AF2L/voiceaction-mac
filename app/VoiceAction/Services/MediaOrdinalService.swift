//
//  MediaOrdinalService.swift
//  VoiceAction
//
//  « Lance la vidéo numéro 3 » → rang ordinal pour le pipeline vision.
//  Le comptage visuel (cliquer la 3ᵉ vignette) est le point faible connu des
//  modèles de grounding : l'action passe donc TOUJOURS par la carte de
//  confirmation humaine — le modèle propose, l'utilisateur valide.
//
//  Logique pure, sans dépendance AppKit — testable unitairement.
//

import Foundation

// MARK: - Service

enum MediaOrdinalService {

    /// Ordinaux français usuels → rang. Table fixe, jamais interprétée.
    static let ordinalWords: [String: Int] = [
        "première": 1, "premier": 1, "1ère": 1, "1ere": 1,
        "deuxième": 2, "deux": 2, "2ème": 2, "2e": 2,
        "troisième": 3, "trois": 3, "3ème": 3, "3e": 3,
        "quatrième": 4, "quatre": 4,
        "cinquième": 5, "cinq": 5,
        "sixième": 6, "six": 6,
        "septième": 7, "sept": 7,
        "huitième": 8, "huit": 8,
        "neuvième": 9, "neuf": 9,
        "dixième": 10, "dix": 10,
    ]

    /// Verbes qui peuvent introduire une lecture de média.
    private static let mediaVerbs = #"lance|lancer|ouvre|joue|jouer|play|lis|lire"#

    /// Retourne le rang N si l'étape désigne « la vidéo numéro N »
    /// (chiffres, mots ordinaux ou forme « 3e »). Sinon nil.
    static func parseOrdinalVideo(_ text: String) -> Int? {
        let lowered = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard lowered.contains("vidéo") || lowered.contains("video") else { return nil }

        // Forme « numéro N » — le déterminant est optionnel (« lance vidéo 3 »).
        let digits = "^(?:\(mediaVerbs))\\s+(?:la\\s+|le\\s+|l')?(?:vidéo|video)\\s+(?:numéro|numero|n°|no)?\\s*(\\d+)$"
        if let n = firstInt(digits, in: lowered) { return n }

        // Forme « 3e vidéo » / « 3ème vidéo ».
        let suffix = "^(?:\(mediaVerbs))\\s+(?:la\\s+|le\\s+|l')?(\\d+)(?:e|è|eme|ème)\\s+(?:vidéo|video)$"
        if let n = firstInt(suffix, in: lowered) { return n }

        // Forme « troisième vidéo ».
        for (word, rank) in ordinalWords {
            let pattern = "^(?:\(mediaVerbs))\\s+(?:la\\s+|le\\s+|l')?\(word)\\s+(?:vidéo|video)$"
            if matchesPattern(pattern, in: lowered) { return rank }
        }

        // Forme « vidéo numéro trois » (mot après « numéro ») — formulation
        // naturelle qui passait inaperçue le 19/09 : 14 s de recherche d'app
        // inutile puis un clic flou au lieu du fast path média.
        let numberWord = "un|une|deux|trois|quatre|cinq|six|sept|huit|neuf|dix"
        let wordAfterNum = "^(?:\(mediaVerbs))\\s+(?:la\\s+|le\\s+|l')?(?:vidéo|video)\\s+(?:numéro|numero|n°|no)\\s+(\(numberWord))$"
        if let rank = rankForWord(in: lowered, pattern: wordAfterNum) { return rank }

        return nil
    }

    /// Consigne vision : formulation explicite pour GTA1 sur une page résultats.
    static func visionInstruction(rank: Int) -> String {
        "clique sur la vidéo numéro \(rank) dans la liste des résultats, en comptant depuis le haut"
    }

    // MARK: - Mots-nombres

    private static let numberWords: [String: Int] = [
        "un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5,
        "six": 6, "sept": 7, "huit": 8, "neuf": 9, "dix": 10,
    ]

    private static func rankForWord(in text: String, pattern: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              match.range(at: 1).location != NSNotFound,
              let r = Range(match.range(at: 1), in: text) else { return nil }
        return numberWords[text[r].lowercased()]
    }

    // MARK: - Regex helpers

    private static func firstInt(_ pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              match.range(at: 1).location != NSNotFound,
              let r = Range(match.range(at: 1), in: text),
              let n = Int(text[r]) else { return nil }
        return n
    }

    private static func matchesPattern(_ pattern: String, in text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}

//
//  InstructionFilter.swift
//  VoiceAction
//
//  Garde-fou d'intention : une consigne sans AUCUN verbe d'action
//  (« bla-bla », « hello ça va ? », bavardage capté par le micro)
//  ne doit JAMAIS partir en pipeline vision — le modèle de grounding
//  pointe toujours quelque chose par construction, donc un nonsense
//  produisait un clic au hasard (constaté en réel le 20/09).
//
//  Logique pure, testable unitairement. Le refus est explicite côté moteur.
//

import Foundation

// MARK: - Filtre

enum InstructionFilter {

    /// Verbes et marqueurs d'action reconnus (préfixes, matchés après \b).
    /// « va sur/vers/dans » est une expression, pas le verbe isolé —
    /// le « va » de « ça va » ne doit jamais passer pour une action.
    private static let verbPrefixes =
        "clic|cliqu|ouvr|lanc|ferm|quitt|tap|écri|ecri|cherch|recherch|scroll|défil|defil|descend|mont|jou|navigu|envoi|compos|arrêt|arret|stop|actualis|rafraîch|rafraich|zoom|maximis|réduis|reduis|sélectionn|selectionn|coch|décoch|decoch|gliss|swip|retourn|précéd|preced|suivant|cré|cre|va sur|va vers|va dans|v[aà] vers|v[aà] sur"

    /// Verbes courts exigeant une frontière exacte (trop courts en préfixe).
    private static let shortVerbs = "lis|lire|go|open|close|type|write|search|click|scroll|down|up|play"

    /// Question ou bavardage adressé à l'app (16/10 : « Parle-moi de tes consignes, dis-moi
    /// si t'arrives à ouvrir des trucs » contenait « ouvrir » → capture de VoiceAction + IA
    /// visuelle 16 s). Une question ne s'exécute jamais.
    static func isQuestion(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = t.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
        // 28/11 (Lia) : Whisper ajoute parfois « ? » à un ordre (« Dans Firefox, recherche les horaires ? »).
        // Un ordre à l'impératif en tête reste une consigne ; une vraie question (« est-ce que… », « quel… »)
        // reste refusée.
        if t.hasSuffix("?") { return !startsWithImperative(n) }
        let openers = ["parle-moi", "parle moi", "dis-moi", "dis moi", "est-ce que", "est ce que", "explique",
                       "raconte", "pourquoi", "comment ca", "comment tu", "qu'est-ce", "qu est ce", "tu peux me dire",
                       "tu sais", "tu arrives", "t'arrives", "tu m'entends", "tu es la",
                       "what ", "why ", "how ", "tell me", "do you", "are you", "is it", "is there", "who ", "where ", "when "]
        return openers.contains { n.hasPrefix($0) }
    }

    private static let imperatives = ["recherche ", "cherche ", "ouvre ", "clique ", "clic ", "va sur ", "vas sur ",
        "tape ", "ecris ", "ferme ", "lance ", "affiche ", "selectionne ", "coche ", "decoche ", "fais defiler ",
        "descends", "remonte", "retourne ", "navigue ", "search ", "open ", "click ", "go to ", "type ", "close ",
        "reponds ", "prepare ", "redige ", "ouvres ", "cherches ", "recherches ", "cliques "]
    /// Infinitifs après une demande polie (« tu peux m'ouvrir le mail ? »).
    private static let infinitives = ["ouvrir ", "chercher ", "rechercher ", "cliquer ", "aller sur ", "aller ", "taper ", "ecrire ",
        "fermer ", "lancer ", "afficher ", "selectionner ", "cocher ", "repondre ", "preparer ", "rediger ", "naviguer "]
    private static func startsWithImperative(_ folded: String) -> Bool {
        var s = folded.replacingOccurrences(of: #"^(?:dans|sur|in|on) [^,?]{1,40}, *"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"^(?:s'il te plait|s'il vous plait|please),? *"#, with: "", options: .regularExpression)
        // Alex, 01/12 : « tu peux m'ouvrir le mail de Trello ? » est une demande polie, pas une question.
        // « Est-ce que tu peux… ? » reste une question (règle du 16/10).
        let polite = #"^(?:tu (?:peux|pourrais|veux)|peux[- ]tu|pourrais[- ]tu|veux[- ]tu|vous (?:pouvez|pourriez)|pouvez[- ]vous|pourriez[- ]vous|can you|could you) (?:bien |me |m'|nous )?"#
        if let r = s.range(of: polite, options: .regularExpression) {
            let rest = String(s[r.upperBound...])
            return infinitives.contains { rest.hasPrefix($0) }
        }
        // « tu ouvres le mail… ? », « tu m'ouvres… ? »
        s = s.replacingOccurrences(of: #"^(?:tu m'|tu me |tu |vous m'|vous )"#, with: "", options: .regularExpression)
        return imperatives.contains { s.hasPrefix($0) }
    }

    /// True si la consigne contient au moins un verbe d'action.
    static func hasActionVerb(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if lowered.range(
            of: #"\b(?:\#(verbPrefixes))"#,
            options: .regularExpression
        ) != nil { return true }
        if lowered.range(
            of: #"\b(?:\#(shortVerbs))\b"#,
            options: .regularExpression
        ) != nil { return true }
        return false
    }
}

//
//  ScrollExecutorService.swift
//  VoiceAction
//
//  Défilement natif CGEvent (molette synthétique) + intention
//  « scrolle jusqu'à la 3e vidéo et ouvre-la » : boucle défiler →
//  re-détection géométrique jusqu'à ce que la cible soit visible.
//
//  Couvert par la permission Accessibilité (déjà requise par le clic) —
//  même contrat que ClickExecutorService : le serveur Python ne scrolle
//  jamais, l'app est la seule actrice système.
//
//  20/09 : brique née du test « scrolle jusqu'à la 3ᵉ vidéo » qui partait
//  en vision floue et cliquait dans le vide — aucune brique ne savait défiler.
//

import CoreGraphics
import Foundation

// MARK: - Intention

enum ScrollIntent: Equatable {
    /// Défilement simple : « descends de 5 crans », « monte », « scrolle ».
    case simple(crans: Int, up: Bool)
    /// Défilement avec cible : « scroll jusqu'à la vidéo 3 [et ouvre-la] ».
    /// Défile jusqu'à rendre la Nᵉ carte visible ; la sélectionne si un
    /// verbe d'ouverture suit (« ouvre-la », « lance-la »…).
    case untilOrdinal(rank: Int, up: Bool, openAfter: Bool)
}

// MARK: - Service

enum ScrollExecutorService {

    // MARK: Parsing

    /// Verbes de défilement reconnus (début de consigne).
    private static let scrollVerbs =
        #"scrolle|scroller|scroll|descend|descends|descendre|défile|defile|défiler|monte|monter"#

    /// Verbes d'ouverture qui suivent la cible (« … et ouvre-la »).
    private static let openVerbs = #"ouvre|ouvrir|lance|lancer|clique|joue|play"#

    /// Analyse une consigne de défilement. Retourne nil si ce n'est pas du scroll.
    static func parse(_ text: String) -> ScrollIntent? {
        // Normalisation : l'apostrophe typographique du STT (« jusqu'à »).
        let lowered = text
            .lowercased()
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "’", with: "'")

        // La consigne doit COMMENCER par un verbe de scroll (sinon ce n'est
        // pas une intention de défilement — « ouvre la page et descends »
        // passe par la décomposition multi-étapes).
        guard lowered.range(
            of: #"^\s*(?:se\s+)?(?:\#(scrollVerbs))\b"#,
            options: .regularExpression
        ) != nil else { return nil }

        let up = lowered.range(
            of: #"\b(?:monte|monter|vers le haut|en haut)\b"#,
            options: .regularExpression
        ) != nil

        // « jusqu'à la vidéo 3 » / « jusqu'à la troisième vidéo » / « 3e vidéo ».
        if let range = lowered.range(
            of: #"jusqu['aà]{1,2}|jusque\b"#,
            options: .regularExpression
        ) {
            let tail = String(lowered[range.upperBound...])
            let hasMediaNoun = tail.range(
                of: #"\b(?:vidéo|video|élément|element|ligne|carte)\b"#,
                options: .regularExpression
            ) != nil

            if hasMediaNoun, let rank = rank(in: tail) {
                let openAfter = tail.range(
                    of: #"\b(?:\#(openVerbs))\b"#,
                    options: .regularExpression
                ) != nil
                return .untilOrdinal(rank: rank, up: up, openAfter: openAfter)
            }
            // « jusqu'en bas » / « jusqu'à la fin » → long défilement simple.
            return .simple(crans: 10, up: up)
        }

        // « descends de 5 crans / 3 fois / 2 pages ».
        if let match = lowered.range(
            of: #"de\s+(\d+)\s+(?:crans?|fois|lignes?|pages?)"#,
            options: .regularExpression
        ) {
            let digits = lowered[match]
                .components(separatedBy: CharacterSet.decimalDigits)
                .joined()
            if let n = Int(digits), n > 0 {
                return .simple(crans: min(n, 30), up: up)
            }
        }

        // « scrolle » / « descends » sans quantité → défilement standard.
        return .simple(crans: 5, up: up)
    }

    /// Rang demandé dans la fin de consigne : chiffres (« 3 », « 3e »)
    /// ou mots ordinaux (« troisième » — table partagée avec les médias).
    private static func rank(in tail: String) -> Int? {
        if let match = tail.range(
            of: #"\b(?:numéro|numero|n°|no)?\s*(\d+)(?:e|è|eme|ème|st|nd)?\b"#,
            options: .regularExpression
        ) {
            let digits = tail[match]
                .components(separatedBy: CharacterSet.decimalDigits)
                .joined()
            if let n = Int(digits), n > 0 { return n }
        }
        for (word, value) in MediaOrdinalService.ordinalWords {
            if tail.range(of: #"\b\#(word)\b"#, options: .regularExpression) != nil {
                return value
            }
        }
        return nil
    }

    // MARK: Exécution

    /// Un cran = 3 lignes de molette (valeur usuelle d'une souris).
    /// Événements espacés de 90 ms pour que la page ait le temps de défiler.
    /// `async` + Task.sleep : jamais d'usleep bloquant sur le thread principal.
    static func performScroll(crans: Int, up: Bool) async {
        let source = CGEventSource(stateID: .hidSystemState)
        let sign: Int32 = up ? 1 : -1
        for _ in 0..<crans {
            guard !Task.isCancelled else { return }
            guard let event = CGEvent(
                scrollWheelEvent2Source: source,
                units: .line,
                wheelCount: 1,
                wheel1: sign * 3,
                wheel2: 0,
                wheel3: 0
            ) else { continue }
            event.postSynthetic(tap: .cghidEventTap)
            do { try await Task.sleep(nanoseconds: 90_000_000) }
            catch { return }
        }
    }
}

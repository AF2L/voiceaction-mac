//
//  StepPlanner.swift
//  VoiceAction
//
//  Décomposition d'une consigne multi-étapes en étapes exécutables
//  séquentiellement (« ouvre Notes et clique sur le bouton Nouvelle note »
//  → ["ouvre Notes", "clique sur le bouton Nouvelle note"]).
//
//  Prudence de découpage : on ne scinde que si CHAQUE fragment commence par
//  un verbe d'action connu. Sinon « clique sur le bouton OK et Annuler »
//  serait faussement scindé et « Annuler » exécuté comme consigne autonome.
//  Un fragment invalide = la consigne entière part dans le pipeline vision,
//  comportement antérieur préservé.
//
//  Logique pure, sans dépendance AppKit — testable unitairement.
//

import Foundation

// MARK: - Planificateur d'étapes

enum StepPlanner {

    /// Connecteurs en UNE regex combinée — alternation du plus long au plus
    /// court (« et puis » avant « puis », « et » en dernier). Le séparateur
    /// accepte virgule ou espace (« …youtube, puis… », « …youtube et… »).
    private static let connectorPattern =
        #"(?:,\s*|\s+)(?:et\s+puis|et\s+ensuite|puis|ensuite|après\s+quoi|et\s+après|et)\s+"#

    /// Verbes qui ouvrent une étape autonome valide (infinitif + impératif,
    /// accents normalisés en comparaison directe des deux formes courantes).
    private static let stepVerbs: Set<String> = [
        "ouvre", "ouvrir", "lance", "lancer", "ferme", "fermer", "quitte", "quitter",
        "clique", "cliquer", "tape", "taper", "écris", "écrire", "ecris", "ecrire",
        "appuie", "appuyer", "sélectionne", "sélectionner", "selectionne", "selectionner",
        "va", "vas", "aller", "va sur", "presse", "presser",
        // 20/09 : recherche web et lecture média DANS les chaînes
        // (« cherche X dans youtube », « lance la vidéo numéro 3 »).
        "cherche", "chercher", "recherche", "rechercher", "search",
        "joue", "jouer", "lis", "lire", "play",
    ]

    /// Décompose une consigne en étapes. Retourne toujours au moins un
    /// élément (la consigne entière si aucun découpage valide n'est trouvé).
    /// RÉCURSIF : chaque fragment repasse par TOUTES les règles — c'est ce
    /// qui fait fonctionner « ouvre Chrome sur youtube » À L'INTÉRIEUR d'une
    /// chaîne (20/09 : le split site ne s'appliquait qu'au niveau racine).
    static func decompose(_ instruction: String) -> [String] {
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // Cas spécial « ouvre X sur Y » : « sur Y » = un SITE (alias connu ou
        // domaine), jamais un bouton — « clique sur le bouton OK » n'a pas le
        // préfixe ouvre/lance et n'entre jamais ici.
        if let split = splitOpenOnSite(trimmed) {
            return split.flatMap { decompose($0) }
        }

        let parts = splitOnConnectors(trimmed)
        guard parts.count > 1, parts.allSatisfy({ startsWithActionVerb($0) }) else {
            return [trimmed]
        }
        return parts.flatMap { decompose($0) }
    }

    /// « ouvre Firefox sur Gmail » → ["ouvre Firefox", "va sur Gmail"].
    /// La partie droite doit être un site reconnu ; sinon pas de découpage.
    private static func splitOpenOnSite(_ text: String) -> [String]? {
        let lowered = text.lowercased()
        guard lowered.hasPrefix("ouvre ") || lowered.hasPrefix("lance ")
                || lowered.hasPrefix("open ") || lowered.hasPrefix("launch ") else { return nil }
        // « sur » et « avec » : « ouvre Firefox sur Gmail », « ouvre Chrome
        // avec Gmail » → même découpage (bug 19/09 : « avec » non reconnu,
        // la partie droite partait en matching flou).
        for connector in [" sur ", " avec "] {
            guard let range = lowered.range(of: connector) else { continue }
            let left = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            guard !left.isEmpty, !right.isEmpty,
                  URLIntentService.isKnownSite(right) else { return nil }
            return [left, "va sur \(right)"]
        }
        return nil
    }

    /// Découpage sur TOUS les connecteurs en un passage (regex combinée).
    /// Puis decompose() re-traite chaque fragment — la récursion termine car
    /// chaque split retire au moins le connecteur qui l'a produit.
    private static func splitOnConnectors(_ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: connectorPattern, options: [.caseInsensitive]) else {
            return [text]
        }
        let range = NSRange(text.startIndex..., in: text)
        var parts: [String] = []
        var cursor = text.startIndex
        regex.enumerateMatches(in: text, options: [], range: range) { match, _, _ in
            guard let match, let r = Range(match.range, in: text) else { return }
            parts.append(cleanup(String(text[cursor..<r.lowerBound])))
            cursor = r.upperBound
        }
        parts.append(cleanup(String(text[cursor...])))
        return parts.filter { !$0.isEmpty }
    }

    /// Le premier mot de l'étape est-il un verbe d'action connu ?
    /// Les élisions tiretées (« ouvre-lui », « vas-y ») sont comparées
    /// sur leur segment avant tiret.
    static func startsWithActionVerb(_ step: String) -> Bool {
        let firstWord = step.split(separator: " ").first.map(String.init)?.lowercased() ?? ""
        let bare = firstWord.split(separator: "-").first.map(String.init) ?? firstWord
        return stepVerbs.contains(bare)
    }

    /// Nettoie un fragment : espaces + ponctuation de fin résiduelle
    /// (« ouvre Notes, » après découpage sur « ensuite »).
    private static func cleanup(_ part: String) -> String {
        part.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

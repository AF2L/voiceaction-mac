//
//  WebSearchService.swift
//  VoiceAction
//
//  Recherche web native : « cherche hotel paris sur youtube », « search crates ».
//  Zéro vision, zéro IA — construction d'URL via URLComponents (encodage sûr)
//  puis ouverture par URLNavigationService (navigateur nommé ou par défaut).
//
//  Sécurité : la requête passe en URLQueryItem (aucune injection de schéma
//  possible), le moteur vient d'une table fixe, tout le reste part en vision.
//

import Foundation

// MARK: - Intention

struct WebSearchIntent: Equatable {
    let query: String
    let engine: String
    let engineLabel: String
    let url: URL
}

// MARK: - Service

enum WebSearchService {

    /// Moteurs reconnus — clé = mot-clé vocal (FR/EN), valeur = canonique.
    static let engineAliases: [String: String] = [
        "google": "google",
        "youtube": "youtube",
        "wikipedia": "wikipedia",
        "wikipédia": "wikipedia",
        "wiki": "wikipedia",
        "amazon": "amazon",
        "maps": "maps",
        "duckduckgo": "duckduckgo",
        "ddg": "duckduckgo",
    ]

    static func label(for engine: String) -> String {
        switch engine {
        case "youtube": "YouTube"
        case "wikipedia": "Wikipédia"
        case "amazon": "Amazon"
        case "maps": "Google Maps"
        case "duckduckgo": "DuckDuckGo"
        default: "Google"
        }
    }

    private static let searchPattern =
        #"^(?:cherche|recherche|rechercher|search)(?:\s+moi)?\s+(?:sur\s+)?(.+)$"#
    private static let engineSuffixPattern =
        #"\s+(?:sur|dans|on)\s+(google|youtube|wikipédia|wikipedia|wiki|amazon|maps|duckduckgo|ddg)\s*[.!?]?\s*$"#

    /// Détecte une intention de recherche : verbe + requête, moteur optionnel
    /// en suffixe (« … sur youtube »). Google par défaut.
    ///
    /// `inheritedEngine` : moteur hérité du CONTEXTE de la chaîne (« ouvre
    /// Chrome sur youtube, puis cherche Amixem » → la recherche est YouTube,
    /// pas Google). Un moteur explicite dans la consigne gagne toujours.
    static func parseSearch(_ text: String, inheritedEngine: String? = nil) -> WebSearchIntent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 5 else { return nil }
        guard var query = firstCapture(searchPattern, in: trimmed)?
            .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }

        var engine = "google"
        var suffixMatched = false
        if let engineWord = firstCapture(engineSuffixPattern, in: query),
           let canonical = engineAliases[engineWord.lowercased()] {
            engine = canonical
            suffixMatched = true
            // Retirer la fin « sur/dans/on + moteur » via le match complet
            // (20/09 : « dans youtube » dicté à la voix est le cas usuel).
            if let suffixRange = fullMatchRange(engineSuffixPattern, in: query) {
                query = String(query[query.startIndex..<suffixRange.lowerBound])
            }
        }
        // 20/09 : sans moteur explicite, hériter du contexte de navigation
        // (« va sur YouTube » à l'étape précédente). Le log affiche le moteur.
        if !suffixMatched, let inherited = inheritedEngine,
           let canonical = engineAliases[inherited.lowercased()] {
            engine = canonical
        }

        // 20/09 : « cherche Amixem dedans » — « dedans » est un filler oral
        // en FIN de requête, jamais un mot-clé utile (« hotel dans le marais »
        // n'est PAS touché : « dedans » n'y est pas terminal).
        if let range = query.range(of: #"[,;]?\s*dedans[.!?…]*\s*$"#,
                                   options: [.regularExpression, .caseInsensitive]) {
            query = String(query[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }

        // Guillemets résiduels (consigne dictée entre guillemets).
        query = query.trimmingCharacters(in: CharacterSet(charactersIn: "\"«»“” "))
        guard query.count >= 2 else { return nil }
        guard let url = buildURL(query: query, engine: engine) else { return nil }
        return WebSearchIntent(
            query: query,
            engine: engine,
            engineLabel: label(for: engine),
            url: url
        )
    }

    /// URL du moteur — URLComponents garantit l'encodage (accents, espaces).
    static func buildURL(query: String, engine: String) -> URL? {
        let comps: URLComponents
        let items: [URLQueryItem]
        switch engine {
        case "youtube":
            comps = URLComponents(string: "https://www.youtube.com/results")!
            items = [URLQueryItem(name: "search_query", value: query)]
        case "wikipedia":
            comps = URLComponents(string: "https://fr.wikipedia.org/w/index.php")!
            items = [URLQueryItem(name: "search", value: query)]
        case "amazon":
            comps = URLComponents(string: "https://www.amazon.fr/s")!
            items = [URLQueryItem(name: "k", value: query)]
        case "maps":
            comps = URLComponents(string: "https://www.google.com/maps/search")!
            items = [
                URLQueryItem(name: "api", value: "1"),
                URLQueryItem(name: "query", value: query),
            ]
        case "duckduckgo":
            comps = URLComponents(string: "https://duckduckgo.com/")!
            items = [URLQueryItem(name: "q", value: query)]
        default:
            comps = URLComponents(string: "https://www.google.com/search")!
            items = [URLQueryItem(name: "q", value: query)]
        }
        var mutable = comps
        mutable.queryItems = items
        return mutable.url
    }

    // MARK: - Regex helpers

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        captures(pattern, in: text).first
    }

    /// Range du match COMPLET (pas seulement les groupes) — pour retirer
    /// proprement un suffixe de la requête.
    private static func fullMatchRange(_ pattern: String, in text: String) -> Range<String.Index>? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              let r = Range(match.range, in: text) else { return nil }
        return r
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return [] }
        var out: [String] = []
        for i in 1..<match.numberOfRanges where match.range(at: i).location != NSNotFound {
            if let r = Range(match.range(at: i), in: text) { out.append(String(text[r])) }
        }
        return out
    }
}

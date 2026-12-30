//
//  URLIntentService.swift
//  VoiceAction
//
//  Navigation web native : « va sur Gmail », « ouvre gmail.com », « go to youtube ».
//  Zéro vision, zéro IA — mapping d'alias + détection de domaine + schéma forcé https.
//
//  Sécurité : seuls http(s) sont acceptés. « javascript: », « file: » et tout
//  schéma non-web est rejeté. L'alias est une table fixe, jamais interprétée.
//
//  Navigation dans un navigateur PRÉCIS : si l'app au premier plan est un
//  navigateur connu (chaîne multi-étapes « ouvre Firefox sur Gmail »), l'URL
//  s'ouvre dedans via `open -a`. Sinon, navigateur par défaut (NSWorkspace).
//

import AppKit

// MARK: - Intention

struct NavigationIntent: Equatable {
    let site: String
    let url: URL
}

// MARK: - Service

enum URLIntentService {

    /// Alias usuels — valeur = domaine canonique. Table fixe, testée.
    static let siteAliases: [String: String] = [
        "gmail": "mail.google.com",
        "gmail.com": "mail.google.com",
        "google": "www.google.com",
        "youtube": "www.youtube.com",
        "maps": "maps.google.com",
        "drive": "drive.google.com",
        "google drive": "drive.google.com",
        "google docs": "docs.google.com",
        "google sheets": "sheets.google.com",
        "google agenda": "calendar.google.com",
        "google calendar": "calendar.google.com",
        "google maps": "maps.google.com",
        "agenda": "calendar.google.com",
        "calendar": "calendar.google.com",
        "whatsapp": "web.whatsapp.com",
        "chatgpt": "chatgpt.com",
        "github": "github.com",
        "linkedin": "www.linkedin.com",
        "twitter": "x.com",
        "x": "x.com",
        "reddit": "www.reddit.com",
        "instagram": "www.instagram.com",
        "facebook": "www.facebook.com",
        "netflix": "www.netflix.com",
        "amazon": "www.amazon.fr",
        "wikipedia": "fr.wikipedia.org",
    ]

    /// Bundle IDs des navigateurs reconnus (navigation dans l'app au premier plan).
    static let knownBrowsers: [String: String] = [
        "org.mozilla.firefox": "Firefox",
        "com.google.Chrome": "Google Chrome",
        "com.apple.Safari": "Safari",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.brave.Browser": "Brave",
        "company.thebrowser.Browser": "Arc",
        // 20/09 : extension aux autres navigateurs usuels.
        "com.operasoftware.Opera": "Opera",
        "com.vivaldi.Vivaldi": "Vivaldi",
        "com.thebrowser.Browser": "Arc (ancien bundle)",  // pré-2024
        "comduckduckgo.macos": "DuckDuckGo",
        "com.kagi.kagimacOS": "Orion",
    ]

    /// Fallback navigateur : si l'app nommée dans la consigne n'est pas un
    /// navigateur connu ET n'est pas installée, on tente les principaux dans
    /// l'ordre — jamais d'échec sec « app introuvable ».
    static let browserFallbackOrder = [
        "Safari", "Google Chrome", "Firefox", "Microsoft Edge", "Brave", "Opera",
    ]

    /// Un navigateur (connu ou installé) répond-il au nom donné ?
    /// Complète knownBrowsers par une recherche Spotlight restreinte.
    static func findBrowser(named name: String) async -> String? {
        for (bundleID, label) in knownBrowsers where label.lowercased() == name.lowercased() {
            return label
        }
        // Noms alternatifs usuels.
        let aliases = ["chrome": "Google Chrome", "safari": "Safari", "edge": "Microsoft Edge"]
        if let alias = aliases[name.lowercased()] {
            return alias
        }
        // Dernier recours : une app installée contenant le nom (ex. Chromium,
        // variantes Arc). La recherche Spotlight est async — l'appelant l'est.
        guard let match = await AppLauncherService().bestMatch(for: name) else { return nil }
        return knownBrowsers.values.contains(match.name) ? match.name : nil
    }

    /// Détecte une intention de navigation dans une étape :
    /// « va sur X », « aller sur X », « go to X », ou « ouvre X » où X est
    /// un site (alias connu ou contenant un point).
    static func parseNavigation(_ text: String) async -> NavigationIntent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return nil }

        let target: String?
        let navPattern = #"^(?:va|vas|vais|aller|go)\s+sur\s+(.+)$|^go\s+to\s+(.+)$"#
        if let match = firstMatch(navPattern, in: trimmed) {
            target = match
        } else {
            // « ouvre X » où X ressemble à un site (alias ou domaine),
            // pas à une app installée.
            let openPattern = #"^(?:ouvre|ouvrir|lance|lancer|open|launch)(?:[-\s]moi)?\s+(.+)$"#
            guard let candidate = firstMatch(openPattern, in: trimmed),
                  looksLikeSite(candidate) else { return nil }
            target = candidate
        }

        guard let target else { return nil }
        guard let url = url(for: target) else { return nil }
        return NavigationIntent(site: target, url: url)
    }

    /// Construit l'URL depuis un alias ou un domaine. Schéma forcé https,
    /// tout autre schéma explicite que http(s) est rejeté.
    static func url(for site: String) -> URL? {
        let cleaned = site
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?,;"))
        guard !cleaned.isEmpty else { return nil }

        let host = siteAliases[cleaned] ?? cleaned

        // Rejet explicite des schémas non-web avant construction.
        if let explicit = URL(string: host), let scheme = explicit.scheme {
            guard scheme == "http" || scheme == "https" else { return nil }
            return explicit
        }
        // Un host sans schéma : https par défaut.
        guard host.contains(".") else { return nil }
        return URL(string: "https://\(host)")
    }

    /// Exposé pour StepPlanner : la cible est-elle un site (alias ou domaine) ?
    static func isKnownSite(_ candidate: String) -> Bool {
        looksLikeSite(candidate)
    }

    /// Alias connu OU ressemble à un domaine (contient un point, sans espace).
    private static func looksLikeSite(_ candidate: String) -> Bool {
        let lowered = candidate.lowercased().trimmingCharacters(in: .whitespaces)
        if siteAliases[lowered.trimmingCharacters(in: CharacterSet(charactersIn: ".!?,;"))] != nil {
            return true
        }
        return lowered.contains(".") && !lowered.contains(" ")
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        for index in 1..<match.numberOfRanges where match.range(at: index).location != NSNotFound {
            if let groupRange = Range(match.range(at: index), in: text) {
                return String(text[groupRange])
            }
        }
        return nil
    }
}

// MARK: - Exécution

struct URLNavigationService {

    /// Ouvre l'URL dans le navigateur au premier plan s'il en est un,
    /// sinon dans le navigateur par défaut. `preferredBrowser` : navigateur
    /// explicitement nommé dans la consigne (« cherche X sur Firefox ») —
    /// fallback robuste si absent (bug 20/09 : Chromium installé en
    /// « Chromium.app » hors table → échec sec).
    func open(_ intent: NavigationIntent, frontmostBundleID: String, preferredBrowser: String? = nil) async {
        if let preferredBrowser {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", preferredBrowser, intent.url.absoluteString]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 { return }
            } catch { /* fallback dessous */ }
        }
        if let browserName = URLIntentService.knownBrowsers[frontmostBundleID] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", browserName, intent.url.absoluteString]
            try? process.run()
            process.waitUntilExit()
        } else {
            await NSWorkspace.shared.open(intent.url)
        }
    }

    /// Ouvre l'URL d'une recherche dans le navigateur (même contrat que
    /// open(_:frontmostBundleID:preferredBrowser:) — bridge WebKit natif,
    /// aucune API tierce.
    func openSearch(_ intent: WebSearchIntent, frontmostBundleID: String, preferredBrowser: String? = nil) async {
        let navigation = NavigationIntent(site: "recherche", url: intent.url)
        await open(navigation, frontmostBundleID: frontmostBundleID, preferredBrowser: preferredBrowser)
    }
}

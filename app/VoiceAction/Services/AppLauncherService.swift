//
//  AppLauncherService.swift
//  VoiceAction
//
//  Fast path système : « ouvre X » → lancement natif via LaunchServices.
//  Aucun appel vision, aucun coût IA — une intention déterministe.
//  Ne lance JAMAIS sans confirmation humaine (politique v1 du moteur).
//
//  Sécurité d'exécution : ce service n'utilise JAMAIS Bundle(url:) —
//  initWithURL: lève une exception Objective-C (inattrapable en Swift) sur
//  les bundles invalides ; les Info.plist sont lus via PropertyListSerialization.
//  Crash historique 19/09/2026 : Bundle(url:) sur une URL Spotlight stale → SIGABRT.
//

import AppKit

// MARK: - Match

struct AppMatch: Equatable {
    let name: String
    let bundleURL: URL
    let bundleID: String?
    let running: Bool
    let score: Double
}

// MARK: - Service

struct AppLauncherService {

    /// Seuil en dessous duquel on refuse de proposer un lancement
    /// (l'instruction repart alors dans le pipeline vision).
    /// Le match « contient » (0.8) passe le seuil : la confirmation
    /// humaine avant lancement reste le garde-fou anti-faux positif.
    static let confidenceThreshold = 0.75

    // MARK: Intention

    /// Extrait la cible d'une intention d'ouverture (« ouvre Safari » → "Safari").
    /// Retourne nil si l'instruction n'est PAS une intention d'ouverture —
    /// dans ce cas l'instruction doit partir dans le pipeline vision normal.
    static func parseOpenIntent(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return nil }

        // Verbes d'ouverture en tête d'instruction (FR + EN).
        let verbPattern = #"^(?:ouvre|ouvrir|lance|lancer|open|launch)(?:[-\s]moi)?\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: verbPattern, options: [.caseInsensitive, .anchorsMatchLines]) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, options: [], range: range),
              match.range(at: 1).location != NSNotFound,
              let verbRange = Range(match.range(at: 1), in: trimmed) else {
            return nil
        }

        let target = cleanTarget(String(trimmed[verbRange]))
        return target.count >= 2 ? target : nil
    }

    /// Extrait la cible d'une intention de fermeture (« ferme Safari » → "Safari").
    /// Retourne nil si l'instruction n'est PAS une intention de fermeture —
    /// une fermeture d'élément UI (« ferme l'onglet ») reste dans le pipeline
    /// vision : c'est le matcher d'apps qui tranche (cf. handleCloseIntent).
    static func parseCloseIntent(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return nil }

        // Verbes de fermeture en tête d'instruction (FR + EN).
        let verbPattern = #"^(?:ferme|fermer|quitte|quitter|close|quit|exit)(?:[-\s]moi)?\s+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: verbPattern, options: [.caseInsensitive, .anchorsMatchLines]) else {
            return nil
        }
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let match = regex.firstMatch(in: trimmed, options: [], range: range),
              match.range(at: 1).location != NSNotFound,
              let verbRange = Range(match.range(at: 1), in: trimmed) else {
            return nil
        }
        let target = cleanTarget(String(trimmed[verbRange]))
        return target.count >= 2 ? target : nil
    }

    /// Nettoyage commun aux deux parseurs : articles, guillemets, ponctuation finale.
    static func cleanTarget(_ raw: String) -> String {
        var target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        target = target.trimmingCharacters(in: CharacterSet(charactersIn: "\"'«» .!?"))
        for article in ["l'application ", "l'app ", "l application ", "l'appli ", "la ", "le ", "l'", "the "] {
            if target.lowercased().hasPrefix(article.lowercased()) {
                target = String(target.dropFirst(article.count))
                break
            }
        }
        return target.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Recherche

    /// Meilleur match pour une cible : apps en cours + dossiers standard
    /// (sync, instantané) puis enrichissement Spotlight si pas de match exact.
    func bestMatch(for query: String) async -> AppMatch? {
        var best: AppMatch?
        var bestScore = 0.0

        func consider(_ candidate: AppMatch) {
            let s = Self.score(name: candidate.name, query: query)
            if s > bestScore {
                bestScore = s
                best = candidate
            }
        }

        for candidate in runningApps() { consider(candidate) }
        for candidate in Self.standardFolderApps() { consider(candidate) }

        // Spotlight seulement si aucun match exact déjà trouvé.
        if bestScore < 1.0 {
            for candidate in await Self.indexedApps() { consider(candidate) }
        }

        guard let best, bestScore >= Self.confidenceThreshold else { return nil }
        // 19/09 : le score affiché était toujours 0% — le candidat retenait
        // son score d'origine au lieu du score de matching calculé.
        return AppMatch(name: best.name, bundleURL: best.bundleURL,
                        bundleID: best.bundleID, running: best.running,
                        score: bestScore >= Self.confidenceThreshold ? bestScore : 0)
    }

    /// Score de ressemblance nom ↔ requête.
    /// exact = 1.0, préfixe = 0.85, mot entier = 0.8 (ex. « chrome » → « Google Chrome »).
    /// Jamais de sous-mot : « gmail » ne matche PAS « Mail » (bug 19/09).
    static func score(name: String, query: String) -> Double {
        let n = name.lowercased()
        let q = query.lowercased()
        if n == q { return 1.0 }
        if n.hasPrefix(q) || q.hasPrefix(n) { return 0.85 }
        // Contenance sur frontière de mot UNIQUEMENT. Bug 19/09 : « gmail »
        // contient « mail » → score 0.8 → « ouvre Gmail » lançait Mail.app.
        // Un sous-mot d'un mot plus long ne compte pas ; « firefox » matche
        // toujours « Firefox sur Gmail » (mot entier).
        if matchesWholeWord(q, n) || matchesWholeWord(n, q) { return 0.8 }
        return 0.0
    }

    /// Le mot apparaît-il comme mot entier dans le texte (frontières \b) ?
    private static func matchesWholeWord(_ text: String, _ word: String) -> Bool {
        guard !word.isEmpty else { return false }
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: word) + "\\b"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    // MARK: Sources

    /// Apps actuellement en cours (apps régulières visibles par l'utilisateur).
    /// Utilisé par le fast path de fermeture (« ferme X »).
    func runningMatches() -> [AppMatch] {
        runningApps()
    }

    private func runningApps() -> [AppMatch] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let name = app.localizedName, !name.isEmpty else { return nil }
                return AppMatch(
                    name: name,
                    bundleURL: app.bundleURL ?? URL(fileURLWithPath: "/Applications"),
                    bundleID: app.bundleIdentifier,
                    running: true,
                    score: 0 // recalculé par score(name:query:)
                )
            }
    }

    /// Apps des dossiers standards (sync, ~ms, pas de dépendance Spotlight).
    /// Couvre le cas nominal (« Chrome vient d'être installé dans /Applications »).
    private static func standardFolderApps() -> [AppMatch] {
        let fileManager = FileManager.default
        let folders = fileManager.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask, .systemDomainMask])
        var seen = Set<String>()
        var matches: [AppMatch] = []

        for folder in folders {
            let children = (try? fileManager.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            )) ?? []
            for url in children where url.pathExtension == "app" {
                guard !seen.contains(url.path) else { continue }
                seen.insert(url.path)
                if let match = appMatch(fromBundleURL: url, running: false) {
                    matches.append(match)
                }
            }
        }
        return matches
    }

    /// Apps indexées par Spotlight (enrichissement seulement, timeout borné).
    /// URL(fileURLWithPath:) et non URL(string:) : mdfind renvoie des chemins
    /// avec espaces (« /Applications/Google Chrome.app ») que URL(string:) rejette.
    private static func indexedApps() async -> [AppMatch] {
        // mdfind écrit dans un fichier temporaire : pas de pipe, pas de deadlock,
        // pas d'état mutable partagé (les handlers de lecture sont un piège Swift 6).
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("voiceaction-mdfind-\(UUID().uuidString).txt")
        if !FileManager.default.fileExists(atPath: outputURL.path) {
            FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = ["kMDItemContentTypeTree == 'com.apple.application'"]
        let outputHandle = try? FileHandle(forWritingTo: outputURL)
        process.standardOutput = outputHandle
        process.standardError = FileHandle.nullDevice
        defer {
            try? outputHandle?.close()
            try? FileManager.default.removeItem(at: outputURL)
        }

        do {
            try process.run()
        } catch {
            return []
        }

        // Timeout réel : polling asynchrone 50 ms, terminate à 3 s.
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning && Date() < deadline {
            if Task.isCancelled { process.terminate(); return [] }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        if process.isRunning { process.terminate(); return [] }
        // isRunning a déjà confirmé la sortie. waitUntilExit peut rester
        // dans sa boucle Foundation même après elle (observé dans l'autotest)
        // et détruit alors le délai borné de la recherche d'application.

        let output = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? ""

        let fileManager = FileManager.default
        var seen = Set<String>()
        var matches: [AppMatch] = []
        for line in output.split(separator: "\n") {
            let path = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard path.hasSuffix(".app"), !seen.contains(path) else { continue }
            seen.insert(path)
            let url = URL(fileURLWithPath: path)
            guard fileManager.fileExists(atPath: path),
                  let match = appMatch(fromBundleURL: url, running: false) else { continue }
            matches.append(match)
        }
        return matches
    }

    // MARK: Lecture de bundle sans exception Objective-C

    /// Construit un AppMatch en lisant Contents/Info.plist directement.
    /// Ne touche JAMAIS à Bundle(url:) — voir l'en-tête du fichier.
    /// Retourne nil si le bundle est illisible (plutôt que crasher).
    private static func appMatch(fromBundleURL url: URL, running: Bool) -> AppMatch? {
        guard let info = infoPlist(at: url) else { return nil }
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        guard !name.isEmpty else { return nil }
        return AppMatch(
            name: name,
            bundleURL: url,
            bundleID: info["CFBundleIdentifier"] as? String,
            running: running,
            score: 0
        )
    }

    /// Lecture pure Swift du Info.plist d'un bundle .app.
    /// PropertyListSerialization lève des erreurs Swift attrapables,
    /// contrairement à Bundle(url:) qui lève une exception ObjC fatale.
    private static func infoPlist(at appURL: URL) -> [String: Any]? {
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}

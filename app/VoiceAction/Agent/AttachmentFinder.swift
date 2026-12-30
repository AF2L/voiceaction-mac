import Foundation

/// Trouver le document qu'Alex veut joindre (11/12/2026, D41 : « tous les dossiers sauf système : téléchargements, documents,
/// images, vidéos, bureau… »). Recherche par le nom dit (Spotlight), seulement dans les dossiers personnels non cachés, jamais
/// dans la Bibliothèque, un dossier caché, une app, ni un fichier qui ressemble à un secret (clé, mot de passe, trousseau).
/// Plusieurs candidats aussi bons : on n'en choisit aucun, on les nomme à Alex.
struct AttachmentFinder {
    var home = FileManager.default.homeDirectoryForCurrentUser
    /// `mdfind -name <texte> -onlyin <dossier>` ; remplaçable par un essai.
    var spotlight: (String, URL) -> [URL] = AttachmentFinder.mdfind

    static let neverFolders: Set<String> = ["library", "applications", "system", "bibliotheque", ".trash"]
    static let secretWords: Set<String> = ["password", "passwords", "motdepasse", "secret", "secrets", "token", "tokens", "keychain", "trousseau",
                                           "credentials", "identifiants", "cle", "cles", "key", "keys", "id_rsa", "id_ed25519", "privatekey"]
    static let secretExtensions: Set<String> = ["key", "pem", "p12", "pfx", "kdbx", "keychain", "keychain-db", "env", "ovpn", "gpg", "asc", "sqlite", "db"]

    /// Les dossiers où chercher : ceux du dossier personnel, non cachés, sauf la Bibliothèque et les apps.
    func roots() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                && !Self.neverFolders.contains(FileVoiceTarget.words(url.lastPathComponent).joined())
                && !url.lastPathComponent.hasPrefix(".")
        }
    }

    /// Un fichier qu'on ne joint jamais : caché, dans la Bibliothèque, une app, ou qui ressemble à un secret.
    func allowed(_ url: URL) -> Bool {
        // /var et /private/var sont le même dossier : comparer les chemins résolus
        let path = url.resolvingSymlinksInPath().path
        let base = home.resolvingSymlinksInPath().path
        guard path.hasPrefix(base + "/") else { return false }
        let relative = path.dropFirst(base.count + 1).split(separator: "/").map(String.init)
        guard let top = relative.first, !Self.neverFolders.contains(FileVoiceTarget.words(top).joined()) else { return false }
        if relative.contains(where: { $0.hasPrefix(".") || $0.hasSuffix(".app") || $0.hasSuffix(".photoslibrary") }) { return false }
        let name = url.deletingPathExtension().lastPathComponent
        let words = FileVoiceTarget.words(name)
        let glued = words.joined()   // « mots-de-passe » → « motsdepasse »
        if !Self.secretWords.isDisjoint(with: Set(words)) || Self.secretExtensions.contains(url.pathExtension.lowercased())
            || ["motdepasse", "motsdepasse", "password", "secret", "token", "idrsa", "ided25519", "iddsa", "idecdsa", "privatekey"].contains(where: glued.contains)
            || Self.looksSecret(url) { return false }
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
    }

    /// Où un document peut être joint : une messagerie de l'app, ou une messagerie web connue.
    static let mailHosts = ["mail.google.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com", "web.whatsapp.com",
                            "web.telegram.org", "mail.yahoo.com", "mail.proton.me", "webmail.free.fr", "mail.orange.fr", "www.laposte.net"]
    static func messagingPlace(app: SupportedApplication, host: String) -> Bool {
        if [.whatsapp, .telegram].contains(app) { return true }
        return app.browser && mailHosts.contains(host)
    }

    /// Une clé ou un secret par son CONTENU (relecture de sécurité du 11/12 : le nom ne suffit pas, « id_rsa » se découpe).
    static func looksSecret(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return true }   // illisible : on ne le joint pas
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 4096)) ?? Data(), as: UTF8.self)
        return head.contains("PRIVATE KEY") || head.contains("BEGIN OPENSSH") || head.contains("BEGIN PGP") || head.contains("sb_secret")
            || head.range(of: #"(?i)\b(?:api[_-]?key|secret|password|passwd|token)\s*[:=]"#, options: .regularExpression) != nil
    }

    enum Outcome: Equatable { case none, one(URL), several([URL]) }

    /// Le fichier dont le nom porte tous les mots dits (sans les petits mots) ; le plus proche, ou plusieurs à nommer.
    func find(_ said: String) -> Outcome {
        let small: Set<String> = ["le", "la", "les", "l", "un", "une", "des", "de", "du", "d", "mon", "ma", "mes", "fichier", "document",
                                  "doc", "piece", "jointe", "photo", "image", "video", "pdf", "the", "file", "a"]
        let words = FileVoiceTarget.words(said).filter { !small.contains($0) }
        guard !words.isEmpty, let longest = words.max(by: { $0.count < $1.count }) else { return .none }
        var seen = Set<String>(), found: [URL] = []
        for root in roots() {
            for url in spotlight(longest, root) where seen.insert(url.standardizedFileURL.path).inserted && allowed(url) {
                let name = Set(FileVoiceTarget.words(url.deletingPathExtension().lastPathComponent))
                if words.allSatisfy({ w in name.contains(w) || name.contains { $0.hasPrefix(w) } }) { found.append(url) }
            }
        }
        guard !found.isEmpty else { return .none }
        // le nom le plus court (le plus proche de ce qui est dit), puis le plus récent
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        let ranked = found.sorted { a, b in
            let la = a.deletingPathExtension().lastPathComponent.count, lb = b.deletingPathExtension().lastPathComponent.count
            return la != lb ? la < lb : date(a) > date(b)
        }
        if ranked.count == 1 { return .one(ranked[0]) }
        let exact = ranked.filter { FileVoiceTarget.words($0.deletingPathExtension().lastPathComponent) == words }
        if exact.count == 1 { return .one(exact[0]) }
        return .several(Array(ranked.prefix(4)))
    }

    static func mdfind(_ text: String, _ root: URL) -> [URL] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["-onlyin", root.path, "-name", text]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").prefix(200).map { URL(fileURLWithPath: String($0)) }
    }
}

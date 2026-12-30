//
//  VoiceService.swift
//  VoiceAction
//
//  La SEULE voix de l'app (D38, décision d'Alex du 06/12/2026) : Pocket TTS, la voix d'Ana, pour tout ce que l'app dit —
//  verdicts, erreurs, annonces, et la relecture du destinataire et du texte avant un envoi (D31). Plus de voix du Mac,
//  pas de voix de secours : sans service, l'app écrit (panneau, journal) mais ne parle pas, et le dit dans le journal.
//
//  Le service est une petite app d'aide (« VoiceAction Voix ») lancée par les SERVICES DU MAC, jamais en programme
//  enfant : essai du 06/12 (docs/faisabilite.md), un programme lancé par VoiceAction hérite de tous ses droits, une app
//  lancée par les services du Mac n'en hérite d'aucun. La voix n'a donc ni accessibilité, ni écran, ni micro ; et elle
//  joue dans un AUTRE programme que VoiceAction, ce que la garde du « oui » (AudioOutputWatch) sait voir.
//

import AppKit
import Foundation

@MainActor
final class VoiceService {
    static let shared = VoiceService()

    /// Ce qui envoie une demande au service (remplaçable dans les tests).
    var transport: (URLRequest) async throws -> (Data, Int) = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
    /// Ce qui lance l'app d'aide (remplaçable dans les tests).
    var launcher: (URL, [String]) async -> Bool = { bundle, arguments in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = false
        return (try? await NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)) != nil
    }

    /// Le journal de l'app (branché au lancement sur `ActionEngineStore.appendLog`).
    var log: (String) -> Void = { _ in }

    static let bundleIdentifier = "io.github.af2l.voiceaction.voix"
    static let defaultVoice = "estelle"
    static let voiceKey = "VoiceAction.voix.choisie"

    let folder: URL
    /// Le Python qui porte Pocket TTS (celui d'Ana aujourd'hui ; embarqué dans l'app à l'étape 3).
    var python = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/echo-vocal/voix-pocket/bin/python")
    private(set) var port: Int?
    private(set) var token: String?
    private(set) var lastProblem: String?
    private var starting: Task<Bool, Never>?

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceAction/voix", isDirectory: true)) {
        self.folder = folder
    }

    /// Les réglages de l'app ; sous les tests, un domaine à part (les tests tournent dans l'app : jamais la vraie voix choisie).
    var defaults: UserDefaults = RunContext.underTests ? UserDefaults(suiteName: "VoiceActionTests.voix")! : .standard
    var chosenVoice: String {
        get { defaults.string(forKey: Self.voiceKey) ?? Self.defaultVoice }
        set { defaults.set(newValue, forKey: Self.voiceKey) }
    }

    /// Le lecteur de son, par son chemin complet : une app lancée par les services du Mac n'a pas le PATH du terminal
    /// (relecture à froid du 06/12 : ffmpeg n'est que dans /opt/homebrew/bin, la voix serait restée muette).
    static let ffmpegCandidates = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
    var ffmpeg: URL? = VoiceService.ffmpegCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    /// La règle des chiffres d'Ana (`nombres.py`), recopiée dans le dossier de la voix ; jamais lue dans le projet d'Ana.
    var numbersRule: URL? = Bundle.main.url(forResource: "nombres", withExtension: "py", subdirectory: "Ana/chef")

    // MARK: L'app d'aide

    var helperBundle: URL { folder.appendingPathComponent("VoiceAction Voix.app", isDirectory: true) }

    /// Écrit (ou réécrit) l'app d'aide : un Info.plist sans icône dans le Dock, un lanceur qui exécute le Python de la voix
    /// sur la copie du service. Rien d'autre : elle ne demande aucun droit.
    static func writeHelper(at bundle: URL, python: URL, script: URL) throws {
        let fm = FileManager.default
        let macos = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": bundleIdentifier, "CFBundleName": "VoiceAction Voix",
                                    "CFBundleExecutable": "VoiceAction Voix", "CFBundlePackageType": "APPL",
                                    "CFBundleVersion": "1", "LSUIElement": true]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: bundle.appendingPathComponent("Contents/Info.plist"), options: .atomic)
        func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        // les pannes du service (jamais les textes dits : le service n'en écrit aucun) vont dans erreurs.log, à côté
        let launcher = "#!/bin/sh\nexec \(quoted(python.path)) -I \(quoted(script.path)) \"$@\" 2>> \"$1/erreurs.log\"\n"
        let executable = macos.appendingPathComponent("VoiceAction Voix")
        try launcher.write(to: executable, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    }

    /// Un jeton neuf à chaque lancement, dans un fichier lisible par Alex seul.
    static func newToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Le service tourne-t-il (et répond-il avec le jeton) ? Sinon le lancer et attendre qu'il soit prêt (20 s au plus).
    func ensureRunning() async -> Bool {
        if let port, let token {
            if await healthy(port: port, token: token) { return true }
            // une voix occupée à fabriquer une longue phrase peut répondre lentement : la relancer la couperait
            if await healthy(port: port, token: token, timeout: 6) { return true }
        }
        if let starting { return await starting.value }
        let task = Task<Bool, Never> { [weak self] in await self?.start() ?? false }
        starting = task
        let ok = await task.value
        starting = nil
        return ok
    }

    /// Sous les tests, aucune vraie voix ne se lance (sauf un essai qui fournit son propre lanceur).
    var allowRealLaunch = !RunContext.underTests || ProcessInfo.processInfo.environment["VA_ESSAI_VOIX"] == "1"

    /// Combien de temps attendre que la voix soit prête (après un redémarrage du Mac, son chargement a pris ~30 s).
    var readyTimeout: TimeInterval = 90
    /// L'app d'aide de la voix tourne-t-elle (remplaçable dans les tests) ?
    var helperAlive: () -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: VoiceService.bundleIdentifier).isEmpty }
    private var lastLaunch: Date?

    private func start() async -> Bool {
        guard allowRealLaunch else { return problem("pas de vraie voix pendant les tests") }
        let fm = FileManager.default
        let tokenFile = folder.appendingPathComponent("jeton"), stateFile = folder.appendingPathComponent("etat.json")
        // audit des parcours du 07/12 : une voix encore en chargement (lancée il y a peu, toujours là) n'est ni tuée ni
        // relancée — chaque phrase la relançait, et elle n'était jamais prête après un redémarrage lent
        if let lastLaunch, Date().timeIntervalSince(lastLaunch) < readyTimeout + 30, helperAlive(),
           let token = (try? String(contentsOf: tokenFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            if await waitReady(token: token, stateFile: stateFile) { return true }
            return problem("la voix se charge encore")
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            guard let source = Bundle.main.url(forResource: "voix_service", withExtension: "py") else { return problem("service de voix absent de l'app") }
            guard fm.isExecutableFile(atPath: python.path) else { return problem("Python de la voix introuvable") }
            guard let ffmpeg, fm.isExecutableFile(atPath: ffmpeg.path) else { return problem("lecteur de son (ffmpeg) introuvable") }
            let script = folder.appendingPathComponent("voix_service.py")
            try? fm.removeItem(at: script)
            try fm.copyItem(at: source, to: script)
            // la règle des chiffres d'Ana et ses réglages de prononciation (« Alex » → « Alexe ») : copiés à côté du service
            for (name, source) in [("nombres.py", numbersRule), ("reglages.py", numbersRule?.deletingLastPathComponent().appendingPathComponent("reglages.py"))] {
                let target = folder.appendingPathComponent(name)
                try? fm.removeItem(at: target)
                if let source, fm.fileExists(atPath: source.path) { try? fm.copyItem(at: source, to: target) }
            }
            try Self.writeHelper(at: helperBundle, python: python, script: script)
            let token = Self.newToken()
            try token.write(to: tokenFile, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenFile.path)
            try? fm.removeItem(at: stateFile)
            stopHelper()
            // un arrêt forcé n'est pas immédiat : relancer pendant qu'elle meurt réutiliserait l'instance mourante
            for _ in 0..<30 where !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier).isEmpty {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard await launcher(helperBundle, [folder.path, chosenVoice, ffmpeg.path]) else { return problem("l'app d'aide de la voix n'a pas démarré") }
            lastLaunch = Date()
            if await waitReady(token: token, stateFile: stateFile) { return true }
            return problem("la voix ne répond pas (\(Int(readyTimeout)) s)")
        } catch {
            return problem("voix : \(error.localizedDescription)")
        }
    }

    /// Attend que la voix lancée écrive son adresse et réponde, au plus `readyTimeout`.
    private func waitReady(token: String, stateFile: URL) async -> Bool {
        let limit = Date().addingTimeInterval(readyTimeout)
        while Date() < limit {
            try? await Task.sleep(for: .milliseconds(250))
            if let data = try? Data(contentsOf: stateFile),
               let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let port = state["port"] as? Int,
               await healthy(port: port, token: token) {
                self.port = port; self.token = token; lastProblem = nil
                return true
            }
        }
        return false
    }

    private func problem(_ why: String) -> Bool {
        lastProblem = why
        log("🔇 Voix indisponible : \(why) (D38 : pas de voix de secours, le texte reste affiché).")
        return false
    }

    /// Pour les tests : un service déjà prêt à cette adresse.
    func useRunningService(port: Int, token: String) { self.port = port; self.token = token }
    /// Pour les tests : oublier l'adresse sans arrêter quoi que ce soit (jamais la vraie voix d'Alex).
    func forgetService() { port = nil; token = nil }
    /// La voix est-elle prête (service joint, pas de panne notée depuis) ?
    var ready: Bool { port != nil && token != nil && lastProblem == nil }

    /// Arrête l'app d'aide (à la sortie de VoiceAction, ou avant de la relancer).
    func stopHelper() {
        // un serveur Python ne répond pas à la demande polie de quitter (essai réel du 06/12 : il restait allumé) :
        // arrêt forcé de l'app d'aide, et son numéro de programme (écrit par elle dans notre dossier) en secours
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier) { app.forceTerminate() }
        if let data = try? Data(contentsOf: folder.appendingPathComponent("etat.json")),
           let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let pid = state["pid"] as? Int, pid > 1 {
            kill(pid_t(pid), SIGTERM)
        }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("etat.json"))
        port = nil; token = nil
    }

    // MARK: Parler

    func request(_ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 30) -> URLRequest? {
        guard let port, let token, let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(token, forHTTPHeaderField: "X-Jeton")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func healthy(port: Int, token: String, timeout: TimeInterval = 2) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/sante") else { return false }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue(token, forHTTPHeaderField: "X-Jeton")
        guard let (data, code) = try? await transport(request), code == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["pret"] as? Bool == true
    }

    /// Dit le texte avec la voix choisie ; `wait` : rend la main quand tout est joué (D31 : avant d'écouter le « oui »).
    @discardableResult
    func say(_ text: String, wait: Bool) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // le délai suit la longueur (relecture du 06/12 : 120 s ne suffisaient pas pour 4000 caractères, la relecture
        // échouait et la voix continuait après le refus) : 30 s plus 0,15 s par caractère
        let timeout = Self.sayTimeout(characters: text.unicodeScalars.count)
        guard !text.isEmpty, text.unicodeScalars.count <= 4000, await ensureRunning(),
              let request = request("/dire", body: ["texte": text, "attendre": wait], timeout: timeout) else { return false }
        guard let (data, code) = try? await transport(request) else {
            await stop()   // jamais une voix qui continue après un échec
            return problem("la voix n'a pas répondu")
        }
        if !wait { return code == 200 || code == 202 }
        // dite EN ENTIER : le service doit le CONFIRMER (« complet » vrai, autant de caractères qu'envoyés) ; une réponse
        // illisible, coupée ou tronquée vaut échec (revue de sécurité du 06/12 : la relecture D31 échoue fermée)
        guard code == 200, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["complet"] as? Bool == true, object["caracteres"] as? Int == text.unicodeScalars.count else {  // compté comme Python
            await stop()
            return false
        }
        return true
    }

    static func sayTimeout(characters: Int) -> TimeInterval { 30 + Double(characters) * 0.15 }

    /// Pendant que VoiceAction écoute le « oui » d'Alex, les autres phrases (Ana : un minuteur, un travail fini) attendent
    /// leur tour au lieu de faire refuser le « oui » (audit des parcours du 07/12).
    func hold(seconds: Int) async {
        guard let request = request("/retenir", body: ["secondes": seconds]) else { return }
        _ = try? await transport(request)
    }

    func release() async {
        guard let request = request("/liberer", body: [:]) else { return }
        _ = try? await transport(request)
    }

    /// Coupe la voix tout de suite (« stop », ou l'écoute du « oui » qui commence).
    func stop() async {
        guard port != nil, let request = request("/arreter", body: [:]) else { return }
        _ = try? await transport(request)
    }

    /// Le catalogue des voix du service.
    func voices() async -> [String] {
        guard await ensureRunning(), let request = request("/voix"), let (data, code) = try? await transport(request), code == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return object["voix"] as? [String] ?? []
    }

    /// Change de voix, pour toute l'app.
    @discardableResult
    func setVoice(_ name: String) async -> Bool {
        guard await ensureRunning(), let request = request("/voix", body: ["nom": name]), let (_, code) = try? await transport(request) else { return false }
        if code == 200 { chosenVoice = name; return true }
        return false
    }
}

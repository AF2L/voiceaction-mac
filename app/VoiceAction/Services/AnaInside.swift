//
//  AnaInside.swift
//  VoiceAction
//
//  Ana dans VoiceAction (décision d'Alex du 06/12/2026 : « ana devient voice action … une app qui regroupe tout … pas
//  de système à part »). Le code d'Ana est rangé DANS l'app (`Contents/Resources/Ana`, recopié à l'identique de son
//  projet, empreintes dans `app/Ana/EMPREINTES.txt`) ; VoiceAction le démarre et l'arrête elle-même, sans fenêtre du
//  Terminal, et Ana parle par la voix unique de l'app (`integration/voix_partagee.py`, D38 : une seule voix en mémoire).
//
//  Ana tourne dans une petite app d'aide, « VoiceAction Ana », lancée par les SERVICES DU MAC (jamais en programme
//  enfant : essai du 06/12, un enfant hérite de tous les droits de VoiceAction). Elle a donc ses propres autorisations,
//  demandées une fois par le Mac : le micro (elle écoute « Ana »), et ce que ses outils touchent (Documents, musique).
//  L'app d'aide n'est réécrite que si elle change : le Mac garde ainsi ses autorisations d'un lancement à l'autre.
//

import AppKit
import CryptoKit
import Foundation

@MainActor
final class AnaInside {
    static let shared = AnaInside()
    static let bundleIdentifier = "io.github.af2l.voiceaction.ana"
    static let helperName = "VoiceAction Ana"

    enum StartRefusal: Error, Equatable {
        case notBundled, noPython, noVoice, alreadyRunning, launchFailed, noLauncher, stoppedMeanwhile, noDoor
        case missingTools([String])
        var sentence: String {
            switch self {
            case .noLauncher: "son lanceur manque dans cette version de l'app"
            case .noDoor: "la porte des IA n'a pas pu s'ouvrir (Ana ne pourrait rien faire dans les apps)"
            case .stoppedMeanwhile: "un arrêt a été demandé pendant son démarrage"
            case .missingTools(let names): "il manque \(names.joined(separator: ", ")) (programmes de Homebrew)"
            case .notBundled: "le code d'Ana n'est pas dans cette version de l'app"
            case .noPython: "le Python d'Ana est introuvable"
            case .noVoice: "la voix de l'app ne répond pas (D38 : pas de voix de secours)"
            case .alreadyRunning: "Ana tourne déjà"
            case .launchFailed: "l'app d'aide d'Ana n'a pas démarré"
            }
        }
    }

    /// Le dossier d'Ana dans l'app (Resources/Ana) : son code et `integration/`.
    var anaFolder: URL? = Bundle.main.resourceURL?.appendingPathComponent("Ana", isDirectory: true)
    var python = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/echo-vocal/voix-pocket/bin/python")
    var helperFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("VoiceAction/ana", isDirectory: true)
    var logFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Ana-voix.log")
    /// En attendant que le personnage entre dans l'app : sa page (vidéos, 1,7 Go) est lue dans le projet d'Ana.
    var characterPage = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/ana/ecran-lia")

    // remplaçables dans les tests
    var launcher: (URL, [String]) async -> Bool = { bundle, arguments in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = arguments
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.createsNewApplicationInstance = false
        return (try? await NSWorkspace.shared.openApplication(at: bundle, configuration: configuration)) != nil
    }
    var voiceReady: () async -> Bool = { await VoiceService.shared.ensureRunning() }
    var running: () -> Bool = { AnaCompanion.isRunning() }
    var anaPIDs: () -> [pid_t] = { AnaInside.realAnaPIDs() }
    var signal: (pid_t, Int32) -> Void = { pid, sig in kill(pid, sig) }
    var listenerPIDs: () -> [pid_t] = { AnaInside.listeners(ports: [8191, 8192, 8189]) }
    var now: () -> Date = { Date() }
    var log: (String) -> Void = { _ in }
    /// Ana s'arrête pour de bon (arrêt propre, ou la surveillance abandonne) : le personnage s'en va (branché par l'app).
    var onStopped: () -> Void = {}
    /// Ouvrir la porte des IA (Ana agit par elle) : branché par l'app ; sans porte, Ana ne peut rien faire dans les apps.
    var ensureDoor: () -> Bool = { true }
    /// Le programme principal de l'app d'aide, compilé avec l'app (Lanceurs/ana_lanceur.c, phase « Lanceur d'Ana »).
    var launcherBinary: URL? = Bundle.main.url(forResource: "ana_lanceur", withExtension: nil)
    /// Signer l'app d'aide (signature locale) : le Mac la reconnaît alors comme « VoiceAction Ana », d'un lancement à l'autre.
    var sign: (URL) -> Bool = { bundle in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-s", "-", "--force", bundle.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
    /// Le micro d'Ana, tel que son écran le dit (allumé, coupé ; nil : inconnu), lu par la surveillance.
    private(set) var micro: Bool?
    /// Lire et changer le micro d'Ana par son écran (127.0.0.1:8196, chef/ecran.py) : le bouton Micro de l'ancienne app
    /// du coin, repris dans VoiceAction (relecture du 07/12 : « coupe le micro » ne se rallumait plus qu'en relançant Ana).
    var readMicro: () async -> Bool? = { await AnaMicro.read() }
    var setMicro: (Bool) async -> Bool = { await AnaMicro.set($0) }

    /// « Micro d'Ana » : couper ou rallumer, puis relire.
    @discardableResult
    func switchMicro(_ on: Bool) async -> Bool {
        let ok = await setMicro(on)
        micro = ok ? on : await readMicro()
        log(ok ? "Micro d'Ana \(on ? "rallumé" : "coupé")." : "Micro d'Ana : pas changé (Ana ne répond pas).")
        return ok
    }
    /// Ses programmes (écoute, cerveau, son) : installés par Homebrew. Lancée par les services du Mac, l'app d'aide n'a PAS
    /// le chemin du Terminal (premier démarrage réel du 07/12 : « No such file or directory: 'whisper-server' »).
    static let toolFolders = ["/opt/homebrew/bin", "/usr/local/bin"]
    static let requiredTools = ["whisper-server", "llama-server", "ffmpeg"]
    var toolExists: (String) -> Bool = { name in
        AnaInside.toolFolders.contains { FileManager.default.isExecutableFile(atPath: $0 + "/" + name) }
    }
    /// La raison du dernier arrêt imprévu, lue dans son journal (dite dans le journal de l'app et dans Santé).
    private(set) var lastCrash: String?

    var helperBundle: URL { helperFolder.appendingPathComponent("\(Self.helperName).app", isDirectory: true) }

    /// L'app contient-elle Ana (son programme et la voix partagée) ?
    var bundled: Bool {
        guard let anaFolder else { return false }
        let fm = FileManager.default
        return fm.fileExists(atPath: anaFolder.appendingPathComponent("chef/lia.py").path)
            && fm.fileExists(atPath: anaFolder.appendingPathComponent("integration/lancer_ana.py").path)
    }

    // MARK: L'app d'aide

    static func infoPlist() -> [String: Any] {
        ["CFBundleIdentifier": bundleIdentifier, "CFBundleName": helperName, "CFBundleDisplayName": helperName,
         "CFBundleExecutable": helperName, "CFBundlePackageType": "APPL", "CFBundleVersion": "1", "LSUIElement": true,
         "NSMicrophoneUsageDescription": "Ana t'écoute quand tu dis « Ana » : c'est VoiceAction.",
         "NSAppleEventsUsageDescription": "Ana commande la musique et les apps que tu lui demandes, pour VoiceAction.",
         "NSDocumentsFolderUsageDescription": "Ana lit tes projets et sa boîte d'envoi quand tu le lui demandes, pour VoiceAction."]
    }

    /// Ce que reçoit le lanceur : le dossier d'Ana de l'app, son Python, son journal, la page de l'écran.
    func launchArguments(ana: URL) -> [String] { [ana.path, python.path, logFile.path, characterPage.path] }

    /// Écrit l'app d'aide (son Info.plist et le lanceur compilé), et la signe, seulement si quelque chose a changé : le
    /// Mac garde ainsi ses autorisations (le micro) d'un lancement à l'autre. Rend vrai quand elle a été réécrite.
    @discardableResult
    func writeHelper(ana: URL) throws -> Bool {
        guard let launcherBinary, let binary = try? Data(contentsOf: launcherBinary) else { throw CocoaError(.fileNoSuchFile) }
        let fm = FileManager.default
        let macos = helperBundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: Self.infoPlist(), format: .xml, options: 0)
        let stamp = helperFolder.appendingPathComponent("empreinte-aide.txt")
        let wanted = SHA256Hex.of(binary + plist)
        let executable = macos.appendingPathComponent(Self.helperName)
        if (try? String(contentsOf: stamp, encoding: .utf8)) == wanted, fm.isExecutableFile(atPath: executable.path) { return false }
        try? fm.removeItem(at: helperBundle)   // jamais un mélange de l'ancienne et de la nouvelle
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helperFolder.path)
        try plist.write(to: helperBundle.appendingPathComponent("Contents/Info.plist"), options: .atomic)
        try binary.write(to: executable, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        guard sign(helperBundle) else { throw CocoaError(.fileWriteUnknown) }
        try wanted.write(to: stamp, atomically: true, encoding: .utf8)
        return true
    }

    // MARK: Démarrer, arrêter

    /// Démarre Ana depuis l'app : la voix d'abord (sans elle, Ana ne parlerait pas), puis l'app d'aide. Une Ana démarrée
    /// ainsi est SURVEILLÉE : si elle s'arrête sans qu'on le demande, VoiceAction la relance (voir `supervise`).
    func start() async -> StartRefusal? {
        guard !running() else { return refuse(.alreadyRunning) }
        let launchNumber = generation
        if let refusal = await launch(launchNumber) { return refusal }
        wanted = true
        restarts = []
        lastCrash = nil
        log("Ana : démarrée par VoiceAction, depuis sa copie dans l'app, avec la voix de l'app.")
        return nil
    }

    /// Lance l'app d'aide. `launchNumber` : le numéro d'arrêt au moment de la demande ; un « Arrêter Ana » pendant
    /// l'attente de la voix (jusqu'à 20 s) l'emporte : rien n'est lancé (relecture du 07/12).
    private func launch(_ launchNumber: Int) async -> StartRefusal? {
        guard bundled, let anaFolder else { return refuse(.notBundled) }
        guard launcherBinary.map({ FileManager.default.isExecutableFile(atPath: $0.path) }) == true else { return refuse(.noLauncher) }
        guard FileManager.default.isExecutableFile(atPath: python.path) else { return refuse(.noPython) }
        let missing = Self.requiredTools.filter { !toolExists($0) }
        guard missing.isEmpty else { return refuse(.missingTools(missing)) }
        guard await voiceReady() else { return refuse(.noVoice) }
        guard generation == launchNumber else { return refuse(.stoppedMeanwhile) }
        guard ensureDoor() else { return refuse(.noDoor) }   // audit des parcours du 07/12 : Ana démarrée, porte fermée
        do { try writeHelper(ana: anaFolder) } catch { return refuse(.launchFailed) }
        guard await launcher(helperBundle, launchArguments(ana: anaFolder)) else { return refuse(.launchFailed) }
        lastStart = now()
        return nil
    }

    /// Change à chaque arrêt demandé : un démarrage en attente ne passe pas après lui.
    private var generation = 0
    /// Ana vient d'être lancée et se prépare encore (écoute, cerveau, voix : une vingtaine de secondes).
    var starting: Bool { wanted && now().timeIntervalSince(lastStart) < Self.startGrace }

    // MARK: Surveillance (étape 3a du plan : « reprise seule, 0 orphelin »)

    /// Vrai quand VoiceAction a démarré Ana et que personne n'a demandé son arrêt : elle doit tourner.
    private(set) var wanted = false
    private var restarts: [Date] = []
    private var lastStart = Date.distantPast
    private var monitor: Task<Void, Never>?
    static let restartLimit = 3
    static let restartWindow: TimeInterval = 600
    /// Ana met une vingtaine de secondes à apparaître (écoute, cerveau, voix) : pas de verdict avant.
    static let startGrace: TimeInterval = 45

    enum Watch: Equatable { case fine, notWanted, starting, restarted, gaveUp, stoppedCleanly, restartFailed(StartRefusal) }

    /// Un tour de surveillance. Ana voulue mais absente : son écoute et son cerveau restés seuls sont rangés, puis elle est
    /// relancée, au plus 3 fois en 10 minutes ; au-delà, VoiceAction cesse et le dit (une Ana qui plante en boucle ne
    /// doit pas tourner en rond). Un arrêt demandé (bouton, quitter l'app) n'est jamais suivi d'une relance.
    func supervise() async -> Watch {
        guard wanted else { micro = nil; return .notWanted }
        if now().timeIntervalSince(lastStart) < Self.startGrace { return .starting }
        guard !running() else {
            micro = await readMicro()
            return .fine
        }
        micro = nil
        let journal = (try? String(contentsOf: logFile, encoding: .utf8)) ?? ""
        // arrêtée proprement (le téléphone, « Arrêter Ana » de son ancien menu) : c'est voulu, pas de relance (relecture du 07/12)
        if Self.cleanStop(fromLog: journal) {
            wanted = false
            log("Ana s'est arrêtée proprement (un arrêt a été demandé) : pas de relance.")
            onStopped()
            return .stoppedCleanly
        }
        lastCrash = Self.crashReason(fromLog: journal) ?? lastCrash
        restarts = restarts.filter { now().timeIntervalSince($0) < Self.restartWindow }
        guard restarts.count < Self.restartLimit else {
            wanted = false
            log("Ana : elle s'est arrêtée \(Self.restartLimit) fois en 10 minutes\(lastCrash.map { " (\($0))" } ?? "") ; je ne la relance plus. Son journal : ~/Library/Logs/Ana-voix.log ; puis « Démarrer Ana ».")
            onStopped()
            return .gaveUp
        }
        for pid in listenerPIDs() { signal(pid, SIGTERM) }   // son écoute et son cerveau orphelins
        restarts.append(now())
        log("Ana s'est arrêtée sans qu'on le demande\(lastCrash.map { " (\($0))" } ?? "") : je la relance (\(restarts.count)/\(Self.restartLimit)).")
        if let refusal = await launch(generation) { return .restartFailed(refusal) }
        return .restarted
    }

    /// Les lignes du DERNIER lancement, dans le journal d'Ana.
    nonisolated static func lastRun(_ text: String) -> [String] {
        let run = text.components(separatedBy: "lancée par VoiceAction").last ?? text
        return run.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// « Assistant arrêté. » n'est écrit par Ana qu'après un arrêt demandé (lia.py, fin de main), jamais après une panne.
    nonisolated static func cleanStop(fromLog text: String) -> Bool { lastRun(text).last == "Assistant arrêté." }

    /// La raison du dernier arrêt : l'erreur Python s'il y en a une (« FileNotFoundError: … 'whisper-server' »), sinon
    /// la dernière phrase écrite (ses arrêts au démarrage sont des phrases : « Le port 8192 est déjà pris… »).
    nonisolated static func crashReason(fromLog text: String) -> String? {
        let lines = Array(lastRun(text).dropFirst())   // la première ligne est la date du lancement
        let error = lines.last { $0.range(of: #"^[A-Za-z_.]*(Error|Exception|Interrupt)\b.*"#, options: .regularExpression) != nil }
        let skipped: Set<String> = ["Démarrage de l'écoute, du cerveau et de la voix…", "Assistant arrêté."]
        let reason = error ?? lines.last { !skipped.contains($0) && !$0.hasPrefix("File \"") && !$0.hasPrefix("Traceback") }
        return reason.map { String($0.prefix(160)) }
    }

    /// La surveillance tourne toute la vie de l'app (un tour toutes les 5 s ; rien n'est lu tant qu'Ana n'est pas voulue).
    func startMonitoring() {
        guard monitor == nil else { return }
        monitor = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                _ = await self?.supervise()
            }
        }
    }

    private func refuse(_ why: StartRefusal) -> StartRefusal {
        log("Ana : pas démarrée, \(why.sentence).")
        if why != .alreadyRunning { lastCrash = why.sentence }   // dit aussi dans Santé, pas seulement dans le journal
        return why
    }

    /// Arrête Ana (celle de l'app, ou une ancienne lancée depuis son projet) : comme son propre « Arrêter Ana », SIGTERM
    /// d'abord (elle range son écoute, son cerveau et sa voix), puis arrêt forcé de ce qui reste après 10 s.
    @discardableResult
    func stop(grace: Duration = .seconds(10)) async -> Bool {
        wanted = false   // un arrêt demandé n'est jamais suivi d'une relance
        generation += 1
        micro = nil
        let pids = anaPIDs()
        for pid in pids { signal(pid, SIGTERM) }
        var waited = Duration.zero
        while !anaPIDs().isEmpty, waited < grace {
            try? await Task.sleep(for: .milliseconds(250)); waited += .milliseconds(250)
        }
        for pid in anaPIDs() { signal(pid, SIGKILL) }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier) { app.forceTerminate() }
        for pid in Self.listeners(ports: [8191, 8192, 8189]) { signal(pid, SIGTERM) }   // son écoute et son cerveau (comme ana-fond.sh)
        log(pids.isEmpty ? "Ana : elle n'était pas lancée." : "Ana : arrêtée par VoiceAction.")
        return !pids.isEmpty
    }

    /// À la fermeture de VoiceAction : le signal d'arrêt tout de suite, sans attendre (elle range elle-même son écoute et
    /// son cerveau, comme avec son « Arrêter Ana »).
    func stopNow() {
        wanted = false
        generation += 1
        monitor?.cancel()
        for pid in anaPIDs() { signal(pid, SIGTERM) }
    }

    /// Les programmes « vraie Ana » (un Python qui lance chef/lia.py sans --fichier), comme AnaCompanion les reconnaît.
    nonisolated static func realAnaPIDs() -> [pid_t] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Ao", "pid=,command="]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        return text.split(separator: "\n").compactMap { line -> pid_t? in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " "), let pid = pid_t(trimmed[..<space]) else { return nil }
            return AnaCompanion.isAna(commandLine: String(trimmed[space...]).trimmingCharacters(in: .whitespaces)) ? pid : nil
        }
    }

    nonisolated static func listeners(ports: [Int]) -> [pid_t] {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-nP", "-t", "-sTCP:LISTEN"] + ports.map { "-iTCP:\($0)" }
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        return text.split(separator: "\n").compactMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
    }
}

/// Le micro d'Ana, par son écran (chef/ecran.py : GET /micro → {"actif": …} ; POST /micro avec l'en-tête X-Ana-Micro).
enum AnaMicro {
    static let address = URL(string: "http://127.0.0.1:8196/micro")!

    static func read() async -> Bool? {
        var request = URLRequest(url: address, timeoutInterval: 1.5)
        request.httpMethod = "GET"
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["actif"] as? Bool
    }

    static func set(_ on: Bool) async -> Bool {
        var request = URLRequest(url: address, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue("1", forHTTPHeaderField: "X-Ana-Micro")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["actif": on])
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}

/// L'empreinte d'un contenu, en hexadécimal.
enum SHA256Hex {
    static func of(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}

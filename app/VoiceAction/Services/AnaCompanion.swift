//
//  AnaCompanion.swift
//  VoiceAction
//
//  Démarrer et arrêter Ana depuis l'app (demande d'Alex, 02/12/2026), tant qu'Ana vit dans un projet à part.
//  Règle « pas de recul » : l'app fait exactement ce que fait le « Bouton Ana » posé sur le bureau.
//  - Démarrer ouvre le même fichier « Lancer Ana.command » (Ana tourne dans une fenêtre du Terminal, qui a
//    l'autorisation du micro) ;
//  - Arrêter lance le même « Arrêter Ana.command », sans fenêtre, puis ferme le personnage ;
//  - « Ana tourne » se lit de la même façon : un Python qui lance chef/lia.py, sans « --fichier » (un essai).
//  Les deux fichiers sont cherchés sur le Bureau (comme le faisait le Bouton), puis dans le dossier d'Ana
//  ~/.local/share/echo-vocal/commandes (leur place depuis le 03/12/2026), puis dans l'ancien Bouton Ana.
//  Aucun chemin du Mac d'Alex n'est écrit ici : tout se retrouve par l'identifiant des deux petites apps.
//

import AppKit

enum AnaCompanion {
    static let buttonBundle = "io.github.af2l.ana.bouton"
    /// Le personnage sur le bureau (« Ana dans le coin »).
    static let characterBundle = "io.github.af2l.lia-coin"
    static let characterExecutable = "LiaCoin"
    /// Temps laissé à Ana pour apparaître après « Démarrer » (comme le Bouton Ana).
    static let startGrace: TimeInterval = 25

    enum State: Equatable { case notInstalled, stopped, starting, running }

    // MARK: Ce qui se décide sans toucher au Mac (testé)

    /// « La vraie Ana : un Python qui lance chef/lia.py sans --fichier » (règle du Bouton Ana).
    static func isAna(commandLine: String) -> Bool {
        let words = commandLine.split(separator: " ")
        guard let first = words.first, first.lowercased().contains("python") else { return false }
        return words.contains { $0.hasSuffix("chef/lia.py") } && !words.contains("--fichier")
    }

    static func state(scriptsFound: Bool, running: Bool, startingUntil: Date, now: Date = Date()) -> State {
        if running { return .running }
        guard scriptsFound else { return .notInstalled }
        return now < startingUntil ? .starting : .stopped
    }

    /// L'icône du Bureau si elle existe, sinon le fichier du dossier d'Ana, sinon la copie de l'ancien Bouton.
    static func script(_ name: String, desktop: URL, commands: URL?, buttonApp: URL?, isExecutable: (String) -> Bool) -> URL? {
        let onDesktop = desktop.appendingPathComponent("\(name).command")
        if isExecutable(onDesktop.path) { return onDesktop }
        if let inCommands = commands?.appendingPathComponent("\(name).command"), isExecutable(inCommands.path) { return inCommands }
        guard let inButton = buttonApp?.appendingPathComponent("Contents/Resources/\(name).command"),
              isExecutable(inButton.path) else { return nil }
        return inButton
    }

    static func sentence(_ state: State) -> String {
        switch state {
        case .notInstalled: "Ana n'est pas installée sur ce Mac"
        case .stopped: "Ana est arrêtée"
        case .starting: "Ana démarre…"
        case .running: "Ana est en marche"
        }
    }

    /// Le texte du bouton (fenêtre et barre du haut) ; nil : rien à proposer.
    static func buttonTitle(_ state: State) -> String? {
        switch state {
        case .notInstalled: nil
        case .stopped: "Démarrer Ana"
        case .starting: "Ana démarre…"
        case .running: "Arrêter Ana"
        }
    }

    // MARK: Ce qui regarde ou touche le Mac

    static func script(_ name: String) -> URL? {
        script(name,
               desktop: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true),
               commands: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/echo-vocal/commandes", isDirectory: true),
               buttonApp: NSWorkspace.shared.urlForApplication(withBundleIdentifier: buttonBundle),
               isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    /// Lit la liste des programmes lancés. Sans effet sur eux ; peut tourner hors du fil principal.
    static func isRunning() -> Bool {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Ao", "command"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        return text.split(separator: "\n").contains { isAna(commandLine: String($0)) }
    }

    @MainActor private(set) static var startingUntil = Date.distantPast

    @MainActor static func currentState(running: Bool) -> State {
        state(scriptsFound: AnaInside.shared.bundled || (script("Lancer Ana") != nil && script("Arrêter Ana") != nil),
              running: running, startingUntil: startingUntil)
    }

    /// Fusion du 06/12 : Ana est DANS l'app ; VoiceAction la démarre depuis sa copie, sans fenêtre du Terminal, avec la
    /// voix de l'app. Les anciens fichiers « Lancer Ana » ne servent plus qu'à une version de l'app sans Ana dedans.
    @MainActor @discardableResult static func start() -> Bool {
        if AnaInside.shared.bundled {
            startingUntil = Date().addingTimeInterval(startGrace)
            Task { @MainActor in
                if await AnaInside.shared.start() == nil { startCharacter() } else { startingUntil = .distantPast }
            }
            return true
        }
        guard let url = script("Lancer Ana"), NSWorkspace.shared.open(url) else { return false }
        startingUntil = Date().addingTimeInterval(startGrace)
        return true
    }

    /// Arrête Ana (celle de l'app, ou une ancienne lancée depuis son projet), puis ferme le personnage.
    @MainActor @discardableResult static func stop() -> Bool {
        if AnaInside.shared.bundled {
            startingUntil = .distantPast
            Task { @MainActor in _ = await AnaInside.shared.stop() }
            if CharacterPanel.shared.available { CharacterPanel.shared.close(); CharacterPanel.shared.quitOldApp() } else { hideCharacter() }
            return true
        }
        guard let url = script("Arrêter Ana") else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        startingUntil = .distantPast
        hideCharacter()
        return true
    }

    // MARK: Le personnage

    // 07/12 : le personnage est DANS l'app (CharacterPanel) ; l'ancienne app « Ana dans le coin » ne sert plus qu'à une
    // version sans le personnage dedans.
    @MainActor static var characterShown: Bool {
        if CharacterPanel.shared.available { return CharacterPanel.shared.isShown }
        return NSWorkspace.shared.runningApplications.contains { $0.executableURL?.lastPathComponent == characterExecutable }
    }

    @MainActor static var characterAvailable: Bool {
        CharacterPanel.shared.available || NSWorkspace.shared.urlForApplication(withBundleIdentifier: characterBundle) != nil
    }

    /// Avec Ana qui démarre : le personnage vient, sauf si Alex l'a caché (comme l'ancienne app le faisait).
    @MainActor static func startCharacter() {
        if CharacterPanel.shared.available { CharacterPanel.shared.start() } else { showCharacter() }
    }

    /// « Afficher le personnage » : il vient, et c'est retenu.
    @MainActor static func showCharacter() {
        if CharacterPanel.shared.available { CharacterPanel.shared.show(); return }
        guard !characterShown, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: characterBundle) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    /// « Cacher le personnage » : il s'en va, et c'est retenu.
    @MainActor static func hideCharacter() {
        if CharacterPanel.shared.available { CharacterPanel.shared.hide(); CharacterPanel.shared.quitOldApp(); return }
        for app in NSWorkspace.shared.runningApplications where app.executableURL?.lastPathComponent == characterExecutable {
            app.terminate()
        }
    }
}

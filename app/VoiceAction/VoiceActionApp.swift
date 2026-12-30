//
//  VoiceActionApp.swift
//  VoiceAction
//
//  Point d'entrée 100 % AppKit — AUCUN SwiftUI dans les surfaces cliquables.
//
//  Règle project (19/09/2026, crash .ips 10:47) : le dispatch des gestes
//  SwiftUI (_ButtonGesture → MainActor.assumeIsolated → swift_getObjectType)
//  segfault sur macOS 26 (SerialExecutorRef corrompu — cf. CodexBar #2250,
//  cmux #9038). Toute l'UI est donc NSStatusItem/NSPanel/NSButton AppKit.
//  Les stores restent @Observable (Observation) — l'interfaçage AppKit se
//  fait via withObservationTracking, pattern documenté par Apple.
//
//  Structures fenêtres :
//    - NSStatusItem 🎙️ : clic gauche = Open Mic, clic droit = menu
//    - HUDPanel (NSPanel non-key) : petit panneau de suivi, place réglable (HUDPlacement)
//    - Fenêtre unique (NSWindow) : consignes et réglages ; l'ancien panneau de contrôle séparé a été retiré le 02/12
//

import AppKit
import Observation

// MARK: - Panneaux

/// Panneau HUD : ne devient JAMAIS key (pur affichage d'avancement).
final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

/// Fenêtre de contrôle : devient key (champ de texte + permissions).
final class ControlPanelWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

// MARK: - Entrée principale

@main
final class VoiceActionMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        // NSApplication.delegate est faible : garder le délégué vivant pendant
        // toute la boucle, y compris dans une compilation optimisée.
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

// MARK: - Delegate

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    private let engine = ActionEngineStore()
    private var statusItem: NSStatusItem?
    /// 28/11 (Lia) : arrêtée par un signal, l'app laissait bridge.sock en place (« Connection refused »).
    /// SIGTERM, SIGINT, SIGHUP passent par la fermeture normale, qui retire la connexion.
    private var stopSignals: [DispatchSourceSignal] = []
    private var hudPanel: HUDPanel?
    private var hudController: HUDViewController?
    private var settingsWindow: ControlPanelWindow?
    private var settingsController: SettingsWindowController?
    /// La garde des gestes protégés (D30) : interrupteurs du trousseau, petite fenêtre d'accord, empreinte.
    /// Pendant l'essai à l'écran : un rangement à part et une empreinte remplacée, jamais les vrais.
    private lazy var protectedGate: AppProtectedGate = {
        let log: (String) -> Void = { [weak self] line in self?.engine.appendLog(line) }
        if CommandLine.arguments.contains("--reglages-essai") {
            let trial = ProtectedSwitchStore(service: ProtectedSwitchStore.defaultService + ".essai")
            trial.erase()
            return AppProtectedGate(switches: trial, presence: FixedPresence(answer: true), log: log)
        }
        return AppProtectedGate(log: log)
    }()
    private var observationArmed = false

    // MARK: Cycle de vie

    func applicationDidFinishLaunching(_ notification: Notification) {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            stopSignals.append(source)
        }
        engine.protectedGate = protectedGate
        // D33 : une proposition d'Ana ne garde aucun nom de la liste des contacts (lecture seule, jamais d'écriture)
        engine.mentionsContact = { text in (try? AllowedContactsStore().load().mentioned(in: text)) ?? false }
        engine.installPushToTalk()
        engine.permissions.startMonitoring()
        setupStatusItem()
        setupHUD()
        armObservation()
        Task { await engine.refreshServerHealth() }
        logPermissions("au démarrage")
        // règles uniques : la copie pour Ana (garde-fous.json), réécrite à chaque lancement
        if !RunContext.underTests { try? GuardRules.export(voiceFamilies: engine.protectedGate.voiceFamilies) }
        // D38 : la seule voix de l'app (Pocket TTS) se prépare dès le lancement, pour que la première phrase n'attende pas
        VoiceService.shared.log = { [weak engine] line in engine?.appendLog(line) }
        AnaInside.shared.log = { [weak engine] line in engine?.appendLog(line) }   // fusion : Ana est dans l'app
        CharacterPanel.shared.log = { [weak engine] line in engine?.appendLog(line) }   // le personnage aussi
        AnaInside.shared.onStopped = { CharacterPanel.shared.close() }   // Ana partie pour de bon : le personnage aussi
        AnaInside.shared.ensureDoor = { [weak engine] in                // Ana agit par la porte : elle s'ouvre avec elle
            guard let engine else { return false }
            if !engine.assistantConnected {
                engine.toggleAssistantConnection()
                if engine.assistantConnected { UserDefaults.standard.set(true, forKey: Self.aiBridgeKey) }
            }
            return engine.assistantConnected
        }
        if !RunContext.underTests { AnaInside.shared.startMonitoring() }   // Ana relancée si elle s'arrête d'elle-même
        // « Démarrer Ana avec VoiceAction » (éteint au départ, allumé par Alex dans l'Accueil)
        if !RunContext.underTests, !CommandLine.arguments.contains("--reglages-essai"),
           StartupSettings.shouldStartAna(bundled: AnaInside.shared.bundled, running: AnaCompanion.isRunning()) {
            engine.appendLog(AnaCompanion.start() ? "Ana : démarrage avec VoiceAction (réglage de l'Accueil)." : "Ana : démarrage avec VoiceAction impossible.")
        }
        if !RunContext.underTests, !CommandLine.arguments.contains("--reglages-essai") {
            Task { @MainActor [engine] in
                if await VoiceService.shared.ensureRunning() { engine.appendLog("🔊 Voix prête : \(VoiceService.shared.chosenVoice) (Pocket TTS).") }
            }
        }
        // D33 : la liste des actions possibles suit les fiches et la mémoire du pilote (jamais pendant les tests
        // ni pendant l'essai à l'écran : ils ne touchent pas aux vrais fichiers)
        if !RunContext.underTests, !CommandLine.arguments.contains("--reglages-essai") {
            Task { @MainActor [engine] in
                try? await Task.sleep(for: .seconds(5))
                let written = ActionListRefresher.refreshAll(isPersonal: engine.mentionsContact)
                engine.appendLog("Liste des actions possibles : \(written) apps et sites mis à jour.")
            }
        }
        // 02/12 : plus de fenêtre posée devant l'écran à chaque lancement ; seulement s'il manque une autorisation
        if !engine.permissions.allGranted { showSettingsWindow() }
        // `open -a VoiceAction --args --request-permissions` : redemande d'un coup les
        // autorisations manquantes (nouvelle installation, copie déplacée). Sans l'option,
        // chaque moteur continue de demander seulement les droits de son action.
        if CommandLine.arguments.contains("--request-permissions") {
            Task { await requestMissingPermissions() }
        }
        // `--reglages` : ouvre directement la fenêtre (essais, raccourcis) ; `--rubrique modules` choisit la rubrique
        if CommandLine.arguments.contains("--reglages") {
            let arguments = CommandLine.arguments
            let wanted = arguments.firstIndex(of: "--rubrique").flatMap { index in
                arguments.indices.contains(index + 1) ? SettingsSection(rawValue: arguments[index + 1]) : nil
            }
            showSettingsWindow(wanted)
        }
        // `--reglages-essai` : la fenêtre s'essaie elle-même à l'écran, écrit son compte rendu, puis l'app se ferme
        if CommandLine.arguments.contains("--reglages-essai") {
            showSettingsWindow()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages-essai", isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                // le petit panneau est montré quelques secondes à sa place réglée, pour la capture d'écran
                if let self, let panel = self.hudPanel {
                    self.hudController?.apply(engine: self.engine)
                    self.positionHUD()
                    panel.orderFront(nil)
                    let numbers = "panneau \(panel.windowNumber)\nfenetre \(self.settingsWindow?.windowNumber ?? 0)\n"
                    try? numbers.write(to: folder.appendingPathComponent("fenetres.txt"), atomically: true, encoding: .utf8)
                    self.settingsController?.show(.commands)
                    try? await Task.sleep(for: .seconds(4))
                    panel.orderOut(nil)
                }
                var lines = await self?.settingsController?.runSelfCheck() ?? ["ÉCHEC fenêtre absente"]
                let height = self?.hudPanel?.frame.height ?? 0
                lines.append((height > 0 && height <= 70 ? "OK    " : "ÉCHEC ") + "petit panneau : une ligne quand tout va bien (hauteur \(Int(height)) points, 150 avant)")
                try? (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("compte-rendu.txt"), atomically: true, encoding: .utf8)
                // une petite fenêtre restée ouverte empêcherait l'app de se fermer (vu le 03/12)
                if let controller = self?.settingsController { controller.presentedViewControllers?.forEach { controller.dismiss($0) } }
                ProtectedSwitchStore(service: ProtectedSwitchStore.defaultService + ".essai").erase()   // les interrupteurs d'essai ne restent pas
                NSApp.terminate(nil)
            }
        }
        // Connexion IA (MCP) : rétablie si elle était active, ou forcée par --assistant
        if UserDefaults.standard.bool(forKey: Self.aiBridgeKey) || CommandLine.arguments.contains("--assistant") {
            engine.toggleAssistantConnection()
            if engine.assistantConnected { UserDefaults.standard.set(true, forKey: Self.aiBridgeKey) }
        }
    }

    private func logPermissions(_ moment: String) {
        engine.permissions.refresh()
        let states = AppPermission.allCases.map { "\($0.title) \(engine.permissions.isGranted($0) ? "✅" : "❌")" }
        engine.appendLog("🔐 Autorisations \(moment) : " + states.joined(separator: " · "))
    }

    private func requestMissingPermissions() async {
        // Micro et parole d'abord : dialogues natifs. Puis les autorisations « Réglages »,
        // espacées pour que les fenêtres système ne se recouvrent pas.
        let order: [AppPermission] = [.microphone, .speechRecognition, .accessibility,
                                      .screenRecording, .listenEvents, .postEvents]
        for permission in order where !engine.permissions.isGranted(permission) {
            engine.appendLog("🔐 Demande : \(permission.title)")
            engine.permissions.request(permission)
            try? await Task.sleep(for: .seconds(2))
        }
        logPermissions("après la demande")
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.disconnectAssistant()
        // fusion du 06/12 : Ana est VoiceAction ; elle s'arrête avec l'app (signal d'arrêt : elle range son écoute et son cerveau)
        if AnaInside.shared.bundled { AnaInside.shared.stopNow() }
        VoiceService.shared.stopHelper()  // la voix s'arrête avec l'app : aucun programme orphelin
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showSettingsWindow() }
        return false
    }

    // MARK: Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "mic.circle.fill",
                                     accessibilityDescription: "VoiceAction")
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        statusItem = item
    }

    /// 09/12, demande d'Alex (« Ana et VoiceAction ne font qu'un ») : tout clic sur l'icône ouvre LE menu de l'app.
    /// Avant, un clic normal ouvrait l'ancienne écoute de VoiceAction (dictée d'Apple, sans le cerveau d'Ana) : une
    /// deuxième oreille. L'oreille de l'app est celle d'Ana ; le « oui » d'un envoi garde sa propre écoute (D31).
    @objc private func statusItemClicked() { showStatusMenu() }

    private func showStatusMenu() {
        let menu = buildStatusMenu()
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    /// Le menu de l'app, dans l'ordre : Ana (état, démarrer/arrêter, micro), le personnage, Réglages, Quitter.
    /// Le reste (consignes écrites, connexion des IA, mode de pilotage) est dans Réglages.
    func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        // Ana et son personnage, comme sur le Bouton Ana du bureau (demande d'Alex, 02/12)
        let anaState = AnaCompanion.currentState(running: AnaCompanion.isRunning())
        let anaHeader = NSMenuItem(title: AnaCompanion.sentence(anaState), action: nil, keyEquivalent: "")
        anaHeader.isEnabled = false
        menu.addItem(anaHeader)
        if let title = AnaCompanion.buttonTitle(anaState) {
            let anaItem = NSMenuItem(title: title, action: anaState == .starting ? nil : #selector(menuToggleAna), keyEquivalent: "")
            anaItem.target = self
            menu.addItem(anaItem)
        }
        // le bouton Micro de l'ancienne app du coin : couper ou rallumer le micro d'Ana (seulement quand elle tourne)
        if anaState == .running, let micro = AnaInside.shared.micro {
            let microItem = NSMenuItem(title: micro ? "Couper le micro d'Ana" : "Rallumer le micro d'Ana",
                                       action: #selector(menuToggleAnaMicro), keyEquivalent: "")
            microItem.target = self
            menu.addItem(microItem)
        }
        if AnaCompanion.characterShown || AnaCompanion.characterAvailable {
            let characterItem = NSMenuItem(title: AnaCompanion.characterShown ? "Cacher le personnage" : "Afficher le personnage",
                                           action: #selector(menuToggleCharacter), keyEquivalent: "")
            characterItem.target = self
            menu.addItem(characterItem)
            // les réglages de l'ancienne app « Ana dans le coin », repris ici : taille, coin, écran
            if CharacterPanel.shared.available {
                let panel = CharacterPanel.shared
                let sub = NSMenu()
                if panel.bustAvailable {   // le corps : en entier ou en buste (09/12)
                    for (i, body) in CharacterSettings.Body.allCases.enumerated() {
                        let item = NSMenuItem(title: "Corps : \(body.rawValue)", action: #selector(menuCharacterBody(_:)), keyEquivalent: "")
                        item.target = self; item.tag = i; item.state = panel.body == body ? .on : .off
                        sub.addItem(item)
                    }
                    sub.addItem(.separator())
                }
                for (i, size) in CharacterSettings.sizes.enumerated() {
                    let item = NSMenuItem(title: "Taille : \(size.name)", action: #selector(menuCharacterSize(_:)), keyEquivalent: "")
                    item.target = self; item.tag = i; item.state = panel.sizeIndex == i ? .on : .off
                    sub.addItem(item)
                }
                sub.addItem(.separator())
                for (i, corner) in CharacterSettings.Corner.allCases.enumerated() {
                    let item = NSMenuItem(title: corner.rawValue, action: #selector(menuCharacterCorner(_:)), keyEquivalent: "")
                    item.target = self; item.tag = i; item.state = panel.saved == nil && panel.corner == corner ? .on : .off
                    sub.addItem(item)
                }
                if NSScreen.screens.count > 1 {
                    sub.addItem(.separator())
                    for (i, screen) in NSScreen.screens.enumerated() {
                        let item = NSMenuItem(title: "Écran : \(screen.localizedName)", action: #selector(menuCharacterScreen(_:)), keyEquivalent: "")
                        item.target = self; item.tag = i; item.state = panel.screenName == screen.localizedName ? .on : .off
                        sub.addItem(item)
                    }
                }
                let place = NSMenuItem(title: "Place du personnage", action: nil, keyEquivalent: "")
                place.submenu = sub
                menu.addItem(place)
            }
        }
        menu.addItem(.separator())
        // 02/12 : une seule fenêtre pour tous les réglages (consignes écrites, connexion des IA, pilotage compris)
        let settingsItem = NSMenuItem(title: "Réglages…", action: #selector(menuShowSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quitter VoiceAction",
                                  action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        return menu
    }

    @objc private func menuOpenMic() { Task { await engine.openMicButtonPressed() } }
    @objc private func menuToggleAna() {
        switch AnaCompanion.currentState(running: AnaCompanion.isRunning()) {
        case .stopped:
            engine.appendLog(AnaCompanion.start() ? "Ana : démarrage demandé depuis la barre du haut."
                                                  : "Ana : impossible d'ouvrir « Lancer Ana ».")
        case .running:
            engine.appendLog(AnaCompanion.stop() ? "Ana : arrêt demandé depuis la barre du haut."
                                                 : "Ana : impossible de lancer « Arrêter Ana ».")
        case .starting, .notInstalled: break
        }
        settingsController?.checkNeighbours()
    }
    @objc private func menuToggleAnaMicro() {
        guard let micro = AnaInside.shared.micro else { return }
        Task { @MainActor in _ = await AnaInside.shared.switchMicro(!micro) }
    }
    @objc private func menuCharacterSize(_ sender: NSMenuItem) { CharacterPanel.shared.choose(size: sender.tag) }
    @objc private func menuCharacterBody(_ sender: NSMenuItem) { CharacterPanel.shared.choose(body: CharacterSettings.Body.allCases[sender.tag]) }
    @objc private func menuCharacterCorner(_ sender: NSMenuItem) { CharacterPanel.shared.choose(corner: CharacterSettings.Corner.allCases[sender.tag]) }
    @objc private func menuCharacterScreen(_ sender: NSMenuItem) {
        guard sender.tag < NSScreen.screens.count else { return }
        CharacterPanel.shared.choose(screen: NSScreen.screens[sender.tag].localizedName)
    }
    @objc private func menuToggleCharacter() {
        if AnaCompanion.characterShown { AnaCompanion.hideCharacter() } else { AnaCompanion.showCharacter() }
    }
    @objc private func menuShowPanel() { showSettingsWindow(.commands) }
    @objc private func menuShowSettings() { showSettingsWindow() }
    @objc private func menuToggleAI() {
        engine.toggleAssistantConnection()
        // choix mémorisé : rétabli au prochain lancement
        UserDefaults.standard.set(engine.assistantConnected, forKey: Self.aiBridgeKey)
    }
    static let aiBridgeKey = "assistantBridgeEnabled"
    @objc private func menuPilotMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = PilotMode(rawValue: raw) else { return }
        PilotMode.current = mode
        // le mode « avec IA » a besoin de la connexion MCP
        if mode == .assistant && !engine.assistantConnected {
            engine.toggleAssistantConnection()
            UserDefaults.standard.set(engine.assistantConnected, forKey: Self.aiBridgeKey)
        }
    }
    @objc private func menuVoiceLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        // pris en compte à la prochaine ouverture du micro
        UserDefaults.standard.set(code, forKey: VoiceInputService.recognitionLocaleKey)
    }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: HUD

    private func setupHUD() {
        let controller = HUDViewController()
        let panel = HUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: HUDViewController.width, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = controller
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hudPanel = panel
        hudController = controller
    }

    private func positionHUD() {
        guard let panel = hudPanel, let controller = hudController else { return }
        // hauteur selon le contenu : une ligne quand tout va bien
        controller.view.layoutSubtreeIfNeeded()
        let size = NSSize(width: HUDViewController.width, height: max(40, controller.view.fittingSize.height))
        let anchor = statusItem?.button.flatMap { button in button.window?.convertToScreen(button.bounds) }
        let screen = (statusItem?.button?.window?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = HUDPlacement.current.origin(panel: size, anchor: anchor, screen: screen)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    // MARK: Fenêtre unique (créée à la première ouverture)

    static let windowFrameName = "VoiceActionFenetre"

    private func showSettingsWindow(_ section: SettingsSection? = nil) {
        if settingsWindow == nil {
            let controller: SettingsWindowController
            if CommandLine.arguments.contains("--reglages-essai") {
                // l'essai à l'écran ne touche jamais la vraie liste des contacts : il travaille sur un fichier d'essai
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages-essai", isDirectory: true)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let trial = folder.appendingPathComponent("contacts-essai.txt")
                try? FileManager.default.removeItem(at: trial)
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(ContactDetailsStore.fileName))
                // ni les vraies listes d'actions (D33) : un dossier d'essai aussi
                controller = SettingsWindowController(engine: engine, contacts: AllowedContactsStore(url: trial), protectedGate: protectedGate,
                                                      actions: ActionListStore(folder: folder.appendingPathComponent("actions", isDirectory: true)))
            } else {
                controller = SettingsWindowController(engine: engine, protectedGate: protectedGate)
            }
            let window = ControlPanelWindow(
                contentRect: NSRect(x: 0, y: 0, width: 800, height: 580),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "VoiceAction"
            // la barre latérale monte jusqu'en haut ; les trois boutons de la fenêtre restent à leur place
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.contentViewController = controller
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 800, height: 580))
            // la fenêtre retient sa taille et sa place d'un lancement à l'autre
            if !window.setFrameUsingName(Self.windowFrameName) { window.center() }
            window.setFrameAutosaveName(Self.windowFrameName)
            settingsWindow = window
            settingsController = controller
        }
        if CommandLine.arguments.contains("--reglages-essai") {
            // l'essai ne prend ni le premier plan ni le clavier : sa fenêtre s'ouvre derrière les autres
            // (le 03/12 à 12 h 18, elle était passée devant Alex et avait reçu ses gestes, ce qui a faussé une vérification)
            settingsWindow?.orderBack(nil)
        } else {
            settingsWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        if let section { settingsController?.show(section) }
        settingsController?.apply(engine: engine)
    }

    // MARK: Observation engine → UI AppKit

    private func armObservation() {
        withObservationTracking { [weak self] in
            guard let self else { return }
            self.applyState()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.armObservation()
            }
        }
    }

    private func applyState() {
        let engine = self.engine

        // 1. Icône menu-bar
        if let button = statusItem?.button {
            let listening = engine.voice.phase == .listening
            let busy = engine.phase.isBusy
            let ok = engine.permissions.allGranted
            if listening {
                button.contentTintColor = .systemRed
            } else if busy {
                button.contentTintColor = .systemOrange
            } else if ok {
                button.contentTintColor = nil
            } else {
                button.contentTintColor = .systemYellow
            }
        }

        // 2. HUD visible seulement pendant une activité
        let active = engine.phase.isBusy
            || engine.phase.isAwaitingConfirmationPhase
            || engine.voice.phase != .idle
        if HUDPlacement.current.shows(active: active, awaitingConfirmation: engine.phase.isAwaitingConfirmationPhase) {
            hudPanel?.ignoresMouseEvents = !engine.phase.isAwaitingConfirmationPhase
            hudController?.apply(engine: engine)
            positionHUD()
            hudPanel?.orderFront(nil)
        } else {
            hudPanel?.orderOut(nil)
        }

        // 3. Fenêtre de contrôle
        settingsController?.apply(engine: engine)
    }
}

//
//  SettingsCommandsSection.swift
//  VoiceAction
//
//  Rubrique « Consignes » de la fenêtre unique (demande d'Alex, 02/12/2026 : plus de fenêtre
//  séparée). Elle reprend tout ce que portait l'ancien panneau de contrôle : consigne écrite,
//  micro, arrêt, reprise, validation, dossier, vision dans le cloud, essais. Les autorisations
//  sont dans Accueil, le mode auto dans Bras, la mémoire dans Mémoire, le journal dans Journal.
//  100 % AppKit (SwiftUI interdit ici, bug dispatch gestes macOS 26).
//

import AppKit

/// Un essai intégré : ce que disait l'ancien bouton, et ce qu'il lance.
private enum BuiltInTrial: String, CaseIterable {
    case humanTests, audioDemo, voice, applications, longMission, forms, mail, learningBench, exploration

    var title: String {
        switch self {
        case .humanTests: "Préparer mes tests vocaux"
        case .audioDemo: "Démo vocale (audio de test)"
        case .voice: "Vérifier le parcours vocal"
        case .applications: "Vérifier les applications"
        case .longMission: "Vérifier une mission longue"
        case .forms: "Vérifier formulaires et documents"
        case .mail: "Vérifier le pilote de messagerie"
        case .learningBench: "Banc d'apprentissage (vraies apps)"
        case .exploration: "Exploration des sites les plus visités"
        }
    }

    var hint: String {
        switch self {
        case .humanTests: "Ouvre ton guide et garde les pages locales disponibles pendant que tu testes au micro"
        case .audioDemo: "Transcrit un audio de test sur ce Mac puis ouvre le document demandé ; aucun accès au micro"
        case .voice: "Consignes audio dans Finder, TextEdit et les sept applications, sans enregistrer le micro"
        case .applications: "Navigateurs sur une page locale et recherches des messageries, sans envoyer de message"
        case .longMission: "Une seule consigne de 64 étapes dans sept applications, avec trois reprises"
        case .forms: "11 étapes dans chaque navigateur, puis TextEdit vers Yukkai ; documents de démonstration"
        case .mail: "Réception, réponse, dictée, correction, relecture ; messagerie d'essai, aucun envoi réel"
        case .learningBench: "Wikipédia, puis envois réels vers tes comptes d'essai (Envois) ; rapport à la fin. Prend l'écran quelques minutes"
        case .exploration: "16 sites découverts seuls, sans compte ni envoi, cookies refusés ; rapport à la fin. Prend l'écran 15 à 20 minutes"
        }
    }
}

extension SettingsWindowController: NSTextFieldDelegate {

    // MARK: Construction

    func buildCommands() {
        let status = NSTextField(wrappingLabelWithString: "")
        status.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let voice = NSTextField(wrappingLabelWithString: "")
        voice.font = NSFont.systemFont(ofSize: 11)
        voice.textColor = .secondaryLabelColor

        let field = NSTextField(string: engine.instruction)
        field.placeholderString = "Écris ta consigne, par exemple : ouvre Chrome sur example.com"
        field.identifier = NSUserInterfaceItemIdentifier("consigne")
        field.delegate = self
        field.target = self
        field.action = #selector(submitTapped)   // touche Entrée

        // 09/12 : plus de bouton « Ouvrir le micro » (l'ancienne écoute) : l'oreille de l'app est celle d'Ana
        let run = button("Exécuter", #selector(submitTapped))
        let stop = button("Arrêter l'action", #selector(stopTapped))
        stop.keyEquivalent = "\u{1b}"
        let mute = button("Couper le micro", #selector(muteTapped))
        let resume = button("Reprendre la mission", #selector(resumeTapped))
        let validate = button("Valider le résultat", #selector(validateTapped))
        for item in [run, stop] { item.controlSize = .regular }
        let line = NSStackView(views: [run, stop, mute, resume, validate])
        line.orientation = .horizontal
        line.spacing = 8
        let block = NSStackView(views: [status, voice, field, line])
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 8
        block.setContentHuggingPriority(.defaultLow, for: .horizontal)
        group()
        addToCard(block)
        for wide in [status, voice, field] { wide.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true }

        refreshers.append { [weak self] in
            guard let self else { return }
            let engine = self.engine
            if field.currentEditor() == nil, field.stringValue != engine.instruction { field.stringValue = engine.instruction }
            mute.isHidden = !engine.handsFreeEnabled
            resume.isHidden = !engine.canResumeDesktop
            validate.isHidden = !engine.desktopReviewPending && !engine.canValidateDesktopStep
            validate.title = engine.canValidateDesktopStep ? "Valider cette étape et continuer" : "Valider le résultat"
            self.setHint(voice, Self.voiceLine(engine))
            let text = Self.statusLine(engine)
            if status.stringValue != text { status.stringValue = text }
        }

        // Petit panneau flottant : le seul morceau qui reste hors de la fenêtre, pour suivre un geste
        // et dire stop sans quitter l'app pilotée.
        group("Suivi et documents")
        let placement = NSPopUpButton()
        for item in HUDPlacement.allCases {
            placement.addItem(withTitle: item.title)
            placement.lastItem?.representedObject = item.rawValue
        }
        placement.identifier = NSUserInterfaceItemIdentifier("petit-panneau")
        placement.target = self
        placement.action = #selector(placementChanged(_:))
        row("Petit panneau de suivi", hint: "Il apparaît pendant un geste, sans prendre la main ; les validations passent toujours par lui",
            accessory: placement)
        refreshers.append {
            let current = HUDPlacement.current.rawValue
            if let index = placement.itemArray.firstIndex(where: { $0.representedObject as? String == current }),
               placement.indexOfSelectedItem != index { placement.selectItem(at: index) }
        }

        let choose = button("Choisir…", #selector(folderTapped))
        let folder = row("Dossier de documents", hint: " ", accessory: choose)
        refreshers.append { [weak self] in
            guard let self else { return }
            self.setHint(folder, self.engine.documentFolder.label)
            choose.isEnabled = !self.engine.phase.isBusy
        }

        // 11/12 (première passe sur les réglages, demande d'Alex : « la section consigne est très compliquée ») : la vision
        // dans le cloud est rangée dans Cerveau, les essais intégrés dans Avancé ; rien n'a disparu
    }

    /// La vision par une IA dans le cloud (rangée dans Cerveau depuis le 11/12).
    func buildCloudVision() {
        group("Vision dans le cloud")
        let cloud = button("Autoriser…", #selector(qwenTapped))
        let cloudHint = row("Vision par une IA dans le cloud", hint: " ", accessory: cloud)
        refreshers.append { [weak self] in
            guard let self else { return }
            let qwen = QwenVisionAccess.shared
            cloud.title = qwen.enabled ? "Arrêter" : "Autoriser…"
            self.setHint(cloudHint, qwen.enabled
                         ? String(format: "Autorisée pour cette session · %d appels · %.4f $ sur 0,10 $", qwen.ledger.calls, qwen.accountedUSD)
                         : "Éteinte : rien ne part du Mac. S'autorise pour une session seulement.")
        }
    }

    /// Les essais intégrés (rangés dans Avancé depuis le 11/12).
    func buildAdvanced() {
        group("Essais intégrés")
        for trial in BuiltInTrial.allCases {
            let launch = button("Lancer", #selector(trialTapped(_:)))
            launch.identifier = NSUserInterfaceItemIdentifier(trial.rawValue)
            row(trial.title, hint: trial.hint, accessory: launch)
        }
        note("Ces essais pilotent le Mac quelques instants, avec des données d'essai.")
    }

    // MARK: Textes d'état

    static func voiceLine(_ engine: ActionEngineStore) -> String {
        switch engine.voice.phase {
        case .listening:
            let heard = engine.voice.partialText.isEmpty ? "J'écoute… la fin de ta phrase est détectée toute seule"
                                                         : "« \(engine.voice.partialText) »"
            return heard + " · niveau du micro : \(Int(engine.voice.inputLevel * 100)) %"
        case .requestingPermission: return "Préparation du micro…"
        case .finishing: return "Transcription…"
        case .idle: return engine.voice.lastError ?? ""
        }
    }

    static func statusLine(_ engine: ActionEngineStore) -> String {
        let state: String
        switch engine.phase {
        case .idle: state = "🟢 Prêt"
        case .resolving:
            state = engine.desktopProgress.isEmpty ? "🧠 Résolution… (\(engine.elementCount) éléments détectés)" : engine.desktopProgress
        case .awaitingConfirmation(let x, let y):
            state = "✋ Clic proposé (\(x), \(y)) sur \(engine.frontmostName) : confirme dans le petit panneau"
        case .awaitingLaunchConfirmation(let match): state = "🚀 Ouvrir \(match.name) ? Confirme dans le petit panneau"
        case .awaitingQuitConfirmation(let match): state = "🚪 Fermer \(match.name) ? Confirme dans le petit panneau"
        case .clicking: state = "🖱️ Clic…"
        case .verifying: state = "🔍 Vérification…"
        case .awaitingTarget(let question): state = "❓ " + question
        case .completed(let message): state = "✅ \(message)"
        case .failed(let message): state = "❌ \(message)"
        case .capturing: state = "📸 Capture…"
        case .launching: state = "🚀 Lancement…"
        }
        if let seconds = engine.lastSeconds, engine.phase.isBusy || engine.phase == .idle {
            return state + String(format: " (%.1f s)", seconds)
        }
        return state
    }

    // MARK: Actions

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, field.identifier?.rawValue == "consigne" else { return }
        engine.instruction = field.stringValue
    }

    @objc func micTapped() { Task { await engine.openMicButtonPressed() } }
    @objc func submitTapped() {
        guard !engine.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task { await engine.resolveInstruction() }
    }
    @objc func stopTapped() { LearningBench.current?.cancel(); if LearningCampaign.isRunning { LearningBench.stopRequested = true }; engine.cancel() }
    @objc func muteTapped() { Task { await engine.stopVoiceListening() } }
    @objc func resumeTapped() { Task { await engine.resumeDesktopMission() } }
    @objc func validateTapped() { Task { await engine.acceptDesktopStepOrResult() } }

    @objc func placementChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String, let value = HUDPlacement(rawValue: raw) else { return }
        HUDPlacement.current = value
    }

    @objc func trialTapped(_ sender: NSButton) {
        guard let trial = BuiltInTrial(rawValue: sender.identifier?.rawValue ?? "") else { return }
        Task {
            switch trial {
            case .humanTests: await engine.prepareHumanVoiceTests()
            case .audioDemo: await engine.runAudioDemonstration()
            case .voice: await engine.runVoiceAcceptance()
            case .applications: await engine.runApplicationAcceptance()
            case .longMission: await engine.runLongApplicationAcceptance()
            case .forms: await engine.runFormDocumentAcceptance()
            case .mail: await engine.runMailApplicationAcceptance()
            case .learningBench: await LearningBench.launch(engine: engine, accounts: testAccountsStore.load())
            case .exploration: await LearningBench.launchExploration(engine: engine)
            }
        }
    }

    @objc func folderTapped() {
        guard !engine.phase.isBusy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Choisir ce dossier"
        panel.message = "Choisis le dossier contenant les documents .txt que tu veux ouvrir à la voix."
        Task { @MainActor [weak self] in
            guard await panel.begin() == .OK, let url = panel.url, let self, !self.engine.phase.isBusy else { return }
            do {
                try await self.engine.documentFolder.select(url)
                self.engine.appendLog("Dossier de documents choisi : \(url.lastPathComponent).")
            } catch { self.engine.appendLog("Dossier non sélectionné : \(error.localizedDescription)") }
        }
    }

    @objc func qwenTapped() {
        let access = QwenVisionAccess.shared
        if access.enabled { access.revoke(); engine.cancel(); return }
        let alert = NSAlert()
        alert.messageText = "Autoriser Qwen à voir les fenêtres commandées ?"
        alert.informativeText = "Pour tes consignes de clic, VoiceAction transmettra l’image de la fenêtre visée et ta consigne à Qwen via OpenRouter. Les textes et messages visibles peuvent être inclus. Applications : Chrome, Firefox, Safari, WhatsApp, Telegram, ChatGPT, Claude et Yukkai.\n\nPlafond : 0,10 $ et 100 appels pour cette session. La clé existante est utilisée. L’accès s’arrête à la fermeture de VoiceAction ou avec le bouton Arrêter. Tu gardes le choix de chaque action."
        alert.addButton(withTitle: "Autoriser pour cette session")
        alert.addButton(withTitle: "Garder la vision locale")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        access.authorize(.applications(ApplicationInstallation.allowedBundles))
        engine.appendLog("Vision Qwen autorisée pour cette session via OpenRouter ; plafond 0,10 $. Chaque clic reste demandé par l’humain.")
    }
}

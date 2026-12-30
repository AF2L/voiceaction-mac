//
//  SettingsLearningSection.swift
//  VoiceAction
//
//  La rubrique « Apprentissage » de la fenêtre unique (demande d'Alex du 04/12/2026) : lancer une campagne par
//  catégorie avec un choix intelligent, ajouter un site ou une app au fur et à mesure, voir ce que VoiceAction a appris
//  de chacun (sa fiche, mise à jour à chaque passage). Tout se lance à la main, ici.
//  100 % AppKit (SwiftUI interdit ici, bug dispatch gestes macOS 26).
//

import AppKit

extension SettingsWindowController {
    static let learningNote = "Une campagne prend l'écran : environ 1 minute par site et 30 secondes par app ; « Arrêter l'action » (Consignes) l'arrête. "
        + "Les sites s'ouvrent en fenêtre privée et seuls leurs liens sont suivis ; une app du Mac est lue (menus, fenêtre) et seuls ses onglets et sa barre latérale sont cliqués, puis remis comme avant. "
        + "Rien n'est envoyé, acheté ni réglé, aucun compte n'est créé."

    private static let categoryKey = "apprentissageCategorie"
    private static let countKey = "apprentissageNombre"
    static let campaignSizes = [1, 3, 5, 10]

    var learningCategory: LearningCategory {
        LearningCategory(rawValue: UserDefaults.standard.string(forKey: Self.categoryKey) ?? "") ?? .search
    }
    var learningCount: Int {
        let saved = UserDefaults.standard.integer(forKey: Self.countKey)
        return Self.campaignSizes.contains(saved) ? saved : 3
    }

    private func categoryPopup(_ selected: LearningCategory, identifier: String, action: Selector?) -> NSPopUpButton {
        let popup = NSPopUpButton()
        for category in LearningCategory.allCases {
            popup.addItem(withTitle: category.title)
            popup.lastItem?.representedObject = category.rawValue
        }
        popup.selectItem(at: LearningCategory.allCases.firstIndex(of: selected) ?? 0)
        popup.identifier = NSUserInterfaceItemIdentifier(identifier)
        if let action { popup.target = self; popup.action = action }
        return popup
    }

    var learningTargets: [LearningTarget] { LearningCatalog.all(store: learningStore, installed: installedMacApps) }

    func buildLearning() {
        let targets = learningTargets
        let fiches = learningStore.fiches(for: targets)

        // 1. une campagne : une catégorie, un nombre, le choix intelligent
        group("Lancer une campagne")
        let category = categoryPopup(learningCategory, identifier: "campagne-categorie", action: #selector(learningChoiceChanged(_:)))
        let count = NSPopUpButton()
        for size in Self.campaignSizes {
            count.addItem(withTitle: size == 1 ? "1 cible" : "\(size) cibles")
            count.lastItem?.representedObject = size
        }
        count.selectItem(at: Self.campaignSizes.firstIndex(of: learningCount) ?? 1)
        count.identifier = NSUserInterfaceItemIdentifier("campagne-nombre")
        count.target = self; count.action = #selector(learningChoiceChanged(_:))
        let launch = button("Lancer", #selector(campaignTapped))
        launch.identifier = NSUserInterfaceItemIdentifier("campagne-lancer")
        launch.bezelColor = .controlAccentColor
        let choice = LearningCatalog.chooseCampaign(category: learningCategory, count: learningCount, among: targets, fiches: fiches)
        let side = NSStackView(views: [category, count, launch])
        side.orientation = .horizontal
        side.spacing = 8
        row("Choix intelligent", hint: choice.isEmpty ? "Rien à explorer dans cette catégorie : ajoute un site ou une app."
                                                       : "D'abord ce qui n'a jamais été exploré, puis le plus ancien : " + choice.map(\.name).joined(separator: ", ") + ".",
            accessory: side)
        note(Self.learningNote)

        // 2. ajouter un site ou une app, au fur et à mesure
        group("Ajouter à explorer")
        let field = NSTextField(string: "")
        field.placeholderString = "une adresse (lemonde.fr) ou une app du Mac (Notes)"
        field.identifier = NSUserInterfaceItemIdentifier("apprentissage-saisie")
        field.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        let addCategory = categoryPopup(learningCategory, identifier: "apprentissage-ajout-categorie", action: nil)
        let add = button("Ajouter", #selector(addLearningTargetTapped(_:)))
        add.identifier = NSUserInterfaceItemIdentifier("apprentissage-ajouter")
        let line = NSStackView(views: [field, addCategory, add])
        line.orientation = .horizontal
        line.spacing = 8
        let message = NSTextField(wrappingLabelWithString: "")
        message.font = NSFont.systemFont(ofSize: 11)
        message.textColor = Palette.warning
        message.isHidden = true
        let block = NSStackView(views: [line, message])
        block.orientation = .vertical
        block.alignment = .leading
        block.spacing = 6
        addToCard(block)
        learningMessage = message

        // 3. ce que VoiceAction sait de chaque cible : sa fiche
        group("Ce qu'elle a appris")
        let shown = targets.filter { fiches[$0.id] != nil || $0.addedByUser }
            .sorted { (fiches[$0.id]?.exploredAt ?? .distantPast) > (fiches[$1.id]?.exploredAt ?? .distantPast) }
        if shown.isEmpty {
            row("Rien d'exploré pour l'instant", hint: "Lance une campagne, ou ajoute un site ou une app.")
        }
        let relative = RelativeDateTimeFormatter(); relative.locale = Locale(identifier: "fr_FR"); relative.unitsStyle = .full
        for target in shown {
            let fiche = fiches[target.id]
            var buttons: [NSButton] = []
            let explore = button("Explorer", #selector(exploreLearningTargetTapped(_:)))
            explore.identifier = NSUserInterfaceItemIdentifier("apprentissage-explorer")
            explore.cell?.representedObject = target.id
            buttons.append(explore)
            // D34 : une app, Ana peut l'explorer elle-même (son IA locale regarde, essaie, se corrige)
            if target.kind == .app {
                let ana = button("Explorer avec Ana", #selector(exploreWithAnaTapped(_:)))
                ana.identifier = NSUserInterfaceItemIdentifier("apprentissage-explorer-ana")
                ana.cell?.representedObject = target.id
                buttons.append(ana)
            }
            if fiche != nil {
                let open = button("Fiche", #selector(openLearningFicheTapped(_:)))
                open.identifier = NSUserInterfaceItemIdentifier("apprentissage-fiche")
                open.cell?.representedObject = target.id
                buttons.append(open)
            }
            if target.addedByUser {
                let remove = button("Retirer", #selector(removeLearningTargetTapped(_:)))
                remove.identifier = NSUserInterfaceItemIdentifier("apprentissage-retirer")
                remove.cell?.representedObject = target.id
                buttons.append(remove)
            }
            let side = NSStackView(views: buttons)
            side.orientation = .horizontal
            side.spacing = 8
            let when = fiche.map { ($0.menusOnly == true ? "menus lus " : "exploré ") + relative.localizedString(for: $0.exploredAt, relativeTo: Date()) } ?? "pas encore exploré"
            row(target.name, hint: "\(target.category.title) · " + (fiche.map { $0.summary + " · " + when } ?? when), accessory: side)
        }
        let builtIn = targets.filter { !$0.addedByUser }
        note("\(builtIn.count) sites et apps proposés dans \(LearningCategory.allCases.count) catégories ; chaque fiche est réécrite à chaque passage, dans le dossier Apprentissage de VoiceAction.")

        buildActionLists()
    }

    // MARK: - Les actions possibles (D33)

    private static let actionsAppKey = "actionsApp"
    private static let actionsStateKey = "actionsEtat"
    /// Au-delà, la liste reste lisible dans le fichier ; la fenêtre en montre ce nombre.
    static let actionRowsShown = 150

    static func sourceTitle(_ source: ActionSource) -> String {
        switch source {
        case .exploration: "vue en explorant"
        case .banc: "vue par le banc"
        case .memoire: "apprise en pilotant"
        case .menu: "lue dans les menus"
        case .recette: "recette"
        case .propositionAna: "proposée par Ana"
        case .alex: "ajoutée par toi"
        }
    }

    /// Le menu déroulant : une app ou un site, ses actions et leur état ; « Retirer » à la main.
    func buildActionLists() {
        group("Actions possibles")
        let lists = actionListStore.lists()
        let refresh = button("Mettre à jour", #selector(refreshActionListsTapped))
        refresh.identifier = NSUserInterfaceItemIdentifier("actions-maj")
        let allMenus = button(LearningCampaign.isRunning ? "Lecture en cours…" : "Lire les menus de toutes les apps", #selector(readAllMenusTapped(_:)))
        allMenus.identifier = NSUserInterfaceItemIdentifier("actions-menus-toutes")
        allMenus.isEnabled = !LearningCampaign.isRunning
        row("Toutes tes apps", hint: "Ouvre une à une, cachées, les apps que tu as déjà utilisées, lit leurs menus sans rien cliquer dedans, puis referme "
            + "celles qui étaient fermées : chaque app gagne sa liste (à confirmer). Environ 5 minutes ; « Arrêter l'action » l'arrête.", accessory: allMenus)
        guard !lists.isEmpty else {
            row("Aucune liste pour l'instant", hint: "Elle se remplit après chaque campagne, ou avec « Mettre à jour » (fiches et gestes déjà prouvés).", accessory: refresh)
            return
        }
        let saved = UserDefaults.standard.string(forKey: Self.actionsAppKey)
        let chosen = lists.first { $0.slug == saved } ?? lists.first { $0.file.app.bundle == ActionListBuilder.whatsappBundle } ?? lists[0]
        let apps = NSPopUpButton()
        for list in lists {
            // un NSMenuItem par liste : deux apps de même nom ne s'écrasent pas
            let item = NSMenuItem(title: "\(list.file.app.nom)\(list.file.app.adresse == nil ? "" : " (site)") — \(list.file.actions.count) actions", action: nil, keyEquivalent: "")
            item.representedObject = list.slug
            apps.menu?.addItem(item)
        }
        apps.selectItem(at: lists.firstIndex { $0.slug == chosen.slug } ?? 0)
        apps.identifier = NSUserInterfaceItemIdentifier("actions-app")
        apps.target = self; apps.action = #selector(actionListChoiceChanged(_:))
        let states = NSPopUpButton()
        states.addItem(withTitle: "Toutes"); states.lastItem?.representedObject = ""
        let stateTitles: [ActionState: String] = [.sure: "Sûres", .aConfirmer: "À confirmer", .protegee: "Protégées", .ecartee: "Écartées"]
        for state in ActionState.allCases {
            states.addItem(withTitle: stateTitles[state] ?? state.title)
            states.lastItem?.representedObject = state.rawValue
        }
        let wanted = ActionState(rawValue: UserDefaults.standard.string(forKey: Self.actionsStateKey) ?? "")
        states.selectItem(at: wanted.flatMap { ActionState.allCases.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        states.identifier = NSUserInterfaceItemIdentifier("actions-etat")
        states.target = self; states.action = #selector(actionListChoiceChanged(_:))
        let side = NSStackView(views: [apps, states, refresh])
        side.orientation = .horizontal
        side.spacing = 8
        let all = chosen.file.actions
        func count(_ state: ActionState) -> Int { all.filter { $0.etat == state }.count }
        row("App ou site", hint: "\(count(.sure)) sûres · \(count(.aConfirmer)) à confirmer · \(count(.protegee)) protégées · \(count(.ecartee)) écartées", accessory: side)
        note("Ana lit cette liste et ne propose que ce qui y figure. Sûre : prouvée par VoiceAction. À confirmer : vue ou proposée, pas encore prouvée. "
             + "Protégée (envoyer, appeler, partager, supprimer) : ton « oui » à voix haute à chaque fois. Retirer : elle n'est plus proposée ni rejouée. "
             + "Payer, donner un accès et supprimer pour de bon n'y entrent jamais.")
        let shown = all.filter { wanted == nil || $0.etat == wanted }
        if shown.isEmpty { row("Aucune action dans cet état", hint: "Choisis « Toutes » pour tout voir.") }
        for action in shown.prefix(Self.actionRowsShown) {
            let removed = action.retireeALaMain == true
            // écartée (à la main ou par ses échecs) : « Remettre » lui rend sa chance
            let excluded = action.etat == .ecartee
            let toggle = button(excluded ? "Remettre" : "Retirer", excluded ? #selector(restoreActionTapped(_:)) : #selector(removeActionTapped(_:)))
            toggle.identifier = NSUserInterfaceItemIdentifier(excluded ? "actions-remettre" : "actions-retirer")
            toggle.cell?.representedObject = chosen.slug + "|" + action.id
            var facts = [action.etat.title + (action.famille.map { " (\($0))" } ?? "")]
            if action.reussites > 0 { facts.append(action.reussites == 1 ? "1 réussite" : "\(action.reussites) réussites") }
            if action.echecs > 0 { facts.append(action.echecs == 1 ? "1 échec" : "\(action.echecs) échecs") }
            facts.append(Self.sourceTitle(action.source))
            if !action.parametres.isEmpty { facts.append("demande : " + action.parametres.joined(separator: ", ")) }
            if let shortcut = action.raccourci { facts.append(shortcut) }
            if removed { facts.append("retirée par toi") }
            row(action.nom, hint: facts.joined(separator: " · "), accessory: toggle)
        }
        if shown.count > Self.actionRowsShown {
            note("Et \(shown.count - Self.actionRowsShown) autres : choisis un état pour les voir, ou ouvre le dossier actions de VoiceAction.")
        }
    }

    @objc func actionListChoiceChanged(_ sender: NSPopUpButton) {
        let value = sender.selectedItem?.representedObject as? String ?? ""
        UserDefaults.standard.set(value, forKey: sender.identifier?.rawValue == "actions-app" ? Self.actionsAppKey : Self.actionsStateKey)
        show(section)
    }

    @objc func refreshActionListsTapped() {
        let written = ActionListRefresher.refreshAll(learning: learningStore, store: actionListStore, installed: installedMacApps, isPersonal: engine.mentionsContact)
        engine.appendLog("Liste des actions possibles mise à jour à ta demande : \(written) apps et sites.")
        show(section)
    }

    private func setActionRemoved(_ sender: NSButton, _ removed: Bool) {
        guard let key = sender.cell?.representedObject as? String, let bar = key.firstIndex(of: "|") else { return }
        let slug = String(key[..<bar]), id = String(key[key.index(after: bar)...])
        if let action = try? actionListStore.setRemoved(removed, id: id, in: slug) {
            // l'identifiant seulement : un nom d'action peut venir d'un menu ou d'une proposition d'Ana
            engine.appendLog("Liste des actions : « \(action.id) » \(removed ? "retirée" : "remise") à la main.")
        }
        show(section)
    }

    @objc func readAllMenusTapped(_ sender: NSButton) {
        guard !LearningCampaign.isRunning else { return }
        sender.isEnabled = false
        let learning = learningStore, actions = actionListStore, installed = installedMacApps
        Task { @MainActor [weak self, weak sender] in
            guard let engine = self?.engine else { return }
            _ = await LearningCampaign.readAllMenus(engine: engine, installed: installed, store: learning, actions: actions) { done, total in
                sender?.title = done < total ? "Lecture… \(done)/\(total)" : "Lecture terminée"
            }
            if let self, self.section == .learning { self.show(.learning) }
        }
    }
    @objc func removeActionTapped(_ sender: NSButton) { setActionRemoved(sender, true) }
    @objc func restoreActionTapped(_ sender: NSButton) { setActionRemoved(sender, false) }

    @objc func learningChoiceChanged(_ sender: NSPopUpButton) {
        if sender.identifier?.rawValue == "campagne-categorie", let raw = sender.selectedItem?.representedObject as? String {
            UserDefaults.standard.set(raw, forKey: Self.categoryKey)
        } else if let size = sender.selectedItem?.representedObject as? Int {
            UserDefaults.standard.set(size, forKey: Self.countKey)
        }
        show(section)
    }

    /// Ajoute une cible tapée à la main. Rend la phrase à montrer si rien n'a été ajouté, sinon nil.
    func addLearningTarget(_ text: String, category: LearningCategory) -> String? {
        let target: LearningTarget
        switch LearningCatalog.parse(text, category: category, installed: installedMacApps) {
        case .failure(let error): return error.message
        case .success(let parsed): target = parsed
        }
        guard !learningTargets.contains(where: { $0.id == target.id }) else { return LearningEntryError.duplicate.message }
        do { try learningStore.saveUserTargets(learningStore.userTargets() + [target]) } catch { return "Je n'ai pas pu l'ajouter." }
        engine.appendLog("Apprentissage : « \(target.name) » ajouté à la main (\(target.kind == .site ? "site" : "app du Mac")).")
        show(section)
        return nil
    }

    @objc func addLearningTargetTapped(_ sender: NSButton) {
        let field = learningControl(NSTextField.self, "apprentissage-saisie")
        let popup = learningControl(NSPopUpButton.self, "apprentissage-ajout-categorie")
        let category = (popup?.selectedItem?.representedObject as? String).flatMap(LearningCategory.init(rawValue:)) ?? learningCategory
        if let problem = addLearningTarget(field?.stringValue ?? "", category: category) {
            learningMessage?.stringValue = problem
            learningMessage?.isHidden = false
        }
    }

    private func learningControl<T: NSView>(_ type: T.Type, _ identifier: String) -> T? {
        func search(_ view: NSView) -> T? {
            if let match = view as? T, view.identifier?.rawValue == identifier { return match }
            for child in view.subviews { if let found = search(child) { return found } }
            return nil
        }
        return search(content)
    }

    @objc func campaignTapped() {
        let choice = LearningCatalog.chooseCampaign(category: learningCategory, count: learningCount, among: learningTargets,
                                                    fiches: learningStore.fiches(for: learningTargets))
        runLearning(choice)
    }

    @objc func exploreLearningTargetTapped(_ sender: NSButton) {
        guard let id = sender.cell?.representedObject as? String, let target = learningTargets.first(where: { $0.id == id }) else { return }
        runLearning([target])
    }

    @objc func exploreWithAnaTapped(_ sender: NSButton) {
        guard let id = sender.cell?.representedObject as? String, let target = learningTargets.first(where: { $0.id == id }),
              let app = installedMacApps.first(where: { $0.bundleID == target.address }) else { return }
        learningMessage?.stringValue = exploreWithAna(app)
        learningMessage?.textColor = .secondaryLabelColor
        learningMessage?.isHidden = false
        // D35 : à la fin du banc, la rubrique se met à jour seule et dit ce qui a été appris
        NotificationCenter.default.removeObserver(self, name: DiscoveryBench.finished, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(discoveryFinished(_:)), name: DiscoveryBench.finished, object: nil)
    }

    @objc func discoveryFinished(_ note: Notification) {
        let summary = note.userInfo?["summary"] as? String ?? ""
        // recharger la rubrique effacerait ce que la personne tape dans « Ajouter à explorer »
        if section == .learning, learningControl(NSTextField.self, "apprentissage-saisie")?.stringValue.isEmpty != false { show(.learning) }
        learningMessage?.stringValue = "Banc découverte terminé — " + summary
        learningMessage?.isHidden = false
    }

    @objc func openLearningFicheTapped(_ sender: NSButton) {
        guard let id = sender.cell?.representedObject as? String else { return }
        let url = learningStore.ficheTextURL(for: id)
        if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.open(url) }
    }

    @objc func removeLearningTargetTapped(_ sender: NSButton) {
        guard let id = sender.cell?.representedObject as? String else { return }
        try? learningStore.saveUserTargets(learningStore.userTargets().filter { $0.id != id })
        show(section)
    }

    /// Lance l'exploration de ces cibles ; la rubrique se met à jour à chaque fiche réécrite.
    func runLearning(_ targets: [LearningTarget]) {
        guard !targets.isEmpty, !LearningCampaign.isRunning else { return }
        let store = learningStore, installed = installedMacApps
        Task { @MainActor [weak self] in
            guard let engine = self?.engine else { return }
            _ = await LearningCampaign.run(targets, engine: engine, store: store, installed: installed) { _ in
                if let self, self.section == .learning { self.show(.learning) }
            }
            if let self, self.section == .learning { self.show(.learning) }
        }
    }
}

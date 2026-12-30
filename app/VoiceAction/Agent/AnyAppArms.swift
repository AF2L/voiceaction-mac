//
//  AnyAppArms.swift
//  VoiceAction
//
//  D34 (décision d'Alex du 04/12/2026) : les bras de VoiceAction pour les apps qu'Alex a CONFIÉES (ajoutées à la main
//  dans Apprentissage, ou « Explorer avec Ana »), au service d'une IA qui explore et s'adapte (Ana, avec l'IA locale).
//  Ici, aucune intelligence : des gestes bornés — mettre l'app devant, cliquer un contrôle désigné sans ambiguïté, écrire
//  une ligne dans un champ VIDE, Échap, page suivante ou précédente, presser une commande de menu déjà relevée — avec des
//  gardes plus larges que pour les 8 apps connues, parce que l'app est inconnue : tout ce qui envoie, appelle, partage,
//  supprime, paie, donne un accès, installe ou télécharge est refusé ; une boîte de confirmation est lue avant « OK » ;
//  aucun champ de mot de passe, de code ou de carte ; aucun retour à la ligne ; certaines apps ne sont jamais pilotées ;
//  une messagerie n'est que lue. Relecture à froid du 04/12 (13 h 10) : chaque garde ci-dessous répond à un trou trouvé.
//

import AppKit

@MainActor
final class AnyAppArms {
    // MARK: Les apps qu'une IA ne pilote jamais (même confiées)

    /// Un terminal ou un lanceur peut tout faire ; le Finder ouvre et lance n'importe quel fichier ; les réglages, les mots
    /// de passe, la double authentification, le disque, les achats d'apps, le partage d'écran, la prise en main à distance,
    /// le code (« Exécuter », « Push »), les bases de données, les autres navigateurs (sans les gardes des 8 apps), les IA
    /// qui ont leurs propres boutons d'approbation, la maison connectée et les appels restent à l'humain.
    static let neverPiloted: Set<String> = [
        "io.github.af2l.voiceaction", "com.apple.finder",
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "net.kovidgoyal.kitty", "org.alacritty",
        "com.github.wez.wezterm", "co.zeit.hyper", "com.mitchellh.ghostty", "org.tabby", "com.termius-dmg.mac",
        "com.apple.scripteditor2", "com.apple.automator", "com.apple.shortcuts", "com.raycast.macos", "com.runningwithcrayons.alfred",
        "com.apple.systempreferences", "com.apple.settings", "com.apple.keychainaccess", "com.apple.passwords", "com.apple.passbook",
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.lastpass.lastpass",
        "com.dashlane.dashlane", "org.keepassxc.keepassxc", "com.authy.authy-mac",
        "com.apple.diskutility", "com.apple.activitymonitor", "com.apple.console", "com.apple.migrateassistant",
        "com.apple.bootcampassistant", "com.apple.installer", "com.apple.appstore", "com.apple.screensharing",
        "com.apple.remotedesktop", "com.apple.backup.launcher", "com.teamviewer.teamviewer", "com.philandro.anydesk",
        "com.apple.dt.xcode", "com.microsoft.vscode", "com.microsoft.vscodeinsiders", "com.vscodium", "com.todesktop.230313mzl4w4u92",
        "com.visualstudio.code.oss", "com.exafunction.windsurf", "com.google.android.studio", "com.panic.nova",
        "com.barebones.bbedit", "dev.zed.zed", "com.docker.docker", "com.github.githubclient", "com.tinyapp.tableplus", "ch.sudo.cyberduck",
        "com.anthropic.claudefordesktop", "com.openai.codex", "com.openai.chat",
        "company.thebrowser.browser", "com.brave.browser", "com.microsoft.edgemac", "com.vivaldi.vivaldi", "com.operasoftware.opera",
        "org.chromium.chromium", "com.apple.home", "com.apple.facetime",
    ]
    static let neverPilotedPrefixes = ["com.jetbrains.", "com.sublimetext.", "com.microsoft.vscode"]
    static let neverPilotedWords = ["terminal", "password", "keychain", "vpn", "install", "wallet", "bank", "banque", "browser", "remote",
                                    "authenticator", "authy", "ssh", "sftp", "sql", "docker", "github", "gitlab", "xcode", "teamviewer", "anydesk"]

    /// Le socle (le code) : jamais retiré par un réglage.
    static func mayPilotCore(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        guard !id.isEmpty, !neverPiloted.contains(id), !neverPilotedPrefixes.contains(where: id.hasPrefix) else { return false }
        return !neverPilotedWords.contains(where: id.contains)
    }
    /// Le socle, plus les apps interdites ajoutées par l'utilisateur (règles uniques, GuardRules).
    static func mayPilot(_ bundleID: String) -> Bool {
        mayPilotCore(bundleID) && !GuardRules.extraNeverPiloted.contains(bundleID.lowercased())
    }

    /// Une messagerie n'est que lue : ouvrir une discussion la marque comme lue chez l'autre personne.
    static let messagingBundles: Set<String> = ["com.apple.mobilesms", "org.whispersystems.signal-desktop", "com.tinyspeck.slackmacgap",
                                                "com.hnc.discord", "com.facebook.archon", "com.microsoft.teams2", "jp.naver.line.mac",
                                                "com.viber.osx", "com.skype.skype", "net.whatsapp.whatsapp", "com.tdesktop.telegram", "ru.keepcoder.telegram"]
    static let messagingWords = ["messages", "signal", "slack", "discord", "messenger", "teams", "viber", "skype", "telegram", "whatsapp"]
    static func isMessaging(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        return messagingBundles.contains(id) || messagingWords.contains(where: id.contains)
    }

    // MARK: Les gestes

    enum Gesture: Equatable, Sendable {
        case open
        case click(String?)
        case fill(String?, text: String)
        case dismiss, scrollDown, scrollUp
        /// Une commande de la barre des menus, par son menu et son nom (pressée par l'accessibilité, menu fermé).
        case menu(String, item: String)
    }

    struct Outcome: Sendable {
        /// completed : fait ET prouvé ; unproven : fait, sans effet prouvé ; refused : rien n'a été fait ; failed : erreur.
        var state: String
        var proof: Bool
        var summary: String
        var reason: String? = nil
        /// Le contrôle cliqué ou le champ rempli (son nom et son rôle vont dans le rapport ; un clic enrichit la liste).
        var clicked: DesktopControl? = nil

        static func refused(_ reason: String, _ summary: String) -> Outcome { .init(state: "refused", proof: false, summary: summary, reason: reason) }
    }

    /// Ce qu'un clic peut viser. Jamais la barre des menus ni un élément de menu : les menus passent par le geste « menu »,
    /// qui a ses propres gardes (le menu Pomme, Services, Redémarrer, Éteindre restent hors d'atteinte).
    static let clickableRoles: Set<String> = ["AXButton", "AXLink", "AXTab", "AXRadioButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton",
                                              "AXDisclosureTriangle", "AXRow", "AXCell", "AXStaticText"]

    /// Le contrôle visé : celui de la scène numérotée (référence exacte, refusé s'il a bougé), ou le SEUL contrôle portant
    /// ce nom. Jamais un « à peu près » : deux contrôles du même nom = refus, pour que l'IA précise par son numéro.
    static func target(_ name: String?, pinned: ApplicationControlReference?, in scene: DesktopScene, field: Bool) -> Result<DesktopControl, AssistantBridgeError> {
        if let pinned {
            guard let control = scene.controls.first(where: pinned.matches) else {
                return .failure(.init(code: "screen_changed", message: "Le contrôle visé a changé ou bougé depuis la scène : relis la scène."))
            }
            if field, !control.textInput { return .failure(.invalid("Ce numéro ne désigne pas un champ de saisie.")) }
            if !field, !clickableRoles.contains(control.role) { return .failure(.invalid("Ce numéro ne se clique pas (\(control.role)) : un menu se presse avec le geste menu.")) }
            return .success(control)
        }
        guard let name, !ProtectedGestures.visible(name).isEmpty else { return .failure(.invalid("Donne un numéro de la scène (#12) ou un nom.")) }
        let wanted = ApplicationTargetResolver.normalized(ProtectedGestures.visible(name))
        let candidates = scene.controls.filter { c in
            c.enabled && ApplicationTargetResolver.normalized(ProtectedGestures.visible(c.label)) == wanted && (field ? c.textInput : clickableRoles.contains(c.role))
        }
        switch candidates.count {
        case 0: return .failure(.init(code: "target_not_found", message: "Aucun contrôle de ce nom dans la fenêtre."))
        case 1: return .success(candidates[0])
        default: return .failure(.init(code: "target_ambiguous", message: "Plusieurs contrôles de ce nom : vise son numéro dans la scène."))
        }
    }

    // MARK: Les gardes

    /// Des mots sans accents ni signes (« S'abonner » → « s abonner »).
    static func words(_ text: String) -> [String] {
        ApplicationTargetResolver.normalized(ProtectedGestures.visible(text)).lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// Les gestes qui comptent, dans une app inconnue, au-delà du vocabulaire des 8 apps : payer, donner un accès, appeler,
    /// supprimer ou perdre, envoyer ou publier, installer ou télécharger.
    static let riskyWords: Set<String> = [
        "paiement", "payment", "payer", "pay", "commander", "commande", "order", "checkout", "abonner", "abonnement", "subscribe", "subscription",
        "vendre", "sell", "swap", "acheter", "buy", "achat", "purchase", "louer", "rent", "donate", "don", "facturer",
        "accorder", "grant", "approuver", "approve", "accepter", "accept", "autoriser", "allow", "authorize", "inviter", "invite",
        "deverrouiller", "unlock", "connecter", "login", "signin",
        "call", "facetime", "rejoindre", "join", "appel", "appeler", "composer", "dial",
        "supprimer", "delete", "remove", "reinitialiser", "reset", "remplacer", "replace", "effacer", "erase", "vider", "empty",
        "ecraser", "overwrite", "desinstaller", "uninstall", "corbeille", "trash", "jeter",
        "envoyer", "send", "post", "poster", "forward", "transferer", "transfer", "valider", "submit", "publier", "publish", "push",
        "partager", "share", "tweet",
        "installer", "install", "update", "upgrade", "telecharger", "download",
    ]
    static let riskyPhrases = [" ne pas enregistrer ", " don t save ", " ouvrir quand meme ", " open anyway ", " donner le controle ",
                               " give control ", " mettre a jour ", " s inscrire ", " sign up ", " sign in ", " se connecter ",
                               " sign out ", " log out ", " se deconnecter ", " deconnexion ", " signout ", " logout "]

    /// Un libellé qui ferait l'un de ces gestes, ou qui porte un prix (« 9,99 € »).
    static func risky(_ text: String) -> Bool {
        let tokens = words(text)
        let joined = " " + tokens.joined(separator: " ") + " "
        if !riskyWords.isDisjoint(with: tokens) || riskyPhrases.contains(where: joined.contains) { return true }
        if ApplicationTargetResolver.protected(text) || !ProtectedGestures.families(in: text).isEmpty { return true }
        return text.contains("€") || text.contains("$") || text.contains("£")
    }

    /// Un bouton qui confirme ce qu'une boîte vient de demander (« OK » sous « Supprimer définitivement ? »).
    static let confirmLabels: Set<String> = ["ok", "oui", "yes", "confirmer", "confirm", "continuer", "continue", "d accord", "terminer",
                                             "done", "appliquer", "apply", "enregistrer", "save", "go", "proceed"]

    /// Un champ qui attend un secret ou un moyen de paiement.
    static let sensitiveFieldWords: Set<String> = ["password", "passcode", "code", "pin", "carte", "card", "iban", "bic", "cvv", "cvc",
                                                   "cle", "key", "token", "secret", "otp", "verification", "2fa", "ssn", "secu"]

    static func sensitive(_ tokens: [String]) -> Bool {
        !sensitiveFieldWords.isDisjoint(with: tokens) || (" " + tokens.joined(separator: " ") + " ").contains(" mot de passe ")
    }

    /// Les gardes, avant tout geste. `scene` : la fenêtre lue (pour une boîte de confirmation).
    static func refusal(for gesture: Gesture, control: DesktopControl?, scene: DesktopScene? = nil, messaging: Bool = false) -> AssistantBridgeError? {
        let protectedError = AssistantBridgeError(code: "protected_action", message: "Geste protégé (envoyer, appeler, partager, supprimer, payer, donner un accès, installer, télécharger) : refusé dans une app confiée.")
        switch gesture {
        case .click(let label):
            if messaging { return .init(code: "messaging_read_only", message: "Messagerie : seulement lue (menus, défilement), rien n'y est cliqué.") }
            if let label, risky(label) { return protectedError }
            guard let control else { return nil }
            let shown = [control.label, control.help, control.identifier, control.visibleText.joined(separator: " ")].joined(separator: " ")
            if risky(shown) || ApplicationTargetResolver.protectedControl(control) { return protectedError }
            // un « OK » sous une question : lire la boîte (titres, textes) avant de confirmer
            if confirmLabels.contains(words(control.label).joined(separator: " ")), let scene {
                // dans une feuille (« Enregistrer » d'« Enregistrer sous »), la question est celle de la feuille : ses textes hors
                // listes de fichiers, pas le document ni la page derrière (relecture à froid, 06/12 : un mot y suffisait à refuser)
                let inSheet = scene.inSheet(control)
                let texts = scene.controls.filter { ["AXStaticText", "AXHeading"].contains($0.role) && (!inSheet || (scene.inSheet($0) && $0.collectionPath == nil)) }
                let asked = ((inSheet ? [] : [scene.windowTitle]) + texts.flatMap { [$0.label, $0.value] })
                    .joined(separator: " ")
                if risky(asked) || ProtectedGestures.permanentDeletion(asked) { return protectedError }
            }
        case .fill(let label, let text):
            if messaging { return .init(code: "messaging_read_only", message: "Messagerie : rien n'y est écrit.") }
            guard text.rangeOfCharacter(from: .newlines) == nil, text.rangeOfCharacter(from: .controlCharacters) == nil else {
                return .invalid("Une seule ligne : aucun retour à la ligne n'est tapé (il pourrait envoyer).")
            }
            guard text.count <= 1000 else { return .invalid("Texte trop long (1 000 caractères au plus).") }
            if let label, sensitive(words(label)) {
                return .init(code: "secure_field", message: "Champ de mot de passe, de code ou de carte : jamais rempli par une IA.")
            }
            if let control {
                let about = words([control.label, control.help, control.identifier].joined(separator: " "))
                if control.subrole == "AXSecureTextField" || sensitive(about) {
                    return .init(code: "secure_field", message: "Champ de mot de passe, de code ou de carte : jamais rempli par une IA.")
                }
                if ApplicationTargetResolver.protected(control.label) { return protectedError }
                // remplacer un texte déjà là (le corps d'une note, d'un document) le perdrait : seulement un champ vide,
                // ou une recherche
                let search = control.subrole == "AXSearchField" || about.contains(where: { $0.hasPrefix("recherch") || $0 == "search" })
                if !control.value.isEmpty, !search {
                    return .init(code: "field_not_empty", message: "Ce champ contient déjà du texte : il n'est jamais remplacé par une IA.")
                }
            }
        case .menu(let menu, let item):
            if risky(item) { return protectedError }
            let trash = DesktopControl(id: 0, role: "AXMenuItem", label: item, value: "", actions: [], editable: false, enabled: true)
            if ApplicationTargetResolver.protectedControl(trash) { return protectedError }
            let itemWords = " " + words(item).joined(separator: " ") + " "
            if neverMenuWords.contains(where: { itemWords.contains(" " + $0 + " ") }) || forbiddenMenus.contains(words(menu).joined(separator: " ")) {
                return .init(code: "menu_forbidden", message: "Quitter, tout fermer, couper, revenir en arrière, éjecter, redémarrer, éteindre, ou un menu de développement, de signets ou d'historique : jamais par une IA.")
            }
        case .open, .dismiss, .scrollDown, .scrollUp: break
        }
        return nil
    }

    /// Jamais pressées par une IA : elles ferment ou perdent le travail de la personne, ou touchent la machine.
    static let neverMenuWords = ["quitter", "quit", "fermer toutes", "close all", "fermer la session", "log out", "deconnexion",
                                 "redemarrer", "restart", "eteindre", "shut down", "forcer", "force quit", "couper", "cut",
                                 "revenir a", "revert", "ejecter", "eject", "suspendre", "sleep",
                                 // revue de sécurité du 04/12 : « Tout sélectionner » puis « Coller » remplacerait un document
                                 // (la garde du champ vide contournée) et viderait le presse-papiers dedans
                                 "coller", "paste", "tout selectionner", "select all", "annuler", "undo", "retablir", "redo",
                                 "remplacer", "transformations", "substitutions"]
    /// Des menus entiers hors d'atteinte : le code d'une page, les signets, l'historique, les services et les fenêtres
    /// (des titres de documents).
    static let forbiddenMenus: Set<String> = ["developpement", "develop", "developer", "debug", "debogage", "signets", "bookmarks",
                                              "favoris", "favorites", "historique", "history", "services", "fenetre", "window",
                                              "edition", "edit"]

    /// D35 : une commande de la barre des menus et son état, lus sans rien ouvrir.
    struct MenuEntry: Equatable, Sendable {
        let menu: String
        let name: String
        let enabled: Bool
        let checked: Bool
        let hasSubmenu: Bool
        /// Le menu qui porte le nom de l'app (À propos, Masquer, Réglages, Quitter…).
        let appMenu: Bool
        /// Le groupe de la commande dans son menu (entre deux séparateurs) : des choix cochés sont dans le même groupe.
        let group: Int

        init(menu: String, name: String, enabled: Bool = true, checked: Bool = false, hasSubmenu: Bool = false, appMenu: Bool = false, group: Int = 0) {
            self.menu = menu; self.name = name; self.enabled = enabled; self.checked = checked; self.hasSubmenu = hasSubmenu; self.appMenu = appMenu
            self.group = group
        }
    }

    /// Toutes les commandes directes des menus de l'app (menu Pomme exclu), avec leur état ; `only` : un seul menu (moins
    /// de lectures pendant le banc).
    static func menuEntries(bundleID: String, only: String? = nil) -> [MenuEntry] {
        guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return [] }
        let root = AXUIElementCreateApplication(running.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
            var value: AnyObject?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        guard let barValue = attribute(root, kAXMenuBarAttribute), CFGetTypeID(barValue) == AXUIElementGetTypeID() else { return [] }
        let bar = barValue as! AXUIElement
        var entries: [MenuEntry] = []
        for (index, barItem) in ((attribute(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? []).dropFirst().enumerated() {
            let menuName = ProtectedGestures.visible(attribute(barItem, kAXTitleAttribute) as? String ?? "")
            guard !menuName.isEmpty, only == nil || only == menuName else { continue }
            for menu in (attribute(barItem, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                var group = 0
                for item in (attribute(menu, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                    let name = ProtectedGestures.visible(attribute(item, kAXTitleAttribute) as? String ?? "")
                    guard !name.isEmpty else { group += 1; continue }   // un séparateur ouvre un nouveau groupe
                    let mark = attribute(item, kAXMenuItemMarkCharAttribute) as? String ?? ""
                    let submenu = !((attribute(item, kAXChildrenAttribute) as? [AXUIElement]) ?? []).isEmpty
                    entries.append(MenuEntry(menu: menuName, name: name, enabled: (attribute(item, kAXEnabledAttribute) as? Bool) ?? true,
                                             checked: !mark.isEmpty, hasSubmenu: submenu, appMenu: index == 0, group: group))
                }
            }
        }
        return entries
    }

    /// La commande `item` du menu `menu` de l'app (barre des menus, menu Pomme exclu, sans sous-menu), seule de son nom.
    static func menuItem(pid: pid_t, menu: String, item: String) -> Result<AXUIElement, AssistantBridgeError> {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.5)
        func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
            var value: AnyObject?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }
        func title(_ element: AXUIElement) -> String { ApplicationTargetResolver.normalized(ProtectedGestures.visible(attribute(element, kAXTitleAttribute) as? String ?? "")) }
        guard let barValue = attribute(root, kAXMenuBarAttribute), CFGetTypeID(barValue) == AXUIElementGetTypeID() else {
            return .failure(.init(code: "target_not_found", message: "Cette app n'a pas de barre des menus lisible."))
        }
        let bar = barValue as! AXUIElement
        let menus = ((attribute(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? []).dropFirst()
        let wantedMenu = ApplicationTargetResolver.normalized(ProtectedGestures.visible(menu))
        guard let barItem = menus.first(where: { title($0) == wantedMenu }) else {
            return .failure(.init(code: "target_not_found", message: "Aucun menu de ce nom dans cette app."))
        }
        let wantedItem = ApplicationTargetResolver.normalized(ProtectedGestures.visible(item))
        let entries = ((attribute(barItem, kAXChildrenAttribute) as? [AXUIElement]) ?? []).flatMap { (attribute($0, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
        let matches = entries.filter { title($0) == wantedItem }
        guard matches.count == 1 else {
            return .failure(matches.isEmpty ? .init(code: "target_not_found", message: "Aucune commande de ce nom dans ce menu.")
                                            : .init(code: "target_ambiguous", message: "Plusieurs commandes de ce nom dans ce menu."))
        }
        if (attribute(matches[0], kAXEnabledAttribute) as? Bool) == false {
            return .failure(.init(code: "menu_disabled", message: "Cette commande est grisée ici : rien n'a été fait."))
        }
        return .success(matches[0])
    }

    // MARK: La preuve

    /// Un vrai effet, pas un écran qui bouge tout seul (horloge, compteur, barre de progression) : la fenêtre a changé, le
    /// contrôle visé a changé d'état ou a disparu, ou au moins trois contrôles d'action sont apparus ou partis.
    static func meaningfulChange(from before: DesktopScene, to after: DesktopScene, target: DesktopControl?) -> Bool {
        if before.windowTitle != after.windowTitle || before.windowFrame != after.windowFrame { return true }
        if let target {
            let reference = ApplicationControlReference(target)
            guard let now = after.controls.first(where: reference.matches) else { return true }
            if now.selected != target.selected || now.expanded != target.expanded || now.value != target.value { return true }
        }
        let actionRoles: Set<String> = ["AXButton", "AXLink", "AXTab", "AXRadioButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton",
                                        "AXTextField", "AXTextArea", "AXComboBox"]
        func keys(_ scene: DesktopScene) -> Set<String> {
            Set(scene.controls.filter { actionRoles.contains($0.role) }.map { $0.role + "|" + ProtectedGestures.visible($0.label) })
        }
        return keys(before).symmetricDifference(keys(after)).count >= 3
    }

    /// L'état d'une fenêtre pour dire « remise comme avant » : titre, cadre, et chaque contrôle d'action, onglet, ligne ou
    /// cellule avec son nom, sa sélection et son ouverture (relecture à froid du 04/12 : « pas de changement important » ne
    /// suffisait pas — un tri, une sélection, une barre faite de lignes restaient changés).
    static func state(_ scene: DesktopScene) -> [String] {
        let roles: Set<String> = ["AXButton", "AXLink", "AXTab", "AXRadioButton", "AXCheckBox", "AXPopUpButton", "AXMenuButton",
                                  "AXTextField", "AXTextArea", "AXComboBox", "AXRow", "AXCell", "AXDisclosureTriangle", "AXSlider"]
        let controls = scene.controls.filter { roles.contains($0.role) }.map { c in
            [c.role, ProtectedGestures.visible(c.label), c.selected ? "s" : "", c.expanded == true ? "o" : "",
             ["AXCheckBox", "AXRadioButton", "AXSlider"].contains(c.role) ? c.value : ""].joined(separator: "|")
        }.sorted()
        return [scene.windowTitle, "\(scene.windowFrame ?? .zero)"] + controls
    }

    // MARK: L'exécution

    let app: MacApp
    private let runtime: DesktopRuntime
    /// D37 : demande le « oui » d'Alex à la voix (étape d'achat) ; absent = refus.
    var confirm: ((String) async -> Bool)?

    init(app: MacApp) {
        self.app = app
        runtime = DesktopRuntime(allowedBundleIDs: [app.bundleID])
    }

    /// La fenêtre active de l'app, lue sans la mettre devant.
    func observe() throws -> DesktopScene { try runtime.observe(bundleID: app.bundleID) }

    private func settled(after before: DesktopScene, target: DesktopControl?, scroll: Bool = false) async -> Bool {
        let scrolled = ApplicationTargetResolver.scrollFingerprint(before)
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(200))
            guard let scene = try? observe() else { continue }
            if scroll ? ApplicationTargetResolver.scrollFingerprint(scene) != scrolled : Self.meaningfulChange(from: before, to: scene, target: target) { return true }
        }
        return false
    }

    /// L'app est-elle devant, ou l'IA pilote-t-elle depuis sa propre fenêtre (alors l'app peut revenir devant) ? Une AUTRE
    /// app devant, c'est le choix de la personne : refus, aucune frappe ne lui est prise.
    private func ensureFront() async throws {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if front == app.bundleID { return }
        guard let front, DesktopRuntime.knownControllers.contains(front) else {
            throw AssistantBridgeError(code: "app_not_frontmost", message: "Une autre app est devant (ton choix) : rien n'est fait. Ouvre d'abord l'app (open).")
        }
        try await runtime.openApplication(app.bundleID)
    }

    func perform(_ gesture: Gesture, pinned: ApplicationControlReference? = nil) async -> Outcome {
        let name = ProtectedGestures.visible(app.name)
        let messaging = Self.isMessaging(app.bundleID)
        // les gardes qui ne demandent pas l'écran passent AVANT toute ouverture
        if let refusal = Self.refusal(for: gesture, control: nil, messaging: messaging) { return .refused(refusal.code, refusal.message) }
        do {
            if gesture == .open {
                try await runtime.openApplication(app.bundleID)
                let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == app.bundleID
                return .init(state: front ? "completed" : "unproven", proof: front, summary: front ? "\(name) est devant." : "\(name) n'est pas passée devant.")
            }
            try await ensureFront()
            var scene = try observe()
            switch gesture {
            case .click(let label):
                var control = try Self.target(label, pinned: pinned, in: scene, field: false).get()
                if let refusal = Self.refusal(for: gesture, control: control, scene: scene, messaging: messaging) { return .refused(refusal.code, refusal.message) }
                if let step = GuardRules.purchaseText(control, asked: label) {
                    guard let confirm, await confirm(GuardRules.purchaseQuestion(step, app: name)) else {
                        return .refused("purchase_needs_yes", "Étape d'achat : il faut le « oui » d'Alex à la voix ; rien n'a été ajouté au panier.")
                    }
                    // après le « oui » : relire la fenêtre et viser le même bouton dans cette lecture (une lecture = un geste)
                    try await ensureFront()
                    let fresh = try observe()
                    guard fresh.windowIdentity == scene.windowIdentity, let again = ApplicationMission.sameControl(control, in: fresh) else {
                        return .refused("screen_changed", "La fenêtre a changé pendant que je t'attendais : rien n'a été ajouté au panier.")
                    }
                    scene = fresh; control = again
                }
                try await runtime.press(controlID: control.id, in: scene)
                let proven = await settled(after: scene, target: control)
                return .init(state: proven ? "completed" : "unproven", proof: proven,
                             summary: proven ? "Clic fait dans \(name) : la fenêtre a changé." : "Clic fait dans \(name), sans effet prouvé.",
                             reason: proven ? nil : "effect_not_verified", clicked: control)
            case .fill(let label, let text):
                let field = try Self.target(label, pinned: pinned, in: scene, field: true).get()
                if let refusal = Self.refusal(for: gesture, control: field, scene: scene, messaging: messaging) { return .refused(refusal.code, refusal.message) }
                try runtime.setValue(text, controlID: field.id, in: scene)
                let reference = ApplicationControlReference(field)
                var written = false
                for _ in 0..<5 where !written {
                    try? await Task.sleep(for: .milliseconds(150))
                    if let fresh = try? observe(), let read = fresh.controls.first(where: reference.matches) { written = read.value == text }
                }
                return .init(state: written ? "completed" : "unproven", proof: written,
                             summary: written ? "Texte écrit et relu dans le champ de \(name)." : "Texte envoyé au champ de \(name), mais pas relu à l'identique.",
                             reason: written ? nil : "effect_not_verified", clicked: field)
            case .dismiss:
                // Bug d'Ana, 06/12 : une feuille « Enregistrer sous » ou « Ouvrir » ne reçoit pas Échap et bloquait l'app.
                // Feuille ouverte, sans menu ouvert dedans : appuyer sur SON Annuler (appui seul, jamais Enregistrer ni un clic
                // de secours), puis relire qu'elle a disparu. Sans Annuler lisible : Échap, comme avant.
                if let cancel = SheetCloser.target(scene) {
                    try await runtime.pressAXOnly(controlID: cancel.id, in: scene)
                    switch await SheetCloser.confirm(after: scene, observe: { try self.observe() }) {
                    case .closed(let stillOpen):
                        return .init(state: "completed", proof: true,
                                     summary: stillOpen ? "Feuille du dessus refermée dans \(name) (« \(cancel.label) ») ; une autre feuille reste ouverte."
                                                        : "Feuille refermée dans \(name) (« \(cancel.label) »), sans rien enregistrer ni ouvrir.")
                    case .appWithoutWindow:
                        return .init(state: "completed", proof: true, summary: "Feuille refermée dans \(name) (« \(cancel.label) ») ; l'app n'a plus de fenêtre ouverte.")
                    case .stillOpen:
                        return .init(state: "failed", proof: false, summary: "« \(cancel.label) » pressé dans \(name), mais la feuille est toujours ouverte.", reason: "sheet_still_open")
                    }
                }
                try runtime.key(53, in: scene)
                let proven = await settled(after: scene, target: nil)
                if scene.sheetOpen, !SheetCloser.menuOpen(scene), !proven {
                    return .init(state: "failed", proof: false, summary: "Une feuille est ouverte dans \(name) : aucun bouton Annuler lisible, et Échap ne l'a pas refermée.",
                                 reason: "sheet_still_open")
                }
                return .init(state: proven ? "completed" : "unproven", proof: proven,
                             summary: proven ? "Échap : quelque chose s'est refermé dans \(name)." : "Échap envoyé dans \(name) ; rien ne s'est refermé.",
                             reason: proven ? nil : "nothing_to_close")
            case .scrollDown, .scrollUp:
                try runtime.key(gesture == .scrollDown ? 121 : 116, in: scene)
                let proven = await settled(after: scene, target: nil, scroll: true)
                return .init(state: proven ? "completed" : "unproven", proof: proven,
                             summary: proven ? "La fenêtre de \(name) a défilé." : "Rien n'a défilé dans \(name).", reason: proven ? nil : "nothing_moved")
            case .menu(let menu, let item):
                guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first else {
                    return .refused("app_not_running", "\(name) ne tourne pas.")
                }
                // D37 : une étape d'achat par une commande de menu attend aussi le « oui » (revue de sécurité du 06/12)
                if GuardRules.isPurchaseStep(item) {
                    guard let confirm, await confirm(GuardRules.purchaseQuestion(item, app: name)) else {
                        return .refused("purchase_needs_yes", "Étape d'achat : il faut le « oui » d'Alex à la voix ; rien n'a été ajouté au panier.")
                    }
                }
                let element = try Self.menuItem(pid: running.processIdentifier, menu: menu, item: item).get()
                guard AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else { throw DesktopRuntimeError.unsupported }
                let proven = await settled(after: scene, target: nil)
                return .init(state: proven ? "completed" : "unproven", proof: proven,
                             summary: proven ? "Commande de menu pressée dans \(name) : la fenêtre a changé." : "Commande de menu pressée dans \(name), sans effet prouvé.",
                             reason: proven ? nil : "effect_not_verified")
            case .open:
                return .init(state: "completed", proof: true, summary: "\(name) est devant.")
            }
        } catch let error as AssistantBridgeError {
            return .refused(error.code, error.message)
        } catch {
            let message = error.localizedDescription
            return .init(state: "failed", proof: false, summary: message, reason: AssistantCoordinator.reasonCode(message))
        }
    }
}

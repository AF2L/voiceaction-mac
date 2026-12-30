//
//  DiscoveryBench.swift
//  VoiceAction
//
//  D35 (décision d'Alex du 04/12/2026, « Oui, construis ») : le banc découverte. Lancé par Alex (« Explorer avec Ana »,
//  ou sa voix relayée par Ana pendant qu'il est là), il essaie un par un les gestes SANS RISQUE d'une app, regarde l'effet,
//  remet l'app EXACTEMENT comme avant après chaque geste (sinon il s'arrête), range chaque geste prouvé « sûr » dans la
//  liste de l'app — Ana le lit dans la minute — et écrit un rapport. Aucune intelligence ici : quatre sortes de gestes,
//  toujours défaits.
//    • une bascule de menu (« Afficher X » ↔ « Masquer X », « Zoom avant » ↔ « Zoom arrière ») : défaite par son contraire ;
//    • un choix coché (« Scientifique » dans Présentation), dans le même groupe qu'une coche : défait en recochant l'ancien ;
//    • une commande qui ouvre une fenêtre (« Imprimer… ») : refermée par Échap ;
//    • un onglet de la fenêtre : défait en revenant à l'onglet d'avant.
//  Jamais : une messagerie, le menu de l'app, Aide, Édition, Format, Fenêtre, les menus personnels (profils, comptes,
//  historique, signets), ce qui crée, importe, épingle, verrouille, recharge, marque, déconnecte ou passe en plein écran,
//  une commande retirée par Alex, et tout ce que les gardes des bras refusent. Relecture à froid du 04/12 (17 h) : chaque
//  règle ci-dessus répond à un trou trouvé.
//

import AppKit

@MainActor
struct DiscoveryBench {
    /// Ce que le banc voit et fait : les vrais bras dans l'app, ou des doublures dans les tests.
    struct Environment {
        var perform: (AnyAppArms.Gesture, ApplicationControlReference?) async -> AnyAppArms.Outcome
        var observe: () throws -> DesktopScene
        /// Les commandes de la barre des menus avec leur état ; un nom de menu : celui-là seulement.
        var menus: (String?) -> [AnyAppArms.MenuEntry]
        /// Pourquoi s'arrêter maintenant (« stop », une autre app devant, la personne a tapé ou cliqué), ou rien.
        var interruption: () -> String?
        var now: () -> Date = { Date() }
    }

    struct Report: Sendable {
        var app: String
        var started: Date
        var seconds = 0
        var tried = 0
        var proven: [String] = []
        var unproven: [String] = []
        var skipped = 0
        var restored = true
        var stoppedBecause: String?
        /// Ce qui différait encore quand un geste n'a pas pu être défait (pour comprendre, dans le rapport privé).
        var differences: [String] = []

        var summary: String {
            "\(app) : \(proven.count) gestes prouvés et rangés « sûrs », \(unproven.count) sans effet prouvé, \(skipped) laissés de côté"
                + (restored ? "" : " ; l'app n'a pas pu être remise comme avant") + (stoppedBecause.map { " ; arrêt : \($0)" } ?? "") + "."
        }
        func text() -> String {
            let format = DateFormatter(); format.locale = Locale(identifier: "fr_FR"); format.dateFormat = "dd/MM/yyyy à HH:mm"
            var lines = ["Banc découverte — \(app)", "Lancé le \(format.string(from: started)), \(seconds) s.", "",
                         "gestes essayés : \(tried)", "gestes prouvés : \(proven.count)", "remise comme avant : \(restored ? "oui" : "non")"]
            if let stoppedBecause { lines.append("arrêt : \(stoppedBecause)") }
            if !differences.isEmpty { lines += ["", "ENCORE DIFFÉRENT"] + differences.map { "  ≠ " + $0 } }
            if !proven.isEmpty { lines += ["", "PROUVÉS (rangés « sûrs », Ana les a dans la minute)"] + proven.map { "  ✓ " + $0 } }
            if !unproven.isEmpty { lines += ["", "SANS EFFET PROUVÉ"] + unproven.map { "  · " + $0 } }
            lines += ["", "Jamais essayé : messagerie, menu de l'app, Aide, Édition, Format, Fenêtre, menus personnels, créer, importer,",
                      "épingler, recharger, se déconnecter, plein écran, envoyer, payer, supprimer, fermer, quitter."]
            lines.append(restored ? "Chaque geste essayé a été défait et vérifié avant le suivant."
                                  : "ATTENTION : le dernier geste n'a pas pu être défait ; regarde l'app.")
            return lines.joined(separator: "\n") + "\n"
        }
    }

    let app: MacApp
    let store: ActionListStore
    let environment: Environment
    var isPersonal: (String) -> Bool = { _ in false }
    var budget = 25
    var timeLimit: TimeInterval = 180

    // MARK: Les gestes sans risque

    static let neverMenus: Set<String> = AnyAppArms.forbiddenMenus.union(["aide", "help", "format"])
    static let neverWords = ["nouveau", "nouvelle", "nouvel", "new", "creer", "create", "dupliquer", "duplicate", "importer", "import",
                             "epingler", "pin", "verrouiller", "lock", "plein ecran", "full screen", "fermer", "close", "masquer les autres",
                             "hide others", "tout afficher", "show all", "recharger", "reload", "actualiser", "refresh", "marquer", "mark",
                             "pivoter", "rotate", "deconnecter", "sign out", "log out", "profil", "profile", "compte", "account"]
    static let togglePairs: [(String, String)] = [("afficher ", "masquer "), ("show ", "hide "), ("zoom avant", "zoom arriere"),
                                                 ("zoom in", "zoom out"), ("agrandir le texte", "reduire le texte"), ("make text bigger", "make text smaller")]
    /// « Afficher dans le Finder », « Show in Finder » : une autre app, pas une bascule.
    static let elsewhereWords = ["dans", "in", "avec", "with", "sur", "on", "par", "via"]

    enum Kind: Equatable { case toggle(counterpart: String), choice, dialog }

    static func words(_ text: String) -> String { AnyAppArms.words(text).joined(separator: " ") }

    /// Les menus personnels écartés comme dans les fiches (profils, comptes, historique, signets, fenêtres ouvertes, noms
    /// d'éléments entre guillemets ou de fichiers).
    static func withoutPersonal(_ entries: [AnyAppArms.MenuEntry]) -> [AnyAppArms.MenuEntry] {
        let kept = MacAppExplorer.withoutPersonalItems(entries.map { .init(menu: $0.menu, name: $0.name, enabled: $0.enabled, shortcut: "") })
        let keys = Set(kept.map { $0.menu + "|" + $0.name })
        return entries.filter { keys.contains($0.menu + "|" + $0.name) }
    }

    /// La sorte d'une commande de menu, ou rien si elle n'est pas sans risque.
    static func kind(of entry: AnyAppArms.MenuEntry, in all: [AnyAppArms.MenuEntry]) -> Kind? {
        let menu = words(entry.menu), name = words(entry.name)
        guard entry.enabled, !entry.appMenu, !entry.hasSubmenu, !neverMenus.contains(menu),
              !neverWords.contains(where: { (" " + name + " ").contains(" " + $0 + " ") }),
              AnyAppArms.refusal(for: .menu(entry.menu, item: entry.name), control: nil) == nil else { return nil }
        if entry.name.hasSuffix("…") || entry.name.hasSuffix("...") { return .dialog }
        for (a, b) in togglePairs {
            for (from, to) in [(a, b), (b, a)] where name.hasPrefix(from) {
                let rest = String(name.dropFirst(from.count))
                if elsewhereWords.contains(where: { (" " + rest + " ").contains(" " + $0 + " ") }) { return nil }
                return .toggle(counterpart: to + rest)
            }
        }
        // un choix : dans le MÊME groupe (entre deux séparateurs) qu'une commande cochée
        if !entry.checked, all.contains(where: { $0.menu == entry.menu && $0.group == entry.group && $0.checked }) { return .choice }
        return nil
    }

    // MARK: Le banc

    func run() async -> Report {
        var report = Report(app: ProtectedGestures.visible(app.name), started: environment.now())
        func finished() -> Report {
            report.seconds = Int(environment.now().timeIntervalSince(report.started))
            return report
        }
        // une messagerie n'est jamais mise devant : une discussion affichée serait marquée comme lue
        if AnyAppArms.isMessaging(app.bundleID) || LearningCategory.menusOnlyApps.contains(app.bundleID) {
            report.stoppedBecause = "messagerie : le banc ne la met jamais devant"
            return finished()
        }
        let opened = await environment.perform(.open, nil)
        guard opened.state != "refused" else {
            report.stoppedBecause = "l'app n'a pas pu être ouverte (\(opened.reason ?? "refus"))"
            return finished()
        }
        // essai réel du 04/12 : juste après l'ouverture, les menus ne sont pas encore prêts ; attendre deux lectures pareilles
        var settled = environment.menus(nil)
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(200))
            let again = environment.menus(nil)
            if again == settled, !again.isEmpty { break }
            settled = again
        }
        let deadline = environment.now().addingTimeInterval(timeLimit)
        func mayGoOn() -> Bool {
            if let why = environment.interruption() { report.stoppedBecause = why; return false }
            if environment.now() > deadline { report.stoppedBecause = "temps écoulé"; return false }
            if report.tried >= budget { report.stoppedBecause = "nombre de gestes atteint"; return false }
            return true
        }
        let removed = removedByHand()

        // 1. les commandes de menu sans risque
        let entries = Self.withoutPersonal(environment.menus(nil))
        for entry in entries {
            guard let kind = Self.kind(of: entry, in: entries),
                  !removed.contains(ActionListBuilder.identifier("menu", entry.menu + " " + entry.name)) else { report.skipped += 1; continue }
            guard mayGoOn() else { break }
            guard let before = try? environment.observe() else { report.stoppedBecause = "fenêtre illisible"; break }
            let menuBefore = environment.menus(entry.menu)
            report.tried += 1
            let pressed = await environment.perform(.menu(entry.menu, item: entry.name), nil)
            if pressed.state == "refused" { report.skipped += 1; report.tried -= 1; continue }
            let menuAfter = environment.menus(entry.menu)
            let marksMoved = Self.marks(menuAfter) != Self.marks(menuBefore)
            let swapped = Self.titleSwapped(entry, kind: kind, now: menuAfter)
            var effect = pressed.proof || marksMoved || swapped
            var counterpartName: String?
            // défaire selon la sorte, puis vérifier que l'app est EXACTEMENT comme avant
            switch kind {
            case .toggle(let counterpart):
                if let opposite = menuAfter.first(where: { Self.words($0.name) == counterpart && $0.enabled }), swapped {
                    let undone = await environment.perform(.menu(opposite.menu, item: opposite.name), nil)
                    if undone.state != "refused" { counterpartName = opposite.name }
                } else if pressed.proof {
                    // le nom du menu n'est pas encore à jour (il l'est à la prochaine validation) : la même commande
                    // rebascule ; la vérification qui suit dit si l'app est bien comme avant
                    _ = await environment.perform(.menu(entry.menu, item: entry.name), nil)
                } else {
                    effect = false   // rien n'a bougé : rien à défaire
                }
            case .dialog:
                _ = await environment.perform(.dismiss, nil)
            case .choice:
                // essai réel du 04/12 (Calculette) : les coches d'un menu fermé ne sont mises à jour qu'à sa prochaine
                // validation — lues juste après le geste, elles mentent. On recoche TOUJOURS celle d'avant (lue avant le
                // geste, fiable), dans le même groupe ; la vérification qui suit dit si l'app est bien comme avant.
                let pressedKey = Self.key(entry)
                if let previous = menuBefore.first(where: { $0.checked && $0.group == entry.group && Self.key($0) != pressedKey }) {
                    _ = await environment.perform(.menu(previous.menu, item: previous.name), nil)
                } else {
                    _ = await environment.perform(.dismiss, nil)
                }
            }
            var restored = await isRestored(before, menu: entry.menu, marks: Self.marks(menuBefore))
            if !restored { _ = await environment.perform(.dismiss, nil); restored = await isRestored(before, menu: entry.menu, marks: Self.marks(menuBefore)) }
            let shown = "\(entry.name) (menu \(entry.menu))"
            guard restored else {
                report.restored = false
                report.differences = differences(before)
                report.stoppedBecause = "« \(shown) » n'a pas pu être défait : le banc s'arrête pour ne rien abîmer"
                break
            }
            if effect {
                report.proven.append(shown)
                record(menu: entry.menu, name: entry.name)
                // le contraire, pressé pour défaire, est prouvé lui aussi (son nom tel qu'affiché à l'écran)
                if let counterpartName {
                    report.proven.append("\(counterpartName) (menu \(entry.menu))")
                    record(menu: entry.menu, name: counterpartName)
                }
            } else { report.unproven.append(shown) }
        }

        // 2. les onglets de la fenêtre
        if report.stoppedBecause == nil, let scene = try? environment.observe() {
            let tabs = MacAppExplorer.tabs(in: scene)
            if let original = tabs.first(where: \.selected) {
                for (index, tab) in tabs.enumerated() where !tab.selected {
                    guard mayGoOn(), let before = try? environment.observe() else { break }
                    report.tried += 1
                    let clicked = await environment.perform(.click(nil), ApplicationControlReference(tab))
                    if clicked.state == "refused" { report.skipped += 1; report.tried -= 1; continue }
                    // revenir à l'onglet d'avant (relu : son cadre a pu bouger)
                    if let fresh = try? environment.observe(),
                       let back = MacAppExplorer.tabs(in: fresh).first(where: { ProtectedGestures.visible($0.label) == ProtectedGestures.visible(original.label) }) {
                        _ = await environment.perform(.click(nil), ApplicationControlReference(back))
                    }
                    let restored = await isRestored(before, menu: nil, marks: [:])
                    let shown = "onglet " + MacAppExplorer.tabName(ProtectedGestures.visible(tab.label), index: index)
                    guard restored else {
                        report.restored = false
                        report.stoppedBecause = "« \(shown) » n'a pas pu être défait : le banc s'arrête pour ne rien abîmer"
                        break
                    }
                    if clicked.proof {
                        report.proven.append(shown)
                        ActionListBuilder.learnFromProvenClick(control: tab, app: app, store: store, isPersonal: isPersonal, now: environment.now())
                    } else { report.unproven.append(shown) }
                }
            }
        }
        return finished()
    }

    // MARK: Le rapport

    static let finished = Notification.Name("VoiceActionDiscoveryFinished")

    /// Le rapport, dans le dossier Apprentissage (lisible par la personne seule).
    @discardableResult
    static func save(_ report: Report, app: MacApp, folder: URL = LearningStore.defaultFolder.appendingPathComponent("rapports", isDirectory: true)) -> URL? {
        let stamp = DateFormatter(); stamp.dateFormat = "yyyyMMdd-HHmmss"
        let url = folder.appendingPathComponent("decouverte-\(ActionListStore.slug(bundle: app.bundleID))-\(stamp.string(from: report.started)).txt")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try Data(report.text().utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url
        } catch { return nil }
    }

    // MARK: Les aides

    static func key(_ entry: AnyAppArms.MenuEntry) -> String { words(entry.menu) + "|" + words(entry.name) }
    static func marks(_ entries: [AnyAppArms.MenuEntry]) -> [String: Bool] {
        Dictionary(entries.map { (key($0), $0.checked) }, uniquingKeysWith: { first, _ in first })
    }
    /// Une bascule a changé de nom (« Afficher la barre » devenue « Masquer la barre ») : c'est un effet.
    static func titleSwapped(_ entry: AnyAppArms.MenuEntry, kind: Kind, now: [AnyAppArms.MenuEntry]) -> Bool {
        guard case .toggle(let counterpart) = kind else { return false }
        return now.contains { $0.menu == entry.menu && words($0.name) == counterpart } && !now.contains { $0.menu == entry.menu && words($0.name) == words(entry.name) }
    }

    /// Les commandes que la personne a retirées à la main (ou que leurs échecs ont écartées) : jamais pressées.
    private func removedByHand() -> Set<String> {
        Set((store.load(ActionListStore.slug(bundle: app.bundleID))?.actions ?? []).filter { $0.etat == .ecartee }.map(\.id))
    }

    /// Ce qui diffère encore entre deux états (au plus 6 lignes).
    func differences(_ before: DesktopScene) -> [String] {
        guard let now = try? environment.observe() else { return ["fenêtre illisible"] }
        let a = AnyAppArms.state(before), b = AnyAppArms.state(now)
        var out: [String] = []
        if a.first != b.first { out.append("titre : « \(a.first ?? "") » → « \(b.first ?? "") »") }
        if a.dropFirst().first != b.dropFirst().first { out.append("cadre : \(a.dropFirst().first ?? "") → \(b.dropFirst().first ?? "")") }
        let gone = Set(a.dropFirst(2)).subtracting(b.dropFirst(2)), new = Set(b.dropFirst(2)).subtracting(a.dropFirst(2))
        out += gone.sorted().prefix(3).map { "parti : " + String($0.prefix(80)) } + new.sorted().prefix(3).map { "venu : " + String($0.prefix(80)) }
        return out
    }

    /// L'app est-elle EXACTEMENT comme avant ? Le titre, le cadre, chaque contrôle avec sa sélection, et les coches du menu.
    /// Jusqu'à 2 secondes : une fenêtre qui change de taille s'anime.
    private func isRestored(_ before: DesktopScene, menu: String?, marks: [String: Bool]) async -> Bool {
        let wanted = AnyAppArms.state(before)
        for _ in 0..<14 {
            let sameMarks = menu.map { name in
                let now = Self.marks(environment.menus(name))
                return marks.allSatisfy { now[$0.key] == nil || now[$0.key] == $0.value }
            } ?? true
            if let now = try? environment.observe(), AnyAppArms.state(now) == wanted, sameMarks { return true }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return false
    }

    /// Un geste de menu prouvé : sa ligne dans la liste de l'app passe « sûre » (créée si elle n'y était pas encore).
    private func record(menu: String, name: String) {
        guard !isPersonal(name), !isPersonal(menu) else { return }
        let slug = ActionListStore.slug(bundle: app.bundleID)
        let id = ActionListBuilder.identifier("menu", menu + " " + name)
        var file = store.load(slug) ?? ActionListFile(app: .init(nom: ProtectedGestures.visible(app.name), bundle: app.bundleID, adresse: nil),
                                                      miseAJour: environment.now(), actions: [])
        if let index = file.actions.firstIndex(where: { $0.id == id }) {
            file.actions[index].reussites += 1
            file.actions[index].derniereReussite = environment.now()
            file.actions[index].settle()
        } else {
            file.actions.append(PossibleAction(id: id, nom: "\(name) (menu \(menu))",
                                               etapes: [.init(action: "menu", cible: .init(nom: name, role: "AXMenuItem"), menu: menu)],
                                               reussites: 1, derniereReussite: environment.now(), source: .menu))
        }
        file.miseAJour = environment.now()
        try? store.save(file, as: slug)
    }
}

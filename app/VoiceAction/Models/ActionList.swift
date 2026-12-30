//
//  ActionList.swift
//  VoiceAction
//
//  La liste des actions possibles par app et par site (D33, décision d'Alex du 04/12/2026, menu « Dans VoiceAction »).
//  VoiceAction est SEULE à l'écrire : commandes des menus lues sans rien ouvrir, gestes prouvés par ses explorations et
//  par la mémoire du pilote, recettes relevées dans les vraies apps. Ana la lit et ne propose que ce qui y figure ; ses
//  découvertes arrivent par la porte (`propose_action`) « à confirmer ». Alex retire une action à la main.
//  Format v1, convenu avec la session d'Ana : un fichier JSON par app ou site, plus `index.json`.
//  Jamais dans un fichier : un nom de personne, de document ou de dossier (paramètres `{personne}`, `{texte}`), payer,
//  donner un accès, supprimer pour de bon.
//

import Foundation

// MARK: - Le format (v1)

enum ActionState: String, Codable, CaseIterable, Sendable {
    case sure, aConfirmer = "a_confirmer", protegee, ecartee

    var title: String {
        switch self { case .sure: "sûre"; case .aConfirmer: "à confirmer"; case .protegee: "protégée"; case .ecartee: "écartée" }
    }
    var order: Int {
        switch self { case .sure: 0; case .aConfirmer: 1; case .protegee: 2; case .ecartee: 3 }
    }
}

enum ActionSource: String, Codable, Sendable {
    /// exploration : un geste réussi pendant une campagne ; menu : une commande lue dans les menus, pas essayée ;
    /// memoire : un clic prouvé par la mémoire du pilote ; recette : une suite écrite d'après les vrais libellés ;
    /// proposition_ana : proposée par Ana par la porte.
    case exploration, banc, memoire, menu, recette, propositionAna = "proposition_ana", alex
}

/// Une étape = un geste de la porte, tel que `act` le reçoit (avec `cible.nom` comme `label`).
struct ActionStep: Codable, Equatable, Sendable {
    struct Target: Codable, Equatable, Sendable {
        var nom: String
        var role: String?
    }
    var action: String
    var cible: Target?
    var texte: String?
    /// Une seule condition de la porte : url_contains, title_contains, text_visible, control_visible, control_gone.
    var expect: [String: String]?
    /// Pour une étape « menu » : le menu de la barre (« Présentation ») ; la commande est `cible.nom`.
    var menu: String?

    init(action: String, cible: Target? = nil, texte: String? = nil, expect: [String: String]? = nil, menu: String? = nil) {
        self.action = action; self.cible = cible; self.texte = texte; self.expect = expect; self.menu = menu
    }
}

struct PossibleAction: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var nom: String
    var etat: ActionState
    /// envoyer, appeler, partager ou supprimer ; absent : rien de protégé.
    var famille: String?
    var parametres: [String]
    var etapes: [ActionStep]
    var reussites: Int
    var echecs: Int
    var derniereReussite: Date?
    var source: ActionSource
    var raccourci: String?
    /// Retirée à la main par la personne : reste écartée, même si elle réussit encore, tant qu'elle ne la remet pas.
    var retireeALaMain: Bool?

    enum CodingKeys: String, CodingKey {
        case id, nom, etat, famille, parametres, etapes, reussites, echecs, source, raccourci
        case derniereReussite = "derniere_reussite", retireeALaMain = "retiree_a_la_main"
    }

    init(id: String, nom: String, famille: String? = nil, parametres: [String] = [], etapes: [ActionStep], reussites: Int = 0,
         echecs: Int = 0, derniereReussite: Date? = nil, source: ActionSource, raccourci: String? = nil) {
        self.id = id; self.nom = nom; self.etat = .aConfirmer; self.famille = famille; self.parametres = parametres
        self.etapes = etapes; self.reussites = reussites; self.echecs = echecs; self.derniereReussite = derniereReussite
        self.source = source; self.raccourci = raccourci; self.retireeALaMain = nil
        settle()
    }

    /// L'état découle des faits, toujours dans cet ordre : retirée à la main → écartée ; famille protégée → protégée ;
    /// deux échecs de plus que de réussites → écartée ; au moins une réussite prouvée → sûre ; sinon à confirmer.
    mutating func settle() {
        if retireeALaMain == true { etat = .ecartee }
        else if famille != nil { etat = .protegee }
        else if echecs >= reussites + 2 { etat = .ecartee }
        else if reussites > 0 { etat = .sure }
        else { etat = .aConfirmer }
    }
}

struct ActionListFile: Codable, Equatable, Sendable {
    struct App: Codable, Equatable, Sendable {
        var nom: String
        var bundle: String?
        var adresse: String?
    }
    var version = 1
    var app: App
    var miseAJour: Date
    var actions: [PossibleAction]

    enum CodingKeys: String, CodingKey { case version, app, actions, miseAJour = "mis_a_jour" }
}

// MARK: - Ce qui est protégé, ce qui n'entre jamais

enum ActionClassifier {
    enum Verdict: Equatable { case free, protected(String), forbidden }

    static func familyName(_ family: ProtectedFamily) -> String? {
        switch family { case .send: "envoyer"; case .call: "appeler"; case .share: "partager"; case .delete: "supprimer"; case .pay, .access: nil }
    }

    /// Tous les libellés d'une action (son nom, ses cibles) : payer, donner un accès ou supprimer pour de bon → jamais
    /// dans la liste ; envoyer, appeler, partager, supprimer (corbeille) → protégée.
    static func verdict(_ labels: [String]) -> Verdict {
        var families = Set<ProtectedFamily>()
        for label in labels { families.formUnion(ProtectedGestures.families(in: label)) }
        guard !families.isEmpty else { return .free }
        if families.contains(.pay) || families.contains(.access) { return .forbidden }
        if families.contains(.delete), labels.contains(where: { ProtectedGestures.permanentDeletion($0) }) { return .forbidden }
        for family in [ProtectedFamily.send, .call, .share, .delete] where families.contains(family) {
            if let name = familyName(family) { return .protected(name) }
        }
        return .forbidden
    }

    /// Les libellés à juger pour une action : son nom et le nom de chaque cible.
    static func labels(of action: PossibleAction) -> [String] {
        [action.nom] + action.etapes.compactMap { $0.cible?.nom }
    }
}

// MARK: - Les paramètres

enum ActionParameters {
    /// Les seuls paramètres admis : une personne, un texte, une recherche.
    static let allowed = ["personne", "texte", "recherche"]

    static func placeholders(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\{([a-z_]{1,20})\}"#) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }

    /// Tous les paramètres qu'une suite d'étapes utilise.
    static func used(in steps: [ActionStep]) -> Set<String> {
        var found = Set<String>()
        for step in steps {
            for text in [step.cible?.nom, step.texte].compactMap({ $0 }) + Array((step.expect ?? [:]).values) {
                found.formUnion(placeholders(in: text))
            }
        }
        return found
    }

    static func fill(_ text: String, with values: [String: String]) -> String {
        var result = text
        for (name, value) in values { result = result.replacingOccurrences(of: "{\(name)}", with: value) }
        return result
    }
}

// MARK: - Le rangement (dossier privé, un fichier par app ou site)

struct ActionListStore: Sendable {
    let folder: URL

    /// Les vraies listes, celles que lit Ana.
    static var realFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/VoiceAction/actions")
    }
    /// Sous les tests, jamais les vraies listes : un dossier d'essai, neuf à chaque lancement. Le 31/12/2026, un test qui
    /// oubliait de donner son dossier avait rangé une fausse action « sûre » dans la vraie liste de Notes.
    static var defaultFolder: URL { RunContext.underTests ? testFolder : realFolder }
    private static let testFolder = FileManager.default.temporaryDirectory
        .appendingPathComponent("VoiceAction-actions-tests-\(UUID().uuidString)", isDirectory: true)

    init(folder: URL = ActionListStore.defaultFolder) { self.folder = folder }

    /// Le nom de fichier d'une app ou d'un site : celui des fiches d'apprentissage (« app-net-whatsapp-whatsapp »).
    static func slug(for target: LearningTarget) -> String { LearningStore.slug(target.id) }
    static func slug(bundle: String) -> String { LearningStore.slug("app:" + bundle) }

    /// Un nom de fichier venu de la porte : lettres minuscules, chiffres et tirets seulement (jamais un chemin).
    static func isValidSlug(_ slug: String) -> Bool {
        !slug.isEmpty && slug.count <= 120 && slug != "index" && slug.unicodeScalars.allSatisfy { (97...122).contains($0.value) || (48...57).contains($0.value) || $0 == "-" }
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    func url(_ slug: String) -> URL { folder.appendingPathComponent(slug + ".json") }
    var indexURL: URL { folder.appendingPathComponent("index.json") }

    func load(_ slug: String) -> ActionListFile? {
        guard Self.isValidSlug(slug), let data = FileManager.default.contents(atPath: url(slug).path) else { return nil }
        return try? Self.decoder().decode(ActionListFile.self, from: data)
    }

    /// Toutes les listes, rangées par nom d'app.
    func lists() -> [(slug: String, file: ActionListFile)] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".json") && $0 != "index.json" }
            .compactMap { name -> (String, ActionListFile)? in
                let slug = String(name.dropLast(5))
                return load(slug).map { (slug, $0) }
            }
            .sorted { $0.1.app.nom.localizedCaseInsensitiveCompare($1.1.app.nom) == .orderedAscending }
    }

    /// Réécrit la liste d'une app (d'un coup, lisible par la personne seule), puis l'index.
    func save(_ file: ActionListFile, as slug: String) throws {
        guard Self.isValidSlug(slug) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try AllowedContactsStore.writePrivately(try Self.encoder().encode(file) + Data("\n".utf8), to: url(slug))
        try writeIndex()
    }

    /// Retire la liste d'une app (règles uniques : une app jamais pilotée n'a pas de liste), puis réécrit l'index.
    func remove(_ slug: String) throws {
        guard Self.isValidSlug(slug) else { return }
        try? FileManager.default.removeItem(at: url(slug))
        try writeIndex()
    }

    /// L'index que lit Ana : chaque app, son fichier, ses nombres d'actions par état.
    func writeIndex() throws {
        struct Entry: Encodable {
            let slug: String, nom: String, bundle: String?, adresse: String?
            let actions: Int, sures: Int, aConfirmer: Int, protegees: Int, ecartees: Int, miseAJour: Date
            enum CodingKeys: String, CodingKey {
                case slug, nom, bundle, adresse, actions, sures, protegees, ecartees
                case aConfirmer = "a_confirmer", miseAJour = "mis_a_jour"
            }
        }
        struct Index: Encodable {
            let version = 1, miseAJour: Date, apps: [Entry]
            enum CodingKeys: String, CodingKey { case version, apps, miseAJour = "mis_a_jour" }
        }
        let entries = lists().map { slug, file in
            Entry(slug: slug, nom: file.app.nom, bundle: file.app.bundle, adresse: file.app.adresse, actions: file.actions.count,
                  sures: file.actions.filter { $0.etat == .sure }.count, aConfirmer: file.actions.filter { $0.etat == .aConfirmer }.count,
                  protegees: file.actions.filter { $0.etat == .protegee }.count, ecartees: file.actions.filter { $0.etat == .ecartee }.count,
                  miseAJour: file.miseAJour)
        }
        try AllowedContactsStore.writePrivately(try Self.encoder().encode(Index(miseAJour: Date(), apps: entries)) + Data("\n".utf8), to: indexURL)
    }

    /// La personne retire (ou remet) une action à la main, depuis la fenêtre.
    @discardableResult
    func setRemoved(_ removed: Bool, id: String, in slug: String) throws -> PossibleAction? {
        guard var file = load(slug), let index = file.actions.firstIndex(where: { $0.id == id }) else { return nil }
        file.actions[index].retireeALaMain = removed ? true : nil
        // remettre une action, c'est aussi lui rendre sa chance : ses échecs passés sont oubliés
        if !removed { file.actions[index].echecs = 0 }
        file.actions[index].settle()
        file.miseAJour = Date()
        try save(file, as: slug)
        return file.actions[index]
    }

    /// VoiceAction a rejoué l'action elle-même : une réussite prouvée, ou un échec.
    @discardableResult
    func record(success: Bool, id: String, in slug: String, at date: Date = Date()) throws -> PossibleAction? {
        guard var file = load(slug), let index = file.actions.firstIndex(where: { $0.id == id }) else { return nil }
        if success { file.actions[index].reussites += 1; file.actions[index].derniereReussite = date }
        else { file.actions[index].echecs += 1 }
        file.actions[index].settle()
        file.miseAJour = date
        try save(file, as: slug)
        return file.actions[index]
    }
}

// MARK: - Le remplissage

/// Un clic appris par la mémoire du pilote (`ApplicationTargetMemory`), réduit à ce qui sert ici.
struct LearnedClick: Equatable, Sendable {
    let bundle: String
    let label: String
    let role: String
    let effect: String
    let successes: Int
    let failures: Int
    let usable: Bool
    let updated: Date
    /// La page où le clic a été appris (sites), sinon rien.
    var page: String? = nil
}

@MainActor
enum ActionListBuilder {
    static let whatsappBundle = SupportedApplication.whatsapp.bundleID

    /// Boutons qui ne veulent rien dire hors de leur fenêtre : jamais une action à part.
    static let contextual: Set<String> = ["annuler", "ok", "fermer", "retour", "precedent", "terminer", "termine", "valider",
                                          "cancel", "close", "back", "done", "vous", "you", "oui", "non", "yes", "no"]

    /// Un identifiant stable et lisible : « menu-fichier-nouvelle-discussion ».
    static func identifier(_ prefix: String, _ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR")).lowercased()
        let ascii = String(folded.unicodeScalars.map { (97...122).contains($0.value) || (48...57).contains($0.value) ? Character($0) : "-" })
        let words = ascii.split(separator: "-").joined(separator: "-")
        return prefix + "-" + String(words.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// Un libellé de WhatsApp sans ses marques invisibles ni son compteur (« Discussions, 1 » → « Discussions »).
    static func cleanLabel(_ label: String) -> String {
        let visible = ProtectedGestures.visible(label)
        // compteur (« , 1 ») et suffixe d'état du Web (« Ordinateurs Réduit ») : pas des noms
        return visible.replacingOccurrences(of: #",\s*\d+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+(Réduit|Développé|Collapsed|Expanded)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Ajoute une action candidate si elle a le droit d'exister ; la marque protégée si elle l'est.
    private static func admit(_ action: PossibleAction, into list: inout [PossibleAction]) {
        var candidate = action
        switch ActionClassifier.verdict(ActionClassifier.labels(of: candidate)) {
        case .forbidden: return
        case .protected(let family): candidate.famille = family
        case .free: candidate.famille = nil
        }
        candidate.settle()
        guard !list.contains(where: { $0.id == candidate.id }) else { return }
        list.append(candidate)
    }

    /// Les commandes des menus, lues sans rien ouvrir : vues, pas essayées.
    static func menuActions(_ fiche: LearningFiche) -> [PossibleAction] {
        var list: [PossibleAction] = []
        for command in MacAppExplorer.withoutPersonalItems(fiche.commands) {
            // une commande que les bras ne presseront jamais (Quitter, Coller, menu Édition…) n'est pas proposée
            if AnyAppArms.refusal(for: .menu(command.menu, item: command.name), control: nil)?.code == "menu_forbidden" { continue }
            admit(PossibleAction(
                id: identifier("menu", command.menu + " " + command.name), nom: "\(command.name) (menu \(command.menu))",
                // une étape : la commande pressée dans son menu (essai réel du 04/12 : deux clics au menu ne passaient pas)
                etapes: [.init(action: "menu", cible: .init(nom: command.name, role: "AXMenuItem"), menu: command.menu)],
                source: .menu, raccourci: command.shortcut.isEmpty ? nil : command.shortcut), into: &list)
        }
        return list
    }

    /// Les gestes qui ont marché pendant une exploration : onglets d'une app, liens et recherche d'un site.
    static func explorationActions(_ fiche: LearningFiche) -> [PossibleAction] {
        var list: [PossibleAction] = []
        func quoted(_ text: String) -> String? {
            guard let open = text.range(of: "« "), let close = text.range(of: " »", range: open.upperBound..<text.endIndex) else { return nil }
            return String(text[open.upperBound..<close.lowerBound])
        }
        for gesture in fiche.succeeded {
            // un onglet porte souvent un nom de dossier ou de document (Finder, TextEdit) : seulement un nom d'interface connu
            if gesture.hasPrefix("ouvrir l'onglet "), let name = quoted(gesture),
               InterfaceVocabulary.isKnown(name) {
                admit(PossibleAction(id: identifier("onglet", name), nom: "ouvrir l'onglet « \(name) »",
                                     etapes: [.init(action: "click", cible: .init(nom: name, role: "AXTab"))],
                                     reussites: 1, derniereReussite: fiche.exploredAt, source: .exploration), into: &list)
            } else if gesture.hasPrefix("suivre le lien ") {
                let raw = String(gesture.dropFirst("suivre le lien ".count)).trimmingCharacters(in: .whitespaces)
                let name = quoted(raw) ?? raw   // la fiche d'un site note « « International » »
                guard name.count >= 2, name.count <= 80 else { continue }
                admit(PossibleAction(id: identifier("lien", name), nom: "ouvrir la page « \(name) »",
                                     etapes: [.init(action: "click", cible: .init(nom: name, role: "AXLink"))],
                                     reussites: 1, derniereReussite: fiche.exploredAt, source: .exploration), into: &list)
            } else if gesture.hasPrefix("chercher « "), gesture.hasSuffix(" dans le site") {
                admit(PossibleAction(id: "chercher-dans-le-site", nom: "chercher dans le site", parametres: ["recherche"],
                                     etapes: [.init(action: "search_page", texte: "{recherche}")],
                                     reussites: 1, derniereReussite: fiche.exploredAt, source: .exploration), into: &list)
            }
            // « ouvrir la ligne N de la barre latérale » : un rang, pas une action qu'on peut nommer.
        }
        return list
    }

    /// Un geste appris, nettoyé : son nom, son rôle, son effet, ses nombres.
    struct Learned { let name: String; let role: String; let effect: String; let successes: Int; let failures: Int; let updated: Date }

    /// Regroupe les gestes appris par nom (« Discussions, 1 » et « Discussions » sont le même) et en fait des actions sûres.
    static func grouped(_ items: [Learned]) -> [PossibleAction] {
        struct Sum { var role: String; var effect: String; var best: Int; var successes: Int; var failures: Int; var updated: Date }
        var sums: [String: Sum] = [:]
        var order: [String] = []
        for item in items {
            if var sum = sums[item.name] {
                sum.successes += item.successes; sum.failures += item.failures; sum.updated = max(sum.updated, item.updated)
                if item.successes > sum.best { sum.best = item.successes; sum.effect = item.effect; sum.role = item.role }
                sums[item.name] = sum
            } else {
                sums[item.name] = Sum(role: item.role, effect: item.effect, best: item.successes, successes: item.successes, failures: item.failures, updated: item.updated)
                order.append(item.name)
            }
        }
        var list: [PossibleAction] = []
        for name in order {
            guard let sum = sums[name] else { continue }
            let nom: String
            switch sum.effect {
            case "native_heading", "selected", "navigation", "expanded": nom = "aller dans « \(name) »"
            case "dialog_opened", "new_chat_view", "panel_opened", "window_opened": nom = "ouvrir « \(name) »"
            case "menu_visible": nom = "ouvrir le menu « \(name) »"
            default: nom = "cliquer sur « \(name) »"
            }
            var action = PossibleAction(id: identifier("geste", name), nom: nom, etapes: [.init(action: "click", cible: .init(nom: name, role: sum.role))],
                                        reussites: sum.successes, echecs: sum.failures, derniereReussite: sum.updated, source: .memoire)
            // un clic que le pilote juge protégé n'entre jamais par la mémoire : il passe par une recette
            guard ActionClassifier.verdict(ActionClassifier.labels(of: action)) == .free else { continue }
            action.settle()
            list.append(action)
        }
        return list
    }

    /// Les clics prouvés de WhatsApp : ses boutons portent U+200E, jamais un nom de personne (relevé du 04/12/2026).
    static func memoryActions(_ clicks: [LearnedClick], bundle: String) -> [PossibleAction] {
        guard bundle == whatsappBundle else { return [] }
        let roles: Set<String> = ["AXButton", "AXStaticText", "AXRadioButton", "AXMenuItem", "AXTab", "AXCheckBox"]
        var items: [Learned] = []
        for click in clicks where click.bundle == bundle && click.usable && click.successes > 0 && click.effect != "unconfirmed"
            && click.label.unicodeScalars.first?.value == 0x200E && roles.contains(click.role) {
            let name = cleanLabel(click.label)
            guard name.count >= 2, name.count <= 60, !contextual.contains(AllowedContacts.key(name)) else { continue }
            items.append(Learned(name: name, role: click.role, effect: click.effect, successes: click.successes, failures: click.failures, updated: click.updated))
        }
        return grouped(items)
    }

    /// Les rôles d'un contrôle de l'interface (jamais une ligne, une cellule ou un texte : ce sont des contenus).
    static let controlRoles: Set<String> = ["AXButton", "AXTab", "AXRadioButton", "AXMenuItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox"]

    /// Hors de WhatsApp, un libellé appris n'entre que s'il ressemble à l'interface, pas à un contenu : un contrôle
    /// (bouton, onglet, menu) ou un nom d'interface connu (« Brouillons », « Rédiger »), court (3 mots au plus), sans
    /// chiffre, sans @ ni point ni barre (adresses, fichiers, numéros de tickets, dates).
    static func interfaceLabel(_ click: LearnedClick) -> String? {
        let name = cleanLabel(click.label)
        let known = InterfaceVocabulary.isKnown(name)
        guard controlRoles.contains(click.role) || known else { return nil }
        guard (2...28).contains(name.count), name.split(separator: " ").count <= 3, !contextual.contains(AllowedContacts.key(name)) else { return nil }
        guard name.rangeOfCharacter(from: .decimalDigits) == nil, !name.contains(where: { "@./:_\\|#()[]".contains($0) }) else { return nil }
        return name
    }

    static let browserBundles = Set(SupportedApplication.allCases.filter(\.browser).map(\.bundleID))

    /// L'hôte d'une page, sans « www. » ; jamais une adresse locale ou numérique.
    static func host(_ address: String?) -> String? {
        guard let address, let raw = URL(string: address)?.host?.lowercased(), raw.contains("."),
              raw != "localhost", !raw.hasSuffix(".local"), !raw.hasSuffix(".localhost"),
              raw.rangeOfCharacter(from: .letters) != nil, raw.split(separator: ".").last.map({ !$0.allSatisfy(\.isNumber) }) == true else { return nil }
        return raw.hasPrefix("www.") ? String(raw.dropFirst(4)) : raw
    }

    static let knownSites: [String: String] = ["mail.google.com": "Gmail", "drive.google.com": "Google Drive", "calendar.google.com": "Google Agenda",
                                               "docs.google.com": "Google Docs", "youtube.com": "YouTube", "google.com": "Google",
                                               "news.ycombinator.com": "Hacker News"]

    /// Les clics prouvés qui concernent cette cible : une app par son identifiant, un site par son hôte (tous navigateurs).
    static func clicks(_ clicks: [LearnedClick], for target: LearningTarget) -> [LearnedClick] {
        switch target.kind {
        case .app: return clicks.filter { $0.bundle == target.address && !browserBundles.contains($0.bundle) }
        case .site:
            guard let wanted = host(target.address) else { return [] }
            return clicks.filter { browserBundles.contains($0.bundle) && host($0.page) == wanted }
        }
    }

    /// Les clics prouvés d'une cible, devenus des actions sûres (WhatsApp : la règle U+200E ; ailleurs : le filtre strict).
    static func memoryActions(_ all: [LearnedClick], for target: LearningTarget) -> [PossibleAction] {
        if target.kind == .app, target.address == whatsappBundle { return memoryActions(all, bundle: whatsappBundle) }
        var items: [Learned] = []
        for click in clicks(all, for: target) where click.usable && click.successes > 0 && click.effect != "unconfirmed" {
            guard let name = interfaceLabel(click) else { continue }
            items.append(Learned(name: name, role: click.role, effect: click.effect, successes: click.successes, failures: click.failures, updated: click.updated))
        }
        return grouped(items)
    }

    /// Les sites et les apps (hors navigateurs) dont la mémoire du pilote a prouvé au moins un geste d'interface.
    static func memoryTargets(_ all: [LearnedClick], installed: [MacApp]) -> [LearningTarget] {
        var targets: [LearningTarget] = []
        var seen = Set<String>()
        for click in all where click.usable && click.successes > 0 && click.effect != "unconfirmed" {
            if browserBundles.contains(click.bundle) {
                guard let host = host(click.page), interfaceLabel(click) != nil,
                      let site = LearningTarget.site(knownSites[host] ?? (host.hasSuffix(".atlassian.net") ? "Jira" : host), url: "https://" + host, category: .search),
                      seen.insert(site.id).inserted else { continue }
                targets.append(site)
            } else if click.bundle != whatsappBundle, let app = installed.first(where: { $0.bundleID == click.bundle }), interfaceLabel(click) != nil,
                      seen.insert("app:" + app.bundleID).inserted {
                targets.append(.app(app))
            }
        }
        return targets
    }

    /// Les recettes de WhatsApp, écrites avec les libellés RELEVÉS dans le vrai WhatsApp (04/12/2026) : champ
    /// « Rechercher », zone de texte « Saisissez un message », bouton « Envoyer », boutons « Démarrer l’appel vocal
    /// avec <nom> ». À confirmer tant que VoiceAction ne les a pas rejouées avec succès.
    static func whatsappRecipes() -> [PossibleAction] {
        var list: [PossibleAction] = []
        let recipes: [PossibleAction] = [
            .init(id: "chercher-discussion", nom: "chercher une discussion ou un contact", parametres: ["recherche"],
                  etapes: [.init(action: "fill", cible: .init(nom: "Rechercher", role: "AXTextField"), texte: "{recherche}")], source: .recette),
            .init(id: "ouvrir-discussion", nom: "ouvrir la discussion de quelqu'un", parametres: ["personne"],
                  etapes: [.init(action: "fill", cible: .init(nom: "Rechercher", role: "AXTextField"), texte: "{personne}"),
                           .init(action: "click", cible: .init(nom: "{personne}", role: nil))], source: .recette),
            .init(id: "ecrire-message", nom: "écrire un message dans la discussion ouverte", parametres: ["texte"],
                  etapes: [.init(action: "fill", cible: .init(nom: "Saisissez un message", role: "AXTextArea"), texte: "{texte}")], source: .recette),
            .init(id: "envoyer-message", nom: "envoyer un message dans la discussion ouverte", parametres: ["texte"],
                  etapes: [.init(action: "fill", cible: .init(nom: "Saisissez un message", role: "AXTextArea"), texte: "{texte}"),
                           .init(action: "click", cible: .init(nom: "Envoyer", role: "AXButton"))], source: .recette),
            .init(id: "appel-vocal", nom: "lancer un appel vocal", parametres: ["personne"],
                  etapes: [.init(action: "click", cible: .init(nom: "Démarrer l’appel vocal avec {personne}", role: "AXButton"))], source: .recette),
            .init(id: "appel-video", nom: "lancer un appel vidéo", parametres: ["personne"],
                  etapes: [.init(action: "click", cible: .init(nom: "Démarrer l’appel vidéo avec {personne}", role: "AXButton"))], source: .recette),
            .init(id: "fermer-menu", nom: "fermer le menu ou la bulle ouverte", etapes: [.init(action: "dismiss")], source: .recette),
        ]
        for recipe in recipes { admit(recipe, into: &list) }
        return list
    }

    /// Fusionne avec la liste d'avant : garde les réussites et échecs déjà prouvés, les retraits faits à la main et
    /// les propositions d'Ana ; une exploration plus récente ajoute ses réussites.
    static func merge(_ candidates: [PossibleAction], previous: ActionListFile?) -> [PossibleAction] {
        let old = Dictionary((previous?.actions ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [PossibleAction] = []
        var seen = Set<String>()
        for candidate in candidates where seen.insert(candidate.id).inserted {
            var action = candidate
            if let before = old[candidate.id] {
                if candidate.source == .memoire {
                    // la mémoire donne des totaux
                    action.reussites = max(before.reussites, candidate.reussites)
                } else if let new = candidate.derniereReussite,
                          new.timeIntervalSince1970.rounded(.down) > (before.derniereReussite ?? .distantPast).timeIntervalSince1970.rounded(.down) {
                    // une exploration plus récente : une preuve de plus (à la seconde près : le fichier ne garde pas les fractions)
                    action.reussites = before.reussites + candidate.reussites
                } else {
                    action.reussites = max(before.reussites, candidate.reussites)
                }
                action.echecs = max(before.echecs, candidate.echecs)
                action.derniereReussite = [before.derniereReussite, candidate.derniereReussite].compactMap { $0 }.max()
                action.retireeALaMain = before.retireeALaMain
            }
            action.settle()
            result.append(action)
        }
        // absentes cette fois : les propositions d'Ana et les ajouts à la main restent ; une exploration ou une recette
        // déjà prouvée reste ; un clic que le pilote ne retient plus (mémoire) ou une commande disparue (menu) s'en va
        for before in previous?.actions ?? [] where !seen.contains(before.id)
            && ([.propositionAna, .alex].contains(before.source) || ([.exploration, .recette, .banc, .menu].contains(before.source) && before.reussites > 0)) {
            var kept = before
            // reclassée avec le vocabulaire du jour (fiche du 06/12 : « Nouvel appel… » gardé « à confirmer » par une liste
            // écrite avant l'unification) ; jamais assouplie : une action déjà protégée le reste
            switch ActionClassifier.verdict(ActionClassifier.labels(of: kept)) {
            case .forbidden: continue
            case .protected(let family): kept.famille = family
            case .free: break
            }
            kept.settle()
            result.append(kept)
        }
        return result.sorted { $0.etat.order != $1.etat.order ? $0.etat.order < $1.etat.order
                                                               : $0.nom.localizedCaseInsensitiveCompare($1.nom) == .orderedAscending }
    }

    /// La liste d'une app ou d'un site, à partir de tout ce que VoiceAction sait d'elle.
    /// `isPersonal` : un nom de la liste des contacts apparaît-il dans ce libellé ? (donné par l'appelant, lecture seule)
    static func build(target: LearningTarget, fiche: LearningFiche?, clicks: [LearnedClick], previous: ActionListFile?, now: Date = Date(),
                      isPersonal: (String) -> Bool = { _ in false }) -> ActionListFile {
        var candidates: [PossibleAction] = []
        if target.kind == .app, target.address == whatsappBundle { candidates += whatsappRecipes() }
        if let fiche {
            candidates += explorationActions(fiche)
            if target.kind == .app { candidates += menuActions(fiche) }
        }
        candidates += memoryActions(clicks, for: target)
        let app = ActionListFile.App(nom: ProtectedGestures.visible(target.name), bundle: target.kind == .app ? target.address : nil,
                                     adresse: target.kind == .site ? target.address : nil)
        let merged = merge(candidates, previous: previous).filter { !ActionClassifier.labels(of: $0).contains(where: isPersonal) }
        return ActionListFile(app: app, miseAJour: now, actions: merged)
    }
}

// MARK: - D34 : ce que les bras prouvent dans une app quelconque

extension ActionListBuilder {
    /// Un clic PROUVÉ par les bras (l'écran a changé, ou l'effet attendu est venu) enrichit la liste de l'app : une action
    /// « cliquer sur « X » » de plus, ou une réussite de plus. Seulement un nom d'interface (même filtre que la mémoire),
    /// jamais un nom de la liste des contacts ; un geste protégé n'entre pas.
    @discardableResult
    static func learnFromProvenClick(control: DesktopControl, app: MacApp, store: ActionListStore, isPersonal: (String) -> Bool,
                                     now: Date = Date()) -> PossibleAction? {
        let click = LearnedClick(bundle: app.bundleID, label: control.label, role: control.role, effect: "selected",
                                 successes: 1, failures: 0, usable: true, updated: now)
        guard let name = interfaceLabel(click), !isPersonal(name), ActionClassifier.verdict([name]) == .free,
              !AnyAppArms.risky(name) else { return nil }
        // relecture à froid du 04/12 : un onglet, un bouton de barre ou un menu local porte souvent un nom de document, de
        // dossier ou de personne (« Devis Martin ») ; seul un nom d'interface connu est retenu de lui-même. Les autres
        // gestes passent par les propositions d'Ana, que VoiceAction prouve ensuite.
        guard InterfaceVocabulary.isKnown(name) else { return nil }
        let slug = ActionListStore.slug(bundle: app.bundleID)
        var file = store.load(slug) ?? ActionListFile(app: .init(nom: ProtectedGestures.visible(app.name), bundle: app.bundleID, adresse: nil),
                                                      miseAJour: now, actions: [])
        let id = identifier("geste", name)
        let action: PossibleAction
        if let index = file.actions.firstIndex(where: { $0.id == id }) {
            // une réussite au plus toutes les 10 minutes : cliquer 50 fois ne fait pas 50 preuves
            if let last = file.actions[index].derniereReussite, now.timeIntervalSince(last) < 600 { return file.actions[index] }
            file.actions[index].reussites += 1
            file.actions[index].derniereReussite = now
            file.actions[index].settle()
            action = file.actions[index]
        } else {
            guard file.actions.count < 2000 else { return nil }
            action = PossibleAction(id: id, nom: "cliquer sur « \(name) »", etapes: [.init(action: "click", cible: .init(nom: name, role: control.role))],
                                    reussites: 1, derniereReussite: now, source: .exploration)
            file.actions.append(action)
        }
        file.miseAJour = now
        guard (try? store.save(file, as: slug)) != nil else { return nil }
        return action
    }
}

extension ActionListBuilder {
    /// Un clic SANS effet prouvé sur une action déjà retenue : un échec de plus (deux de plus que de réussites l'écartent).
    @discardableResult
    static func learnFromUnprovenClick(control: DesktopControl, app: MacApp, store: ActionListStore) -> PossibleAction? {
        let name = cleanLabel(control.label)
        let slug = ActionListStore.slug(bundle: app.bundleID)
        guard !name.isEmpty, store.load(slug)?.actions.contains(where: { $0.id == identifier("geste", name) }) == true else { return nil }
        return try? store.record(success: false, id: identifier("geste", name), in: slug)
    }
}

// MARK: - La mise à jour (après une campagne, au lancement, à la demande)

@MainActor
enum ActionListRefresher {
    /// Les cibles qui ont une liste : toutes celles qui ont une fiche, et WhatsApp s'il est installé (ses recettes et
    /// la mémoire du pilote suffisent à commencer).
    static func targets(among all: [LearningTarget], fiches: [String: LearningFiche], installed: [MacApp], clicks: [LearnedClick] = []) -> [LearningTarget] {
        var chosen = all.filter { fiches[$0.id] != nil }
        if !chosen.contains(where: { $0.address == ActionListBuilder.whatsappBundle }),
           let whatsapp = installed.first(where: { $0.bundleID == ActionListBuilder.whatsappBundle }) {
            chosen.append(all.first { $0.address == whatsapp.bundleID } ?? .app(whatsapp))
        }
        // les sites et les apps où le pilote a déjà prouvé des gestes (Gmail, Drive, Jira…), même jamais explorés
        for target in ActionListBuilder.memoryTargets(clicks, installed: installed) where !chosen.contains(where: { $0.id == target.id }) {
            chosen.append(all.first { $0.id == target.id } ?? target)
        }
        return chosen
    }

    /// Réécrit la liste de ces cibles. Rend le nombre de listes écrites.
    @discardableResult
    static func refresh(_ targets: [LearningTarget], learning: LearningStore, store: ActionListStore, clicks: [LearnedClick], now: Date = Date(),
                        isPersonal: (String) -> Bool = { _ in false }) -> Int {
        var written = 0
        for target in targets {
            let slug = ActionListStore.slug(for: target)
            var file = ActionListBuilder.build(target: target, fiche: learning.fiche(for: target.id), clicks: clicks, previous: store.load(slug), now: now,
                                               isPersonal: isPersonal)
            // règles uniques (audit du 06/12) : une app jamais pilotée n'a pas de liste ; une action que les gardes
            // refuseraient sans qu'elle soit « protégée » n'y entre pas (Ana la proposerait pour rien)
            if let bundle = file.app.bundle, !SupportedApplication.allCases.contains(where: { $0.bundleID == bundle }) {
                guard AnyAppArms.mayPilot(bundle) else { try? store.remove(slug); continue }
                file.actions = file.actions.filter { Self.keeps($0, messaging: AnyAppArms.isMessaging(bundle)) }
            }
            if (try? store.save(file, as: slug)) != nil { written += 1 }
        }
        return written
    }

    /// Une action d'une app confiée se garde si les gardes la laissent jouer, ou si elle est rangée « protégée ».
    static func keeps(_ action: PossibleAction, messaging: Bool) -> Bool {
        if action.etat == .protegee { return true }
        return !action.etapes.contains { step in
            switch step.action {
            case "menu": return AnyAppArms.refusal(for: .menu(step.menu ?? "", item: step.cible?.nom ?? ""), control: nil) != nil
            case "click": return AnyAppArms.refusal(for: .click(step.cible?.nom), control: nil, messaging: messaging) != nil
            case "fill": return AnyAppArms.refusal(for: .fill(step.cible?.nom, text: step.texte ?? "texte"), control: nil, messaging: messaging) != nil
            default: return false
            }
        }
    }

    /// Tout remettre à jour depuis les fiches et la mémoire du pilote.
    @discardableResult
    static func refreshAll(learning: LearningStore = LearningStore(), store: ActionListStore = ActionListStore(),
                           installed: [MacApp] = MacAppDirectory.installed(), memory: ApplicationTargetMemory = ApplicationTargetMemory(),
                           isPersonal: (String) -> Bool = { _ in false }) -> Int {
        // le catalogue, les cibles ajoutées, et toute app installée dont les menus ont été lus
        var seen = Set<String>()
        let all = (LearningCatalog.all(store: learning, installed: installed) + installed.map { LearningTarget.app($0) }).filter { seen.insert($0.id).inserted }
        let clicks = memory.learnedClicks()
        let chosen = targets(among: all, fiches: learning.fiches(for: all), installed: installed, clicks: clicks)
        // les listes déjà écrites pour des apps jamais pilotées (avant les règles uniques) sont retirées
        for (slug, file) in store.lists() {
            if let bundle = file.app.bundle, !SupportedApplication.allCases.contains(where: { $0.bundleID == bundle }), !AnyAppArms.mayPilot(bundle) {
                try? store.remove(slug)
            }
        }
        return refresh(chosen, learning: learning, store: store, clicks: clicks, isPersonal: isPersonal)
    }
}

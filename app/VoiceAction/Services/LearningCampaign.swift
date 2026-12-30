//
//  LearningCampaign.swift
//  VoiceAction
//
//  L'apprentissage (demande d'Alex du 04/12/2026 : « le système parfait … pour qu'une personne qui veut améliorer
//  son IA puisse l'entraîner automatiquement … ajouter des apps au fur et à mesure … des campagnes personnalisées …
//  explorer tout seul à la demande … afficher toutes les fonctionnalités détectées »). Validé en trois lignes :
//  détection sur le Mac seulement, navigation seulement pour les apps que VoiceAction ne connaît pas.
//
//  - Une CIBLE est un site (adresse https) ou une app du Mac (nom ou identifiant), rangée dans une catégorie.
//  - Une CAMPAGNE choisit N cibles d'une catégorie : d'abord celles jamais explorées, puis les plus anciennes.
//  - Une FICHE par cible, réécrite à chaque passage : commandes des menus (lues sans rien ouvrir), onglets et pages
//    visités, gestes réussis et en échec avec leur cause.
//
//  Règles : un site s'explore en fenêtre privée, en suivant seulement ses liens (LearningBench.explore) ; une app du Mac
//  n'est que LUE (menus, fenêtre) et seuls ses onglets et sa barre latérale sont cliqués, puis remis comme avant. Jamais
//  de compte, d'envoi, d'achat ni de réglage changé. Aucun nom de contact, de document ou de dossier dans les fiches.
//

import AppKit
import CoreServices
import ApplicationServices

// MARK: - Catégories et cibles

enum LearningCategory: String, CaseIterable, Codable, Sendable {
    case search, news, shopping, video, travel, admin, weather, culture, forums, macApps

    var title: String {
        switch self {
        case .search: "Recherche et savoir"
        case .news: "Actualités"
        case .shopping: "Achats"
        case .video: "Vidéo et musique"
        case .travel: "Voyage et cartes"
        case .admin: "Santé et démarches"
        case .weather: "Météo"
        case .culture: "Cinéma et culture"
        case .forums: "Forums et entraide"
        case .macApps: "Apps du Mac"
        }
    }

    /// Sites proposés pour le choix intelligent : parmi les plus utilisés en France, parcourables sans compte.
    /// (Classements consultés le 04/12/2026 : Médiamétrie, Similarweb ; complétés par les grands services publics.)
    var sites: [(name: String, url: String, search: String?)] {
        switch self {
        case .search: [("Google", "https://www.google.fr/", "météo Paris"), ("Bing", "https://www.bing.com/", "horaires marée"),
                       ("Wikipédia", "https://fr.wikipedia.org/", "Tour Eiffel"), ("Qwant", "https://www.qwant.com/", "recette crêpes"),
                       ("Larousse", "https://www.larousse.fr/", "bonheur")]
        case .news: [("Le Figaro", "https://www.lefigaro.fr/", nil), ("Ouest-France", "https://www.ouest-france.fr/", nil),
                     ("Le Monde", "https://www.lemonde.fr/", nil), ("Franceinfo", "https://www.francetvinfo.fr/", nil),
                     ("20 Minutes", "https://www.20minutes.fr/", nil)]
        case .shopping: [("Amazon", "https://www.amazon.fr/", "lampe de bureau"), ("Leboncoin", "https://www.leboncoin.fr/", "vélo"),
                         ("Cdiscount", "https://www.cdiscount.com/", "casque"), ("Fnac", "https://www.fnac.com/", "roman"),
                         ("Darty", "https://www.darty.com/", "aspirateur")]
        case .video: [("YouTube", "https://www.youtube.com/", "recette crêpes"), ("Dailymotion", "https://www.dailymotion.com/", "football"),
                      ("Arte", "https://www.arte.tv/fr/", "documentaire"), ("Deezer", "https://www.deezer.com/fr/", "jazz")]
        case .travel: [("Google Maps", "https://www.google.fr/maps", "boulangerie"), ("SNCF Connect", "https://www.sncf-connect.com/", nil),
                       ("Booking", "https://www.booking.com/", nil), ("BlaBlaCar", "https://www.blablacar.fr/", nil)]
        case .admin: [("Service-Public", "https://www.service-public.fr/", "carte d'identité"), ("Doctolib", "https://www.doctolib.fr/", nil),
                      ("Ameli", "https://www.ameli.fr/", nil), ("Impots.gouv", "https://www.impots.gouv.fr/", nil)]
        case .weather: [("Météo-France", "https://meteofrance.com/", "Lyon"), ("La Chaîne Météo", "https://www.lachainemeteo.com/", nil)]
        case .culture: [("Allociné", "https://www.allocine.fr/", "comédie"), ("SensCritique", "https://www.senscritique.com/", nil)]
        case .forums: [("Reddit", "https://www.reddit.com/", nil), ("CommentCaMarche", "https://www.commentcamarche.net/", "wifi")]
        case .macApps: []
        }
    }

    /// Apps du Mac proposées (celles d'Apple, présentes sur tous les Mac), dans l'ordre où elles seront choisies.
    static let suggestedMacApps = ["com.apple.finder", "com.apple.Notes", "com.apple.reminders", "com.apple.iCal", "com.apple.Maps",
                                   "com.apple.TextEdit", "com.apple.Preview", "com.apple.mail", "com.apple.Music", "com.apple.calculator",
                                   "net.whatsapp.WhatsApp", "com.tdesktop.Telegram"]
    /// Les messageries : leurs menus sont lus, rien n'y est cliqué (ouvrir une discussion la marque comme lue chez
    /// l'autre personne ; l'onglet Appels de WhatsApp efface le compteur d'appels manqués, vu le 04/12/2026).
    static let menusOnlyApps: Set<String> = ["net.whatsapp.WhatsApp", "com.tdesktop.Telegram", "ru.keepcoder.Telegram", "com.apple.MobileSMS"]
}

struct LearningTarget: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable { case site, app }
    /// « site:lemonde.fr » ou « app:com.apple.Notes » : une cible n'existe qu'une fois.
    let id: String
    var name: String
    var kind: Kind
    /// L'adresse https d'un site, ou l'identifiant d'une app.
    var address: String
    var category: LearningCategory
    var search: String?
    var addedByUser = false

    static func site(_ name: String, url: String, category: LearningCategory, search: String? = nil, addedByUser: Bool = false) -> LearningTarget? {
        guard let parsed = URL(string: url), parsed.scheme == "https", let host = parsed.host?.lowercased(), !host.isEmpty,
              parsed.user == nil, parsed.password == nil else { return nil }
        let key = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return .init(id: "site:" + key + (parsed.path.count > 1 ? parsed.path : ""), name: name, kind: .site, address: parsed.absoluteString,
                     category: category, search: search, addedByUser: addedByUser)
    }

    static func app(_ app: MacApp, category: LearningCategory = .macApps, addedByUser: Bool = false) -> LearningTarget {
        .init(id: "app:" + app.bundleID, name: app.name, kind: .app, address: app.bundleID, category: category, search: nil, addedByUser: addedByUser)
    }
}

// MARK: - Les apps installées

struct MacApp: Equatable, Sendable {
    let name: String
    let bundleID: String
    let url: URL
}

enum MacAppDirectory {
    /// Les apps des dossiers Applications du Mac et de l'utilisateur (sans les sous-dossiers profonds).
    static func installed() -> [MacApp] {
        let manager = FileManager.default
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path, "/System/Library/CoreServices"]
        var seen = Set<String>()
        var apps: [MacApp] = []
        for folder in folders {
            for entry in (try? manager.contentsOfDirectory(atPath: folder)) ?? [] where entry.hasSuffix(".app") {
                let url = URL(fileURLWithPath: folder).appendingPathComponent(entry)
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, seen.insert(id).inserted else { continue }
                if folder == "/System/Library/CoreServices", id != "com.apple.finder" { continue }   // seul le Finder vient de là
                let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                    ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? String(entry.dropLast(4))
                apps.append(.init(name: ProtectedGestures.visible(name), bundleID: id, url: url))   // WhatsApp met U+200E devant son nom
            }
        }
        return apps
    }

    /// Une app désignée par son nom (sans accents ni majuscules) ou son identifiant.
    static func find(_ text: String, among apps: [MacApp]) -> MacApp? {
        let wanted = AllowedContacts.key(text)
        guard !wanted.isEmpty else { return nil }
        let lowered = text.lowercased()
        if let byID = apps.first(where: { $0.bundleID.lowercased() == lowered }) { return byID }
        if let byName = apps.first(where: { AllowedContacts.key($0.name) == wanted }) { return byName }
        return apps.first { (app: MacApp) -> Bool in AllowedContacts.key((app.url.lastPathComponent as NSString).deletingPathExtension) == wanted }
    }
}

// MARK: - La fiche d'une cible

struct LearningFiche: Codable, Equatable, Sendable {
    struct Command: Codable, Equatable, Sendable {
        let menu: String
        let name: String
        let enabled: Bool
        let shortcut: String
    }
    var targetID: String
    var name: String
    var kind: LearningTarget.Kind
    var category: LearningCategory
    var exploredAt: Date
    var seconds: Int
    var commands: [Command] = []
    var screens: [String] = []
    var succeeded: [String] = []
    var failed: [String] = []
    var notes: [String] = []
    /// Seuls les menus ont été lus (« Lire les menus de toutes les apps ») : pas une exploration, pour le choix intelligent.
    var menusOnly: Bool? = nil

    /// Toutes les fonctionnalités détectées : commandes, écrans et gestes qui ont marché.
    var featureCount: Int { commands.count + screens.count + succeeded.count }

    /// En une ligne, pour la liste de la rubrique.
    var summary: String {
        var parts = ["\(featureCount) fonctionnalités détectées"]
        if !failed.isEmpty { parts.append("\(failed.count) en échec") }
        return parts.joined(separator: ", ")
    }

    func text() -> String {
        let format = DateFormatter(); format.locale = Locale(identifier: "fr_FR"); format.dateFormat = "dd/MM/yyyy à HH:mm"
        var lines = ["\(name) — \(kind == .site ? "site" : "app du Mac") · \(category.title)",
                     "Exploré le \(format.string(from: exploredAt)), en \(seconds / 60) min \(String(format: "%02d", seconds % 60)) s.",
                     "\(featureCount) fonctionnalités détectées" + (failed.isEmpty ? "." : ", \(failed.count) gestes en échec."), ""]
        if !commands.isEmpty {
            lines.append("COMMANDES DES MENUS (\(commands.count), lues sans rien ouvrir)")
            var menu = ""
            for command in commands {
                if command.menu != menu { menu = command.menu; lines.append("  \(menu)") }
                lines.append("    • \(command.name)" + (command.shortcut.isEmpty ? "" : "  (\(command.shortcut))") + (command.enabled ? "" : "  — grisée ici"))
            }
            lines.append("")
        }
        if !screens.isEmpty { lines.append("ÉCRANS ET PAGES DÉCOUVERTS (\(screens.count))"); lines += screens.map { "  • " + $0 }; lines.append("") }
        if !succeeded.isEmpty { lines.append("GESTES QUI MARCHENT (\(succeeded.count))"); lines += succeeded.map { "  ✓ " + $0 }; lines.append("") }
        if !failed.isEmpty { lines.append("GESTES EN ÉCHEC, ET POURQUOI (\(failed.count))"); lines += failed.map { "  ✗ " + $0 }; lines.append("") }
        if !notes.isEmpty { lines.append("À SAVOIR"); lines += notes.map { "  - " + $0 }; lines.append("") }
        lines.append("Jamais touché : connexion, inscription, achat, envoi, publication, suppression, réglage. Aucun nom de contact ni de document n'est noté.")
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Le rangement (dossier privé)

struct LearningStore {
    let folder: URL

    static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/VoiceAction/apprentissage")
    }

    init(folder: URL = LearningStore.defaultFolder) { self.folder = folder }

    private var targetsURL: URL { folder.appendingPathComponent("cibles.json") }
    private var fichesFolder: URL { folder.appendingPathComponent("fiches") }

    static func slug(_ id: String) -> String {
        String(id.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }).split(separator: "-").joined(separator: "-")
    }

    private func prepare(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    /// Les cibles ajoutées par la personne. Fichier absent ou abîmé : aucune.
    func userTargets() -> [LearningTarget] {
        guard let data = FileManager.default.contents(atPath: targetsURL.path),
              let targets = try? JSONDecoder().decode([LearningTarget].self, from: data) else { return [] }
        return targets
    }

    func saveUserTargets(_ targets: [LearningTarget]) throws {
        try prepare(folder)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try AllowedContactsStore.writePrivately(try encoder.encode(targets) + Data("\n".utf8), to: targetsURL)
    }

    func ficheTextURL(for id: String) -> URL { fichesFolder.appendingPathComponent(Self.slug(id) + ".txt") }

    func fiche(for id: String) -> LearningFiche? {
        let decoder = JSONDecoder()
        guard let data = FileManager.default.contents(atPath: fichesFolder.appendingPathComponent(Self.slug(id) + ".json").path) else { return nil }
        return try? decoder.decode(LearningFiche.self, from: data)
    }

    func fiches(for targets: [LearningTarget]) -> [String: LearningFiche] {
        var all: [String: LearningFiche] = [:]
        for target in targets { if let fiche = fiche(for: target.id) { all[target.id] = fiche } }
        return all
    }

    /// Réécrit la fiche (données et texte lisible), lisible par la personne seule.
    @discardableResult
    func save(_ fiche: LearningFiche) throws -> URL {
        try prepare(fichesFolder)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try AllowedContactsStore.writePrivately(try encoder.encode(fiche) + Data("\n".utf8), to: fichesFolder.appendingPathComponent(Self.slug(fiche.targetID) + ".json"))
        let text = ficheTextURL(for: fiche.targetID)
        try AllowedContactsStore.writePrivately(Data(fiche.text().utf8), to: text)
        return text
    }
}

// MARK: - Le catalogue et le choix intelligent

enum LearningCatalog {
    /// Les cibles proposées : les sites de chaque catégorie, puis les apps d'Apple installées sur ce Mac.
    static func builtIn(installed: [MacApp]) -> [LearningTarget] {
        var targets: [LearningTarget] = []
        for category in LearningCategory.allCases {
            for site in category.sites { if let target = LearningTarget.site(site.name, url: site.url, category: category, search: site.search) { targets.append(target) } }
        }
        for id in LearningCategory.suggestedMacApps { if let app = installed.first(where: { $0.bundleID == id }) { targets.append(.app(app)) } }
        return targets
    }

    /// Toutes les cibles : proposées puis ajoutées par la personne, chacune une fois.
    static func all(store: LearningStore, installed: [MacApp]) -> [LearningTarget] {
        var seen = Set<String>()
        let user = store.userTargets()
        let added = Set(user.map(\.id))
        // une cible du catalogue que la personne a aussi ajoutée (ou confiée à Ana) reste à elle : « Retirer » la reprend
        let marked = builtIn(installed: installed).map { target in
            var copy = target
            if added.contains(target.id) { copy.addedByUser = true }
            return copy
        }
        return (marked + user).filter { seen.insert($0.id).inserted }
    }

    /// Le choix intelligent d'une campagne : N cibles de la catégorie, d'abord jamais explorées (dans l'ordre du
    /// catalogue : les plus utilisées d'abord), puis les plus anciennement explorées. Une cible explorée depuis moins
    /// de 6 heures ne revient que s'il n'y en a pas assez d'autres.
    static func chooseCampaign(category: LearningCategory, count: Int, among targets: [LearningTarget],
                               fiches all: [String: LearningFiche], now: Date = Date()) -> [LearningTarget] {
        let fiches = all.filter { $0.value.menusOnly != true }
        let pool = targets.filter { $0.category == category }
        let never = pool.filter { fiches[$0.id] == nil }
        let explored = pool.filter { fiches[$0.id] != nil }.sorted { fiches[$0.id]!.exploredAt < fiches[$1.id]!.exploredAt }
        let stale = explored.filter { now.timeIntervalSince(fiches[$0.id]!.exploredAt) >= 6 * 3600 }
        let recent = explored.filter { now.timeIntervalSince(fiches[$0.id]!.exploredAt) < 6 * 3600 }
        return Array((never + stale + recent).prefix(max(0, count)))
    }

    /// « Comme celui-ci » : la même catégorie que la cible donnée, sans elle.
    static func similar(to target: LearningTarget, count: Int, among targets: [LearningTarget], fiches: [String: LearningFiche], now: Date = Date()) -> [LearningTarget] {
        chooseCampaign(category: target.category, count: count, among: targets.filter { $0.id != target.id }, fiches: fiches, now: now)
    }

    /// Ce que la personne tape pour ajouter une cible : une adresse (https, ou un nom de domaine), ou le nom d'une app
    /// installée. Rend la cible, ou la phrase à montrer.
    static func parse(_ raw: String, category: LearningCategory, installed: [MacApp]) -> Result<LearningTarget, LearningEntryError> {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return .failure(.empty) }
        guard !text.contains(where: { $0.isNewline }), text.count <= 200 else { return .failure(.invalid) }
        let lowered = text.lowercased()
        if lowered.hasPrefix("http://") { return .failure(.notHTTPS) }
        let looksLikeSite = lowered.hasPrefix("https://") || (!lowered.contains(" ") && lowered.contains(".") && !lowered.hasSuffix(".app") && MacAppDirectory.find(text, among: installed) == nil)
        if looksLikeSite {
            let url = lowered.hasPrefix("https://") ? text : "https://" + text
            guard let host = URL(string: url)?.host, host.contains("."), let target = LearningTarget.site(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host, url: url, category: category == .macApps ? .search : category, addedByUser: true) else {
                return .failure(.invalid)
            }
            return .success(target)
        }
        guard let app = MacAppDirectory.find(text.hasSuffix(".app") ? String(text.dropLast(4)) : text, among: installed) else { return .failure(.appNotFound) }
        return .success(.app(app, category: .macApps, addedByUser: true))
    }
}

enum LearningEntryError: Error, Equatable {
    case empty, invalid, notHTTPS, appNotFound, duplicate
    var message: String {
        switch self {
        case .empty: "Écris une adresse (lemonde.fr) ou le nom d'une app du Mac (Notes)."
        case .invalid: "Ce n'est ni une adresse ni le nom d'une app."
        case .notHTTPS: "Seules les adresses sûres (https) sont explorées."
        case .appNotFound: "Aucune app de ce nom sur ce Mac."
        case .duplicate: "Elle est déjà dans la liste."
        }
    }
}

// MARK: - L'explorateur d'apps du Mac (lecture, onglets et barre latérale seulement)

@MainActor
struct MacAppExplorer {
    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    /// Le raccourci d'une commande, comme macOS l'écrit (⌘N, ⇧⌘S…). Modificateurs AX : 1 Maj, 2 Option, 4 Ctrl, 8 sans ⌘.
    static func shortcut(char: String?, modifiers: Int?) -> String {
        guard let char, !char.isEmpty, char.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return "" }
        let m = modifiers ?? 0
        var text = ""
        if m & 4 != 0 { text += "⌃" }
        if m & 2 != 0 { text += "⌥" }
        if m & 1 != 0 { text += "⇧" }
        if m & 8 == 0 { text += "⌘" }
        return text + char.uppercased()
    }

    /// Les commandes des menus de l'app, menus FERMÉS : rien ne s'ouvre, rien n'est cliqué. Le menu Pomme est sauté ;
    /// les sous-menus ne sont pas ouverts (« Éléments récents » contiendrait des noms de documents).
    static func menuCommands(pid: pid_t) -> [LearningFiche.Command] {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.5)
        guard let bar = attribute(root, kAXMenuBarAttribute) else { return [] }
        let items = (attribute(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        var commands: [LearningFiche.Command] = []
        for item in items.dropFirst() {   // le premier est le menu Pomme, commun à toutes les apps
            let menuName = ProtectedGestures.visible(attribute(item, kAXTitleAttribute) as? String ?? "")
            guard !menuName.isEmpty else { continue }
            for menu in (attribute(item, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                for entry in (attribute(menu, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                    let name = ProtectedGestures.visible(attribute(entry, kAXTitleAttribute) as? String ?? "")
                    guard !name.isEmpty, name.count <= 80 else { continue }
                    let enabled = (attribute(entry, kAXEnabledAttribute) as? Bool) ?? true
                    let char = attribute(entry, kAXMenuItemCmdCharAttribute) as? String
                    let modifiers = (attribute(entry, kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue
                    commands.append(.init(menu: menuName, name: name, enabled: enabled, shortcut: shortcut(char: char, modifiers: modifiers)))
                }
            }
        }
        return withoutPersonalItems(commands)
    }

    /// Les menus qui listent des choses personnelles : l'historique et les signets d'un navigateur ; et, dans le menu
    /// des fenêtres, tout ce qui suit « Tout ramener au premier plan » (les titres des fenêtres ouvertes, souvent des
    /// noms de documents ou de discussions). Corrigé le 04/12/2026 (0.15.0) : la 0.14.0 les lisait.
    static let personalMenus: Set<String> = ["historique", "history", "signets", "bookmarks", "favoris", "favorites", "recents", "recent",
                                             "marque pages", "profils", "profil", "profiles", "profile", "people", "personnes",
                                             "compte", "comptes", "account", "accounts", "utilisateurs", "users"]
    static let windowListMarkers: Set<String> = ["tout ramener au premier plan", "bring all to front"]
    static func withoutPersonalItems(_ commands: [LearningFiche.Command]) -> [LearningFiche.Command] {
        var kept: [LearningFiche.Command] = []
        var cut = Set<String>()
        for command in commands {
            if personalMenus.contains(AllowedContacts.key(command.menu)) || cut.contains(command.menu) { continue }
            // « Copier « Rapport » », « Coup d'œil sur “photo.jpg” » : la commande cite l'élément choisi
            if command.name.contains(where: { "«»“”\"@".contains($0) }) || command.name.range(of: #"\.[A-Za-z0-9]{1,5}$"#, options: .regularExpression) != nil { continue }
            kept.append(command)
            if windowListMarkers.contains(AllowedContacts.key(command.name)) { cut.insert(command.menu) }
        }
        return kept
    }

    /// Les onglets de la fenêtre (rôle onglet, ou sous-rôle « onglet » de macOS). Jamais une case, un bouton radio de
    /// réglage ou un contrôle protégé.
    static func tabs(in scene: DesktopScene) -> [DesktopControl] {
        scene.controls.filter { c in
            c.enabled && (c.role == "AXTab" || c.subrole == "AXTabButton") && !ProtectedGestures.visible(c.label).isEmpty
                && !ApplicationTargetResolver.protected(c.label) && !ApplicationTargetResolver.protectedControl(c)
        }
    }

    /// Les lignes de la barre latérale (une liste en arbre, dans le tiers gauche de la fenêtre).
    static func sidebarRows(in scene: DesktopScene) -> [DesktopControl] {
        guard let window = scene.windowFrame, window.width > 0 else { return [] }
        return scene.controls.filter { c in
            guard c.enabled, c.role == "AXRow", c.collectionPath?.contains(where: { $0.contains("|AXOutline|") }) == true,
                  let frame = c.frame else { return false }
            return (frame.midX - window.minX) / window.width < 0.34 && !ApplicationTargetResolver.protected(c.label)
        }
    }

    /// Ce que montre la fenêtre, en nombres (aucun nom de document ni de contact).
    static func windowSummary(_ scene: DesktopScene) -> String {
        let count = { (roles: Set<String>) in scene.controls.filter { roles.contains($0.role) }.count }
        return "Fenêtre lue : \(count(["AXButton", "AXMenuButton", "AXPopUpButton"])) boutons, \(count(["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"])) champs, "
            + "\(tabs(in: scene).count) onglets, \(count(["AXRow"])) lignes de listes, \(count(["AXLink"])) liens."
    }

    let budget: Int
    init(budget: Int = 6) { self.budget = budget }

    /// Lit les menus d'une app sans la mettre devant ni rien cliquer : ouverte, elle est lue ; fermée, elle est ouverte
    /// cachée, lue, puis refermée. Rien si elle n'a pas pu être lue.
    static func readMenusQuietly(_ app: MacApp) async -> (commands: [LearningFiche.Command], openedByUs: Bool)? {
        var running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
        let wasRunning = running != nil
        if running == nil {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false; configuration.hides = true; configuration.addsToRecentItems = false
            _ = try? await NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
            for _ in 0..<25 where running == nil {
                try? await Task.sleep(for: .milliseconds(200))
                running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
            }
        }
        guard let running else { return nil }
        var commands: [LearningFiche.Command] = []
        for attempt in 0..<4 {   // une app qui démarre met un moment à poser ses menus
            commands = menuCommands(pid: running.processIdentifier)
            if !commands.isEmpty || wasRunning { break }
            try? await Task.sleep(for: .milliseconds(attempt == 0 ? 800 : 1200))
        }
        if !wasRunning { running.terminate() }
        return (commands, !wasRunning)
    }

    /// Le nom d'un onglet dans la fiche : un nom d'interface connu, sinon son rang (un onglet du Finder ou de TextEdit
    /// porte un nom de dossier ou de document).
    static func tabName(_ label: String, index: Int) -> String {
        InterfaceVocabulary.isKnown(label) ? "« \(label) »" : "n° \(index + 1)"
    }

    func explore(_ app: MacApp, category: LearningCategory = .macApps, progress: (String) -> Void = { _ in }) async -> LearningFiche {
        let started = Date()
        var fiche = LearningFiche(targetID: "app:" + app.bundleID, name: app.name, kind: .app, category: category, exploredAt: started, seconds: 0)
        if LearningCategory.menusOnlyApps.contains(app.bundleID) {
            // une messagerie n'est jamais mise devant : une discussion visible serait marquée comme lue
            progress("Lire les menus de \(app.name), sans la mettre devant…")
            if let read = await Self.readMenusQuietly(app) {
                fiche.commands = read.commands
                if read.openedByUs { fiche.notes.append("\(app.name) était fermée : ouverte cachée pour lire ses menus, puis refermée.") }
            } else { fiche.notes.append("\(app.name) ne s'est pas ouverte.") }
            fiche.notes.append("Messagerie : seuls ses menus sont lus, sans la mettre devant ni rien cliquer (une discussion visible serait marquée comme lue).")
            fiche.seconds = Int(Date().timeIntervalSince(started))
            return fiche
        }
        let wasRunning = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
        var running = wasRunning
        if running == nil {
            progress("Ouvrir \(app.name)…")
            let configuration = NSWorkspace.OpenConfiguration(); configuration.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
            for _ in 0..<40 where running == nil {
                try? await Task.sleep(for: .milliseconds(200))
                running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
            }
        } else {
            NSApp.yieldActivation(toApplicationWithBundleIdentifier: app.bundleID)
            let configuration = NSWorkspace.OpenConfiguration(); configuration.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: app.url, configuration: configuration)
        }
        guard let running else {
            fiche.notes.append("\(app.name) ne s'est pas ouverte.")
            fiche.seconds = Int(Date().timeIntervalSince(started))
            return fiche
        }
        try? await Task.sleep(for: .milliseconds(1500))
        // 1. les menus, fermés : la liste de toutes les commandes
        progress("Lire les menus de \(app.name)…")
        fiche.commands = Self.menuCommands(pid: running.processIdentifier)
        // 2. la fenêtre, en lecture ; puis ses onglets et sa barre latérale, remis comme avant
        let runtime = DesktopRuntime(allowedBundleIDs: [app.bundleID])
        if var scene = try? runtime.observe(bundleID: app.bundleID) {
            fiche.notes.append(Self.windowSummary(scene))
            let tabs = Self.tabs(in: scene)
            let originalTab = tabs.first { $0.selected }
            for (tabIndex, tab) in tabs.prefix(budget).enumerated() {
                let label = ProtectedGestures.visible(tab.label)
                let shown = Self.tabName(label, index: tabIndex)
                progress("\(app.name) : onglet \(shown)…")
                do {
                    guard let live = Self.tabs(in: scene).first(where: { ProtectedGestures.visible($0.label) == label }) else { throw DesktopRuntimeError.missingControl }
                    let before = ApplicationTargetResolver.fingerprint(scene)
                    try await runtime.press(controlID: live.id, in: scene)
                    try? await Task.sleep(for: .milliseconds(700))
                    scene = try runtime.observe(bundleID: app.bundleID)
                    if ApplicationTargetResolver.fingerprint(scene) != before { fiche.screens.append("onglet \(shown)"); fiche.succeeded.append("ouvrir l'onglet \(shown)") }
                    else { fiche.failed.append("onglet \(shown) : cliqué, mais rien n'a changé à l'écran") }
                } catch { fiche.failed.append("onglet \(shown) : \(error.localizedDescription.prefix(120))") }
            }
            if let originalTab, let fresh = try? runtime.observe(bundleID: app.bundleID),
               let back = Self.tabs(in: fresh).first(where: { ProtectedGestures.visible($0.label) == ProtectedGestures.visible(originalTab.label) }) {
                try? await runtime.press(controlID: back.id, in: fresh)
                scene = (try? runtime.observe(bundleID: app.bundleID)) ?? fresh
            }
            let rows = Self.sidebarRows(in: scene)
            let originalRow = rows.firstIndex { $0.selected }
            for (index, _) in rows.prefix(max(0, budget - min(budget, tabs.count))).enumerated() {
                // les noms des lignes (dossiers, boîtes) peuvent être personnels : seul leur rang est noté
                do {
                    let live = Self.sidebarRows(in: scene)
                    guard index < live.count else { break }
                    let before = ApplicationTargetResolver.fingerprint(scene)
                    try await runtime.press(controlID: live[index].id, in: scene)
                    try? await Task.sleep(for: .milliseconds(700))
                    scene = try runtime.observe(bundleID: app.bundleID)
                    if ApplicationTargetResolver.fingerprint(scene) != before { fiche.screens.append("ligne \(index + 1) de la barre latérale"); fiche.succeeded.append("ouvrir la ligne \(index + 1) de la barre latérale") }
                } catch { fiche.failed.append("ligne \(index + 1) de la barre latérale : \(error.localizedDescription.prefix(120))") }
            }
            if let originalRow, let fresh = try? runtime.observe(bundleID: app.bundleID) {
                let live = Self.sidebarRows(in: fresh)
                if originalRow < live.count { try? await runtime.press(controlID: live[originalRow].id, in: fresh) }
            }
        } else {
            fiche.notes.append("Aucune fenêtre lisible (l'app n'a pas de fenêtre ouverte) : seuls ses menus sont lus.")
        }
        if wasRunning == nil {
            running.terminate()
            fiche.notes.append("\(app.name) était fermée : rouverte pour l'exploration, puis refermée.")
        }
        fiche.seconds = Int(Date().timeIntervalSince(started))
        return fiche
    }
}

// MARK: - La campagne

@MainActor
enum LearningCampaign {
    static private(set) var isRunning = false

    /// La fiche d'un site, d'après ce que l'exploration a noté : liens suivis, liens en échec, recherche, cookies.
    nonisolated static func siteFiche(_ target: LearningTarget, started: Date, seconds: Int, opened: Bool, lines: [String], discovered: [String]) -> LearningFiche {
        var fiche = LearningFiche(targetID: target.id, name: target.name, kind: .site, category: target.category, exploredAt: started, seconds: seconds)
        fiche.screens = discovered
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("✓ ") { fiche.succeeded.append("suivre le lien " + trimmed.dropFirst(2)) }
            else if trimmed.hasPrefix("✗ ") { fiche.failed.append("lien " + trimmed.dropFirst(2)) }
            else if !trimmed.isEmpty { fiche.notes.append(trimmed) }
        }
        if opened, let search = target.search, lines.contains(where: { $0.contains("recherche « \(search) » : faite") }) {
            fiche.succeeded.insert("chercher « \(search) » dans le site", at: 0)
        }
        if lines.contains(where: { $0.contains("cookies :") && $0.contains("cliqué") }) { fiche.succeeded.insert("refuser les cookies", at: 0) }
        if !opened { fiche.failed.append("ouvrir le site") }
        return fiche
    }

    // MARK: Lire les menus de toutes les apps (D33, choix d'Alex du 04/12/2026 : « Les deux »)

    /// Jamais ouvertes pour lire leurs menus : installeurs, assistants, mises à jour, VPN, sauvegardes, VoiceAction.
    static let neverOpenWords = ["install", "uninstall", "desinstall", "migration", "boot camp", "bootcamp", "assistant", "updater",
                                 "mise a jour", "vpn", "time machine", "voiceaction"]

    /// Une app fermée n'est ouverte que si la personne l'a déjà ouverte elle-même (sinon le Mac peut demander une
    /// confirmation, ou l'app afficher un assistant de bienvenue), et si rien dans son nom ne dit « installeur ».
    static func mayOpen(_ app: MacApp) -> Bool {
        let words = " " + AllowedContacts.key(app.name + " " + app.bundleID.replacingOccurrences(of: ".", with: " ")) + " "
        guard !neverOpenWords.contains(where: { words.contains(" " + $0) || words.contains($0 + " ") }) else { return false }
        guard getxattr(app.url.path, "com.apple.quarantine", nil, 0, 0, 0) < 0 else { return false }   // téléchargée, jamais ouverte
        guard let item = MDItemCreateWithURL(nil, app.url as CFURL) else { return false }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) != nil
    }

    /// Lit les menus de toutes les apps installées, sans rien cliquer dedans : une app ouverte est lue telle quelle ;
    /// une app fermée est ouverte cachée, lue, puis refermée. Chaque app y gagne sa liste d'actions (à confirmer).
    /// Lancé par la personne seule ; « Arrêter l'action » l'arrête entre deux apps.
    static func readAllMenus(engine: ActionEngineStore, installed: [MacApp] = MacAppDirectory.installed(), store: LearningStore = LearningStore(),
                             actions: ActionListStore = ActionListStore(), progress: @escaping (Int, Int) -> Void = { _, _ in }) async -> (read: Int, skipped: Int) {
        guard !isRunning, LearningBench.current == nil, !engine.phase.isBusy, !engine.discoveryRunning else { return (0, 0) }
        isRunning = true
        defer { isRunning = false; LearningBench.stopRequested = false }
        let apps = installed.filter { $0.bundleID != Bundle.main.bundleIdentifier }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        engine.appendLog("Lecture des menus de toutes les apps, lancée par toi : \(apps.count) apps, rien n'y est cliqué.")
        let clicks = ApplicationTargetMemory().learnedClicks()
        var read = 0, skipped = 0
        for (index, app) in apps.enumerated() {
            if LearningBench.stopRequested { engine.appendLog("Lecture des menus arrêtée par toi."); break }
            progress(index, apps.count)
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
            guard running || mayOpen(app), let menus = await MacAppExplorer.readMenusQuietly(app), !menus.commands.isEmpty else { skipped += 1; continue }
            let target = LearningTarget.app(app)
            // une fiche existante (une vraie exploration) garde sa date et ses gestes : seules ses commandes changent
            var fiche = store.fiche(for: target.id)
                ?? LearningFiche(targetID: target.id, name: app.name, kind: .app, category: .macApps, exploredAt: Date(), seconds: 0, menusOnly: true)
            fiche.commands = menus.commands
            fiche.notes.removeAll { $0.hasPrefix("Menus lus ") }
            fiche.notes.append("Menus lus le \(Date().formatted(date: .numeric, time: .shortened)), sans rien cliquer" + (menus.openedByUs ? " (ouverte cachée, puis refermée)." : "."))
            _ = try? store.save(fiche)
            ActionListRefresher.refresh([target], learning: store, store: actions, clicks: clicks, isPersonal: engine.mentionsContact)
            read += 1
        }
        progress(apps.count, apps.count)
        engine.appendLog("Lecture des menus terminée : \(read) apps lues, \(skipped) sautées (jamais ouvertes par toi, installeurs, assistants, ou sans menu lisible).")
        return (read, skipped)
    }

    /// Explore ces cibles, une par une, et réécrit leurs fiches. Les sites passent par le banc (fenêtre privée, liens
    /// seulement) ; les apps par l'explorateur d'apps. « Arrêter l'action » arrête la campagne entre deux cibles.
    static func run(_ targets: [LearningTarget], engine: ActionEngineStore, store: LearningStore = LearningStore(),
                    installed: [MacApp] = MacAppDirectory.installed(), actions: ActionListStore = ActionListStore(),
                    onFiche: @escaping (LearningFiche) -> Void = { _ in }) async -> [LearningFiche] {
        guard !isRunning, !targets.isEmpty, LearningBench.current == nil, !engine.phase.isBusy, !engine.discoveryRunning else { return [] }
        isRunning = true
        defer { isRunning = false }
        let clicks = ApplicationTargetMemory().learnedClicks()
        var fiches: [LearningFiche] = []
        func keep(_ fiche: LearningFiche, _ target: LearningTarget) {
            _ = try? store.save(fiche)
            // D33 : la liste des actions possibles suit chaque fiche réécrite
            ActionListRefresher.refresh([target], learning: store, store: actions, clicks: clicks, isPersonal: engine.mentionsContact)
            onFiche(fiche); fiches.append(fiche)
        }
        engine.appendLog("Campagne d'apprentissage lancée par toi : \(targets.count) cibles (\(targets.filter { $0.kind == .site }.count) sites, \(targets.filter { $0.kind == .app }.count) apps).")
        // les sites d'abord, ensemble : une seule ouverture des fenêtres privées
        let sites = targets.filter { $0.kind == .site }
        if !sites.isEmpty {
            let explored = await LearningBench.exploreSites(engine: engine, sites: sites.map { .init(name: $0.name, url: $0.address, search: $0.search) })
            for (target, result) in zip(sites, explored) {
                let fiche = siteFiche(target, started: result.started, seconds: result.seconds, opened: result.opened, lines: result.lines, discovered: result.discovered)
                keep(fiche, target)
            }
        }
        for target in targets where target.kind == .app {
            if LearningBench.stopRequested { break }
            guard let app = installed.first(where: { $0.bundleID == target.address }) else {
                var fiche = LearningFiche(targetID: target.id, name: target.name, kind: .app, category: target.category, exploredAt: Date(), seconds: 0)
                fiche.notes.append("Cette app n'est plus installée sur ce Mac.")
                keep(fiche, target)
                continue
            }
            engine.appendLog("Apprentissage : exploration de \(app.name)…")
            let fiche = await MacAppExplorer().explore(app, category: target.category) { line in engine.appendLog("Apprentissage : " + line) }
            keep(fiche, target)
        }
        LearningBench.stopRequested = false
        engine.appendLog("Campagne d'apprentissage terminée : \(fiches.count) fiches mises à jour, \(fiches.map(\.featureCount).reduce(0, +)) fonctionnalités détectées.")
        return fiches
    }
}

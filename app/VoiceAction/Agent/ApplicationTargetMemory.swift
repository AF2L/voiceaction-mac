import Foundation
import CryptoKit

enum ApplicationMemoryRequest: Equatable {
    case learn(String), forget(String)
    static func parse(_ raw: String) -> Self? {
        let source = ApplicationUtterance.stripPoliteness(raw)
        if ApplicationUtterance.negated(source) { return nil }
        if let name = ApplicationUtterance.tail(source, pattern: #"^(?:retiens|memorise|apprends) (?:ce bouton|ce controle|ce lien|cette cible) (?:sous le nom|comme|avec le nom)(?:\s*:\s*|\s+)(.+)$"#) {
            return .learn(ApplicationCommandParser.clean(name))
        }
        if let name = ApplicationUtterance.tail(source, pattern: #"^oublie (?:le nom|la cible)(?:\s*:\s*|\s+)(.+)$"#) {
            return .forget(ApplicationCommandParser.clean(name))
        }
        return nil
    }
}

enum ApplicationMemoryFeedback {
    static func parse(_ text: String) -> Bool? {
        let normalized = ApplicationTargetResolver.normalized(ApplicationUtterance.stripPoliteness(text))
        if ["c'est le bon bouton", "c est le bon bouton", "c'est la bonne cible", "le clic est correct", "apprends ce geste"].contains(normalized) { return true }
        if ["ce n'est pas le bon bouton", "ce n est pas le bon bouton", "mauvais bouton", "mauvaise cible", "tu t'es trompe de bouton", "tu t es trompe de bouton",
            "non pas valide", "pas valide", "non ce n'est pas valide", "non ce n est pas valide", "c'est faux", "c est faux",
            "c'est pas ca", "c est pas ca", "pas le bon", "pas le bon bouton", "mauvais", "wrong button", "that's wrong", "that s wrong"].contains(normalized) { return false }
        return nil
    }
}

/// L'humain enseigne un nom. Seul un sélecteur sémantique est conservé :
/// aucun contenu de champ, capture, chemin de coordonnées ou suite d'actions.
@MainActor
final class ApplicationTargetMemory {
    struct Entry: Codable, Equatable {
        let alias: String
        let bundle: String
        let page: String?
        let role: String
        let label: String
        let identifier: String
        var destinationDigest: String? = nil
    }
    struct Experience: Codable, Equatable {
        let request: String
        let target: Entry
        var effect: String
        var successes: Int
        var failures: Int
        var usable: Bool
        var updated: Date
        /// Clics exécutés dont l'effet n'a pas pu être prouvé (absent des mémoires d'avant le 17/10).
        var uncertain: Int? = nil
        /// Ne pas refaire seul : écartée par l'humain ou la vérification visuelle ; ou cliquée sans
        /// preuve et jamais réussie — une fois suffit quand la cible a été devinée d'après une
        /// description (« le petit triangle », 17/10 : sinon le 3ᵉ essai pouvait recliquer la même),
        /// deux fois pour un nom exact dont l'effet peut être juste mais non prouvable.
        /// Une confirmation humaine la réhabilite.
        var excluded: Bool {
            guard !usable else { return false }
            if failures > 0 { return true }
            let label = ApplicationTargetResolver.normalized(target.label)
            // un nom dit contenu dans le libellé (« stockage » / « Espace de stockage ») n'est pas deviné
            let literal = label == request || (" " + label + " ").contains(" " + request + " ")
                || InterfaceVocabulary.matches(label, name: request, contains: true)
            return successes == 0 && (uncertain ?? 0) >= (literal ? 2 : 1)
        }
    }
    struct Event: Codable {
        let kind: String
        let bundle: String
        let status: String
        let date: Date
        /// Garde-fou qui a refusé (fichier:ligne), jamais le contenu de la consigne.
        var reason: String? = nil
    }
    struct Statistics {
        let aliases: Int
        let learned: Int
        let rejected: Int
        let events: Int
        var summary: String { "Mémoire : \(aliases) noms enseignés · \(learned) gestes appris · \(rejected) cibles écartées · \(events) actions observées" }
    }
    /// Échec qui revient au même endroit : à corriger dans le moteur, pas à retenter.
    struct RecurringFailure: Equatable {
        let reason: String
        let bundle: String
        let count: Int
    }
    private struct Archive: Codable {
        let version: Int
        var entries: [Entry]
        var experiences: [Experience]? = nil
        var events: [Event]? = nil
    }
    let file: URL
    private let temporary: Bool
    init(file: URL? = nil, temporary: Bool = false) {
        self.temporary = temporary
        self.file = file ?? (temporary ? FileManager.default.temporaryDirectory.appendingPathComponent("voiceaction-memory-\(UUID()).json") : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceAction/target-names.json")
        )
    }
    deinit { if temporary { try? FileManager.default.removeItem(at: file) } }
    /// Fichier de mémoire illisible mis de côté au dernier chargement (pour le journal).
    private(set) var quarantined: URL?
    private func archive() throws -> Archive {
        guard FileManager.default.fileExists(atPath: file.path) else { return Archive(version: 2, entries: []) }
        let data = try Data(contentsOf: file)
        if data.count <= 1_000_000, let archive = try? JSONDecoder().decode(Archive.self, from: data), [1, 2].contains(archive.version) { return archive }
        // Fichier abîmé, trop grand ou d'une version inconnue : le mettre de côté (jamais l'effacer)
        // et repartir d'une mémoire vide plutôt que priver chaque geste de mémoire.
        let aside = file.deletingPathExtension().appendingPathExtension("illisible-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: file, to: aside)
        quarantined = aside
        return Archive(version: 2, entries: [])
    }
    private func load() throws -> [Entry] { try archive().entries }
    /// Les clics appris, pour la liste des actions possibles (D33). Lecture seule.
    func learnedClicks() -> [LearnedClick] {
        ((try? archive())?.experiences ?? []).map {
            LearnedClick(bundle: $0.target.bundle, label: $0.target.label, role: $0.target.role, effect: $0.effect,
                         successes: $0.successes, failures: $0.failures, usable: $0.usable, updated: $0.updated, page: $0.target.page)
        }
    }
    private func save(_ entries: [Entry]) throws {
        var data = try archive(); data.entries = entries; try saveArchive(data)
    }
    private func saveArchive(_ archive: Archive) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let current = Archive(version: 2, entries: archive.entries, experiences: archive.experiences, events: archive.events)
        try JSONEncoder().encode(current).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    static func pageScope(_ scene: DesktopScene) throws -> String? {
        let browser = SupportedApplication.allCases.contains { $0.browser && $0.bundleID == scene.bundleID }
        guard browser else { return nil }
        guard let page = ApplicationContextAnchor.primaryPage(scene),
              var url = URLComponents(string: page.url), url.host != nil,
              ["http", "https"].contains(url.scheme ?? ""), url.user == nil, url.password == nil else {
            throw ApplicationActionError.notExecuted("La page n'est pas identifiable pour apprendre ce nom.")
        }
        url.query = nil; url.fragment = nil
        return url.string
    }
    /// Même application et même page ; ou même site (hôte) pour une page voisine du même site.
    private static func sameScope(_ entry: Entry, bundle: String, page: String?, siteWide: Bool) -> Bool {
        guard entry.bundle == bundle else { return false }
        if entry.page == page { return true }
        guard siteWide, let a = entry.page.flatMap(URL.init(string:))?.host, let b = page.flatMap(URL.init(string:))?.host else { return false }
        return a == b
    }
    /// Lecture de la mémoire : une page interne du navigateur (about:newtab) n'est pas identifiable ;
    /// la mémoire se met alors en retrait au lieu de bloquer le geste (18/10, Firefox).
    private static func readableScope(_ scene: DesktopScene) -> (ok: Bool, page: String?) {
        do { return (true, try pageScope(scene)) } catch { return (false, nil) }
    }
    private static func matches(_ entry: Entry, _ item: DesktopControl) -> Bool {
        item.enabled && item.role == entry.role && item.label == entry.label
            && (entry.identifier.isEmpty || item.identifier == entry.identifier)
            && (entry.destinationDigest == nil || entry.destinationDigest == Self.destinationDigest(item.url))
    }
    private static func destinationDigest(_ url: String) -> String? {
        guard !url.isEmpty else { return nil }
        return SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func sameTarget(_ a: Entry, _ b: Entry) -> Bool {
        a.bundle == b.bundle && a.page == b.page && a.role == b.role && a.label == b.label && a.identifier == b.identifier && a.destinationDigest == b.destinationDigest
    }
    private static func equivalentRequest(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        func description(_ text: String) -> ApplicationControlDescription {
            ApplicationControlDescription.parse(text) ?? .init(roles: ["AXButton", "AXLink", "AXTab", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton"], name: text, rank: nil, horizontal: nil, vertical: nil)
        }
        let left = description(a), right = description(b)
        // « brouillons » appris vaut pour « drafts » demandé, et l'inverse
        let sameName = left.name == right.name
            || InterfaceVocabulary.matches(left.name, name: right.name, contains: false)
        guard !left.name.isEmpty,
              sameName, left.rank == right.rank, left.horizontal == right.horizontal, left.vertical == right.vertical else { return false }
        switch (left.size, right.size) {
        case (nil, nil), (.small?, .small?), (.large?, .large?): return true
        default: return false
        }
    }
    func learn(_ name: String, item: DesktopControl, scene: DesktopScene) throws {
        let alias = ApplicationTargetResolver.normalized(name)
        guard (2...80).contains(alias.count), !ApplicationTargetResolver.protected(alias),
              !ApplicationTargetResolver.protected(item.label + " " + item.identifier + " " + item.visibleText.joined(separator: " ")),
              ["AXButton", "AXLink", "AXTab", "AXCheckBox", "AXRadioButton", "AXMenuButton", "AXPopUpButton"].contains(item.role),
              !item.identifier.isEmpty || !item.label.isEmpty else {
            throw ApplicationActionError.notExecuted("Ce nom ou ce contrôle ne peut pas être appris par ce prototype.")
        }
        let entry = Entry(alias: alias, bundle: scene.bundleID, page: try Self.pageScope(scene),
            role: item.role, label: item.label, identifier: item.identifier)
        guard scene.controls.filter({ Self.matches(entry, $0) }).count == 1 else {
            throw ApplicationActionError.notExecuted("Ce contrôle n'a pas une identité unique. Aucun nom mémorisé.")
        }
        var entries = try load()
        if let existing = entries.first(where: { $0.alias == alias && $0.bundle == entry.bundle && $0.page == entry.page }) {
            guard existing == entry else { throw ApplicationActionError.notExecuted("Ce nom désigne déjà une autre cible ici. Dis oublie le nom suivi de ce nom avant de le changer.") }
            return
        }
        guard entries.count < 500 else { throw ApplicationActionError.notExecuted("La mémoire contient déjà 500 noms. Oublie un nom avant d'en apprendre un autre.") }
        entries.append(entry); try save(entries)
    }
    func recall(_ name: String, scene: DesktopScene) throws -> [DesktopControl]? {
        let alias = ApplicationTargetResolver.normalized(name)
        let named = try load().filter { $0.alias == alias && $0.bundle == scene.bundleID }
        guard !named.isEmpty else { return nil }
        let scope = Self.readableScope(scene); guard scope.ok else { return nil }
        let pageScope = scope.page
        let entries = named.filter { $0.page == pageScope }
        guard !entries.isEmpty else { return nil }
        guard entries.count == 1 else { throw ApplicationActionError.notExecuted("Ce nom mémorisé est ambigu. Réapprends-le.") }
        let page = ApplicationContextAnchor.primaryPage(scene)
        let matches = scene.controls.filter { c in
            Self.matches(entries[0], c) && c.frame.map { scene.windowFrame?.contains(CGPoint(x: $0.midX, y: $0.midY)) == true } == true
                && (page == nil || c.parentPath?.contains(page!.id) == true)
        }
        guard matches.count == 1 else {
            throw ApplicationActionError.notExecuted("La cible mémorisée n'est plus unique ou visible. Redésigne-la ; aucun ancien clic rejoué.")
        }
        return matches
    }
    func forget(_ name: String, scene: DesktopScene) throws -> Bool {
        let alias = ApplicationTargetResolver.normalized(name), page = try Self.pageScope(scene)
        var data = try archive()
        let old = data.entries.count + (data.experiences?.count ?? 0)
        data.entries.removeAll { $0.alias == alias && $0.bundle == scene.bundleID && $0.page == page }
        data.experiences = (data.experiences ?? []).filter { !(Self.equivalentRequest($0.request, alias) && $0.target.bundle == scene.bundleID && $0.target.page == page) }
        guard old != data.entries.count + (data.experiences?.count ?? 0) else { return false }
        try saveArchive(data); return true
    }
    func statistics() throws -> Statistics {
        let data = try archive(), experiences = data.experiences ?? []
        return .init(aliases: data.entries.count, learned: experiences.filter(\.usable).count,
                     rejected: experiences.filter(\.excluded).count, events: data.events?.count ?? 0)
    }
    /// Audit sans corps de dictée, contenu de recherche ou coordonnées.
    func recordAction(_ command: ApplicationCommand, status: String, reason: String? = nil) throws {
        let kind: String
        switch command.operation {
        case .click: kind = "click"
        case .navigate: kind = "navigate"
        case .open: kind = "open"
        case .search: kind = "search"
        case .draft, .fill, .replaceDraft, .replaceDraftFragment: kind = "text"
        default: kind = "other"
        }
        var data = try archive(), events = data.events ?? []
        events.append(.init(kind: kind, bundle: command.app.bundleID, status: status, date: Date(), reason: reason))
        data.events = Array(events.suffix(500)); try saveArchive(data)
    }
    /// Causes d'échec revenues au moins `minimum` fois parmi les 500 dernières actions.
    func recurringFailures(minimum: Int = 3) throws -> [RecurringFailure] {
        let failed = (try archive().events ?? []).filter { $0.status == "failed" && $0.reason != nil }
        let groups = Dictionary(grouping: failed) { "\($0.reason!)|\($0.bundle)" }
        return groups.compactMap { key, events -> RecurringFailure? in
            guard events.count >= minimum else { return nil }
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            return .init(reason: parts[0], bundle: parts[1], count: events.count)
        }.sorted { ($0.count, $0.reason) > ($1.count, $1.reason) }
    }
    /// Cette cible a-t-elle déjà échoué pour cette demande ici ? (Ne pas reproduire l'erreur.)
    func exclusion(_ request: String, item: DesktopControl, scene: DesktopScene) throws -> Experience? {
        let normalized = ApplicationTargetResolver.normalized(request)
        let scope = Self.readableScope(scene); guard scope.ok else { return nil }
        let page = scope.page
        return (try archive().experiences ?? []).first { e in
            e.excluded && Self.equivalentRequest(e.request, normalized)
                && Self.sameScope(e.target, bundle: scene.bundleID, page: page, siteWide: true) && Self.matches(e.target, item)
        }
    }
    /// Retirer d'une liste de candidats ceux qui ont déjà échoué pour cette demande.
    func withoutExcluded(_ request: String, _ candidates: [DesktopControl], scene: DesktopScene) -> [DesktopControl] {
        candidates.filter { ((try? exclusion(request, item: $0, scene: scene)) ?? nil) == nil }
    }
    func recordTarget(_ request: String, item: DesktopControl, scene: DesktopScene, effect: String?, rejected: Bool = false) throws {
        let normalized = ApplicationTargetResolver.normalized(request)
        guard (2...200).contains(normalized.count), !ApplicationTargetResolver.protected(normalized),
              !ApplicationTargetResolver.protected(item.label + " " + item.identifier + " " + item.visibleText.joined(separator: " ")),
              !item.textInput, !item.label.isEmpty || !item.identifier.isEmpty else { return }
        let page = try Self.pageScope(scene)
        let target = Entry(alias: normalized, bundle: scene.bundleID, page: page, role: item.role, label: item.label, identifier: item.identifier, destinationDigest: Self.destinationDigest(item.url))
        guard scene.controls.filter({ Self.matches(target, $0) }).count == 1 else { return }
        var data = try archive(), experiences = data.experiences ?? []
        // Une autre cible pour la même demande invalide l'ancienne hypothèse.
        for i in experiences.indices where Self.equivalentRequest(experiences[i].request, normalized) && experiences[i].target.bundle == target.bundle && experiences[i].target.page == page && !Self.sameTarget(experiences[i].target, target) {
            experiences[i].usable = false
        }
        let i: Int
        if let existing = experiences.firstIndex(where: { Self.equivalentRequest($0.request, normalized) && Self.sameTarget($0.target, target) }) { i = existing }
        else {
            experiences.append(.init(request: normalized, target: target, effect: "unconfirmed", successes: 0, failures: 0, usable: false, updated: Date()))
            i = experiences.count - 1
        }
        if let effect, ["navigation", "selected", "expanded", "menu_visible", "native_heading", "reply_editor", "new_chat_view", "visual_verified", "human_confirmed", "dialog_opened", "title_changed", "toggled"].contains(effect), !rejected {
            experiences[i].effect = effect; experiences[i].successes += 1; experiences[i].usable = true
            // l'humain qui confirme lève une exclusion antérieure
            if effect == "human_confirmed" { experiences[i].failures = 0; experiences[i].uncertain = 0 }
        } else if rejected {
            experiences[i].failures += 1; experiences[i].usable = false
        } else {
            // clic exécuté sans preuve : compté, pour ne pas refaire le même essai indéfiniment
            experiences[i].effect = "unconfirmed"; experiences[i].usable = false
            experiences[i].uncertain = (experiences[i].uncertain ?? 0) + 1
        }
        experiences[i].updated = Date()
        data.experiences = Array(experiences.sorted { $0.updated < $1.updated }.suffix(500))
        try saveArchive(data)
    }
    func recallVerified(_ request: String, scene: DesktopScene) throws -> [DesktopControl]? {
        let normalized = ApplicationTargetResolver.normalized(request)
        let readable = Self.readableScope(scene); guard readable.ok else { return nil }
        let pageScope = readable.page
        let all = (try archive().experiences ?? []).filter { $0.usable && Self.equivalentRequest($0.request, normalized) }
        var entries = all.filter { Self.sameScope($0.target, bundle: scene.bundleID, page: pageScope, siteWide: false) }
        // Une page voisine du même site (Drive « Récents » après « Mon Drive ») : seulement un lien
        // vers la même adresse. Un bouton peut agir autrement d'une page à l'autre : il reste lié à sa page.
        if entries.isEmpty {
            entries = all.filter { $0.target.role == "AXLink" && $0.target.destinationDigest != nil
                && Self.sameScope($0.target, bundle: scene.bundleID, page: pageScope, siteWide: true) }
        }
        let targets = entries.reduce(into: [Entry]()) { acc, e in if !acc.contains(where: { Self.sameTarget($0, e.target) || ($0.role == e.target.role && $0.label == e.target.label && $0.identifier == e.target.identifier) }) { acc.append(e.target) } }
        guard targets.count == 1 else { return nil }
        let page = ApplicationContextAnchor.primaryPage(scene), scope = page?.frame ?? scene.windowFrame
        let description = ApplicationControlDescription.parse(request)
        let controls = scene.controls.filter { c in
            Self.matches(targets[0], c) && !ApplicationTargetResolver.protected(c.label + " " + c.identifier)
                && (description == nil || description!.roles.contains(c.role) || (c.role == "AXLink" && !description!.name.isEmpty && description!.roles.contains("AXButton"))
                    || (c.role == "AXStaticText" && c.identifier.hasPrefix("SidebarButton_") && !description!.roles.isDisjoint(with: ["AXButton", "AXTab"])))
                && c.frame.map { frame in scope?.contains(CGPoint(x: frame.midX, y: frame.midY)) == true && (scope.map { description?.contains(frame, in: $0) != false } ?? false) } == true
                && (page == nil || c.parentPath?.contains(page!.id) == true)
        }
        // Une ancienne expérience aide l'analyse ; elle ne force jamais une
        // cible absente, devenue ambiguë ou déplacée hors de la position dite.
        guard controls.count == 1 else { return nil }
        if description?.rank != nil || description?.size != nil {
            guard let fresh = try? ApplicationTargetResolver.clickCandidates(request, scene: scene), fresh.contains(where: { $0.id == controls[0].id }) else { return nil }
        }
        return controls
    }
    func hints(for request: String, scene: DesktopScene) throws -> String {
        let scope = Self.readableScope(scene); guard scope.ok else { return "[]" }
        let page = scope.page, query = ApplicationTargetResolver.normalized(request)
        let entries = (try archive().experiences ?? []).filter { Self.sameScope($0.target, bundle: scene.bundleID, page: page, siteWide: true) }
            .sorted { ($0.request == query ? 1 : 0, $0.updated) > ($1.request == query ? 1 : 0, $1.updated) }.prefix(8)
        let hints = entries.map { ["request": String($0.request.prefix(120)), "control": $0.target.label,
                                   "state": $0.usable ? "previously_verified" : ($0.excluded ? "rejected_do_not_repeat" : "unconfirmed"), "effect": $0.effect] }
        return String(decoding: try JSONSerialization.data(withJSONObject: hints), as: UTF8.self)
    }
    func speechNames(in scene: DesktopScene) throws -> [String] {
        let scope = Self.readableScope(scene); guard scope.ok else { return [] }
        let data = try archive(), page = scope.page
        let aliases = data.entries.filter { $0.bundle == scene.bundleID && $0.page == page }.map(\.alias)
        let learned = (data.experiences ?? []).filter { $0.usable && $0.target.bundle == scene.bundleID && $0.target.page == page }.map(\.request)
        return Array((aliases + learned).filter { $0.count <= 70 }.prefix(10))
    }
}

/// Une variation de texte quelconque n'est jamais une preuve d'apprentissage.
enum ApplicationClickLearningEvidence {
    static func prove(item: DesktopControl, before: DesktopScene, after: DesktopScene) -> String? {
        if before.bundleID == SupportedApplication.whatsapp.bundleID, after.bundleID == before.bundleID,
           item.identifier.hasPrefix("SidebarButton_"), !item.label.isEmpty {
            let name = ApplicationTargetResolver.normalized(item.label)
            let heading: (DesktopControl) -> Bool = { $0.enabled && $0.role == "AXHeading" && ApplicationTargetResolver.normalized($0.label) == name }
            if !before.controls.contains(where: heading), after.controls.filter(heading).count == 1 { return "native_heading" }
        }
        let same = after.controls.filter { $0.role == item.role && $0.label == item.label && (item.identifier.isEmpty || $0.identifier == item.identifier) }
        if same.count == 1, let current = same.first {
            if !item.selected && current.selected { return "selected" }
            // case ou radio du Web : l'état coché est dans la valeur (0 → 1), pas dans « sélectionné »
            if ["AXRadioButton", "AXCheckBox"].contains(item.role), let was = ApplicationFormResolver.checked(item),
               let now = ApplicationFormResolver.checked(current), was != now { return "selected" }
            if item.expanded != true && current.expanded == true { return "expanded" }
            // refermer un menu ouvert prouve aussi que c'était le bon bouton (17/10 : un menu resté
            // ouvert faisait compter un clic juste comme un échec)
            if item.expanded == true && current.expanded == false { return "expanded" }
            // Les vues de navigation web portent souvent la sélection sur
            // la ligne contenant le lien, plutôt que sur le lien lui-même.
            for row in before.controls where row.role == "AXRow" && !row.selected && item.parentPath?.contains(row.id) == true {
                let selectedRows = after.controls.filter { $0.role == row.role && $0.label == row.label && $0.identifier == row.identifier && $0.selected && current.parentPath?.contains($0.id) == true }
                if selectedRows.count == 1 { return "selected" }
            }
            let beforeMenus = Set(before.controls.filter { $0.role == "AXMenu" }.map { $0.label })
            if after.controls.contains(where: { menu in
                menu.role == "AXMenu" && !beforeMenus.contains(menu.label) && menu.frame.map { f in
                    after.windowFrame?.intersects(f) == true && (menu.parentPath?.contains(current.id) == true || current.frame?.insetBy(dx: -24, dy: -24).intersects(f) == true)
                } == true
            }) { return "menu_visible" }
        }
        if item.role == "AXLink", let url = URL(string: item.url), ["http", "https"].contains(url.scheme ?? ""),
           !ApplicationTargetResolver.navigationProof(before, url: url), ApplicationTargetResolver.navigationProof(after, url: url) { return "navigation" }
        // lien (ou ligne de menu latéral) sans adresse exposée : la page principale a changé d'adresse
        if ["AXLink", "AXRow"].contains(item.role), let a = ApplicationContextAnchor.primaryPage(before)?.url, let b = ApplicationContextAnchor.primaryPage(after)?.url,
           !a.isEmpty, !b.isEmpty, a != b, item.role == "AXLink" || URL(string: a)?.path != URL(string: b)?.path { return "navigation" }
        if ["repondre", "reply"].contains(ApplicationTargetResolver.normalized(item.label)),
           (try? ApplicationMailResolver.replyEditor(before)) == nil, (try? ApplicationMailResolver.replyEditor(after)) != nil { return "reply_editor" }
        // 28/11 (banc de Lia) : le bouton ne fait que changer le titre de la page. Même page, titre qui
        // change vraiment (pas seulement un compteur de chiffres) juste après le clic : preuve d'effet.
        if item.role == "AXButton", let a = ApplicationContextAnchor.primaryPage(before), let b = ApplicationContextAnchor.primaryPage(after), a.url == b.url {
            let letters = { (t: String) in ApplicationTargetResolver.normalized(t).filter { $0.isLetter || $0 == " " } }
            let titles = (letters(before.windowTitle + " " + a.label), letters(after.windowTitle + " " + b.label))
            if titles.0 != titles.1 { return "title_changed" }
        }
        // Exploration de WhatsApp, 04/12 : « Vous » ouvre les Réglages, « Sélecteur d'emoji » une bulle. Le contrôle cliqué
        // disparaît et presque tout ce qui se voit est nouveau : un panneau s'est ouvert par-dessus. C'est l'effet du clic.
        // (2e passage, 04/12 à 2 h 25 : la barre des menus du Mac, lue dans les deux scènes, faisait baisser la part du
        // nouveau sous le seuil ; elle n'est pas comptée.)
        let inWindow: (DesktopControl) -> Bool = { $0.role != "AXMenuBarItem" && $0.role != "AXMenuBar" && !$0.ancestors.contains("AXMenuBar") }
        if !after.controls.contains(where: { $0.role == item.role && $0.label == item.label }) {
            let seen = Set(before.controls.filter(inWindow).map { "\($0.role)|\($0.label)" })
            let shown = after.controls.filter(inWindow)
            let fresh = shown.filter { !seen.contains("\($0.role)|\($0.label)") }
            if fresh.filter(\.enabled).count >= 3, !shown.isEmpty, Double(fresh.count) / Double(shown.count) >= 0.6 { return "panel_opened" }
            // une autre fenêtre de la même app est devenue la fenêtre active (Réglages de WhatsApp)
            if let was = before.windowIdentity, let now = after.windowIdentity, !was.isEmpty, !now.isEmpty, now != was,
               after.bundleID == before.bundleID, fresh.filter(\.enabled).count >= 3 { return "window_opened" }
        }
        // une fenêtre, un dialogue ou une zone de rédaction apparaît (Gmail : Rédiger / Compose)
        let windows: (DesktopScene) -> Int = { s in s.controls.filter { ["AXDialog", "AXSheet", "AXWindow"].contains($0.role) }.count }
        if windows(after) > windows(before) { return "dialog_opened" }
        let editors: (DesktopScene) -> Int = { s in s.controls.filter { $0.role == "AXTextArea" && $0.enabled }.count }
        if editors(after) > editors(before) { return "dialog_opened" }
        // dialogue Web sans rôle de dialogue (Gmail « Create new label » → titre « New label », Cancel)
        let words = Set(ApplicationTargetResolver.normalized(item.label).split(separator: " ").map(String.init).filter { $0.count > 3 })
        let old = Set(before.controls.map { "\($0.role)|\($0.label)" })
        let appeared = after.controls.filter { !old.contains("\($0.role)|\($0.label)") }
        let newInputs = appeared.contains { $0.enabled && ["AXButton", "AXTextField", "AXTextArea", "AXComboBox"].contains($0.role) }
        if newInputs, appeared.contains(where: { $0.role == "AXHeading" && !words.isDisjoint(with: ApplicationTargetResolver.normalized($0.label).split(separator: " ").map(String.init)) }) { return "dialog_opened" }
        if appeared.contains(where: { $0.role == "AXButton" && ["annuler", "cancel"].contains(ApplicationTargetResolver.normalized($0.label)) }) { return "dialog_opened" }
        // bouton qui devient son contraire : « More labels » → « Less labels », Afficher → Masquer
        let opposites: [(String, String)] = [("more", "less"), ("plus", "moins"), ("afficher", "masquer"), ("show", "hide"), ("developper", "reduire"), ("expand", "collapse")]
        let clicked = ApplicationTargetResolver.normalized(item.label)
        if !after.controls.contains(where: { $0.role == item.role && $0.label == item.label }),
           appeared.contains(where: { c in c.role == item.role && opposites.contains { a, b in
               let l = ApplicationTargetResolver.normalized(c.label)
               return (clicked.contains(a) && l == clicked.replacingOccurrences(of: a, with: b)) || (clicked.contains(b) && l == clicked.replacingOccurrences(of: b, with: a))
           } }) { return "expanded" }
        // Ana, 02/12 (lecteur YouTube) : le bouton cliqué change de nom À LA MÊME PLACE (« Pause (k) » → « Lire (k) »).
        // Sans cette preuve, arrêter une vidéo prenait 13 s et finissait en pause humaine alors que la vidéo
        // s'arrêtait tout de suite. Même page, même rôle, même cadre, un autre nom, et l'ancien nom disparu.
        if ["AXButton", "AXMenuButton", "AXCheckBox"].contains(item.role), let frame = item.frame,
           ApplicationContextAnchor.primaryPage(before)?.url == ApplicationContextAnchor.primaryPage(after)?.url,
           !after.controls.contains(where: { $0.role == item.role && $0.label == item.label }) {
            let there = after.controls.filter { c in
                guard c.role == item.role, c.enabled, !c.label.isEmpty, c.label != item.label, let f = c.frame else { return false }
                return abs(f.minX - frame.minX) <= 2 && abs(f.minY - frame.minY) <= 2 && abs(f.width - frame.width) <= 4 && abs(f.height - frame.height) <= 4
            }
            if there.count == 1 { return "toggled" }
        }
        return nil
    }
}

/// Après la vérification visuelle, les témoins du résultat doivent rester
/// présents. Le chargement d'une liste ou d'un compteur sans rapport avec
/// le geste ne rend pas sa preuve caduque.
struct ApplicationVisualEffectAnchor {
    private struct Witness {
        let role: String, label: String, identifier: String, url: String
        let selected: Bool, expanded: Bool?
        func matches(_ control: DesktopControl) -> Bool {
            control.enabled && role == control.role && label == control.label
                && identifier == control.identifier && url == control.url
                && (!selected || control.selected) && (expanded != true || control.expanded == true)
        }
    }
    private let context: ApplicationContextAnchor
    private let pageURL: String?
    private let title: String
    private let witnesses: [Witness]
    init(before: DesktopScene, after: DesktopScene, item: DesktopControl) throws {
        context = try ApplicationContextAnchor(after)
        pageURL = ApplicationContextAnchor.primaryPage(after)?.url
        title = after.windowTitle
        let roles: Set<String> = ["AXButton", "AXLink", "AXTab", "AXMenu", "AXMenuItem", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXRadioButton", "AXDialog", "AXSheet"]
        witnesses = after.controls.filter { control in
            guard control.enabled, roles.contains(control.role) else { return false }
            let sameTarget = control.role == item.role && control.label == item.label && control.identifier == item.identifier
            let appeared = !before.controls.contains { old in
                old.role == control.role && old.label == control.label && old.identifier == control.identifier && old.url == control.url
            }
            return appeared || (sameTarget && (control.selected || control.expanded == true))
        }.map { .init(role: $0.role, label: $0.label, identifier: $0.identifier, url: $0.url, selected: $0.selected, expanded: $0.expanded) }
    }
    func matches(_ scene: DesktopScene) -> Bool {
        guard let fresh = try? ApplicationContextAnchor(scene),
              context.window == fresh.window, context.document == fresh.document,
              context.bundle == fresh.bundle, context.frame == fresh.frame,
              pageURL == ApplicationContextAnchor.primaryPage(scene)?.url,
              pageURL != nil || title == scene.windowTitle else { return false }
        return witnesses.allSatisfy { witness in scene.controls.contains(where: witness.matches) }
    }
}

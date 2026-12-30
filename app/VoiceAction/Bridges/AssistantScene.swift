import Foundation
import CoreGraphics

/// Scène compacte pour une IA (MCP v2, 16/10). Au lieu du JSON complet (cadres, ascendance,
/// identifiants… plusieurs milliers de jetons), une ligne par contrôle visible :
///   #12 lien « Drafts »
/// L'IA vise « #12 » ; VoiceAction retrouve CE contrôle (rôle, nom, identifiant, cadre) et
/// refuse s'il a bougé. Après un geste, seules les lignes qui ont changé sont renvoyées.
struct CompactScene: Sendable {
    struct Entry: Sendable {
        let number: Int
        let key: String          // identité stable pour les différences (sans numéro)
        let line: String         // « #12 lien « Drafts » »
        let label: String        // nom transmis au moteur pour le clic
        let reference: ApplicationControlReference
        // Ana, 01/12 : la même ligne en champs, pour un programme (rôle, nom, états, zone)
        var role = ""
        var name = ""
        var states: [String] = []
        var zone = ""
        var value: String?       // texte d'un champ, seulement avec include_values
        var frame: CGRect?       // cadre à l'écran (la porte « regarder » y pose le numéro)
    }
    let id: String
    /// D34 : n'importe quelle app — « whatsapp » ou « bundle:com.apple.Notes », et son nom affiché.
    let appKey: String
    let appName: String
    let header: [String]
    let entries: [Entry]
    let hidden: Int              // contrôles au-delà de la limite
    var moreBelow = false        // du contenu lu se trouve sous le bas de la fenêtre : défiler (scroll_down) en montrera plus
    var moreAbove = false
    var footer: String?
    /// Une feuille (« Enregistrer sous », « Ouvrir ») est ouverte : seuls ses contrôles répondent (bug d'Ana, 06/12).
    var sheetOpen = false
    /// Le cadre de la fenêtre lue (la porte « regarder » capture exactement celle-là).
    var windowFrame: CGRect?

    var text: String {
        var lines = header + entries.map(\.line)
        if let footer { lines.append(footer) }
        if hidden > 0 { lines.append("… \(hidden) autres contrôles non listés (augmente max, ou précise la zone).") }
        return lines.joined(separator: "\n")
    }
    func entry(_ number: Int) -> Entry? { entries.first { $0.number == number } }

    private static let roleNames: [String: String] = [
        "AXButton": "bouton", "AXLink": "lien", "AXTab": "onglet", "AXRadioButton": "choix",
        "AXCheckBox": "case", "AXPopUpButton": "liste", "AXMenuButton": "menu", "AXMenuItem": "élément de menu",
        "AXTextField": "champ", "AXTextArea": "zone de texte", "AXComboBox": "champ", "AXSearchField": "recherche",
        "AXRow": "ligne", "AXCell": "cellule", "AXDisclosureTriangle": "déplier",
        "AXStaticText": "texte", "AXHeading": "titre",
    ]
    private static let actionable: Set<String> = ["AXButton", "AXLink", "AXTab", "AXRadioButton", "AXCheckBox", "AXPopUpButton",
        "AXMenuButton", "AXMenuItem", "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXDisclosureTriangle"]

    private static let windowChrome: Set<String> = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"]

    @MainActor
    static func build(_ scene: DesktopScene, app: SupportedApplication, includeText: Bool = false,
                      includeValues: Bool = false, max: Int = 150) -> CompactScene {
        build(scene, appKey: app.rawValue, appName: app.name, includeText: includeText, includeValues: includeValues, max: max)
    }

    static func build(_ scene: DesktopScene, appKey: String, appName: String, includeText: Bool = false,
                      includeValues: Bool = false, max: Int = 150) -> CompactScene {
        let window = scene.windowFrame
        var picked: [(control: DesktopControl, name: String)] = []
        for c in scene.controls where c.enabled {
            let isText = ["AXStaticText", "AXHeading"].contains(c.role)
            guard actionable.contains(c.role) || (includeText && isText) || (c.role == "AXStaticText" && c.identifier.hasPrefix("SidebarButton_")) else { continue }
            if let w = window, let f = c.frame, !w.intersects(f) { continue }
            if let f = c.frame, f.width < 2 || f.height < 2 { continue }
            // boutons de fenêtre (fermer, réduire, agrandir) : du bruit pour une IA
            if windowChrome.contains(c.subrole) || c.label.hasPrefix("AX") { continue }
            let name = displayName(c)
            guard !name.isEmpty || c.textInput else { continue }
            picked.append((c, name))
        }
        // ordre de lecture : la feuille ouverte d'abord (rien d'autre ne répond), puis par rangées de 8 px, de gauche à droite
        picked.sort { a, b in
            let sa = scene.inTopSheet(a.control), sb = scene.inTopSheet(b.control)
            if sa != sb { return sa }
            let ya = Int((a.control.frame?.minY ?? 0) / 8), yb = Int((b.control.frame?.minY ?? 0) / 8)
            return ya != yb ? ya < yb : (a.control.frame?.minX ?? 0) < (b.control.frame?.minX ?? 0)
        }
        let duplicates = Dictionary(grouping: picked, by: { $0.control.role + "|" + norm($0.name) }).filter { $0.value.count > 1 }.keys
        var seen: [String: Int] = [:]
        var entries: [Entry] = []
        // Ana, 01/12 : dans une liste de mails, la case à cocher porte tout le texte de sa ligne et sortait en
        // « case », ce qui poussait à la cocher. Une case qui porte le libellé de sa ligne EST la ligne : rôle
        // « mail » (Gmail) ou « ligne », sans état coché ; act dessus ouvre le mail (lien du sujet), ne coche pas.
        let rowLabels = Set(scene.controls.filter { $0.role == "AXRow" && !$0.label.isEmpty }.map(\.label))
        let mailPage = ApplicationMailResolver.gmailURL(scene) != nil
        for (c, name) in picked.prefix(max) {
            let number = entries.count + 1
            let isRow = c.role == "AXCheckBox" && rowLabels.contains(c.label)
            let role = isRow ? (mailPage ? "mail" : "ligne") : (roleNames[c.role] ?? c.role.replacingOccurrences(of: "AX", with: "").lowercased())
            var shown = String(name.prefix(80)), states: [String] = []
            if isRow, mailPage, let row = scene.controls.first(where: { $0.role == "AXRow" && $0.label == c.label }) {
                let fields = ApplicationMailResolver.fields(row).filter { !["non lue", "lue", "unread", "read"].contains(norm($0)) }
                shown = String(fields.prefix(2).joined(separator: " — ").prefix(80))
                if ApplicationMailResolver.isUnread(row) { states.append("non lu") }
            }
            var zone = ""
            let dupKey = c.role + "|" + norm(name)
            if let f = c.frame, let w = window { zone = position(f, in: w) }
            if c.selected { states.append("sélectionné") }
            if scene.inTopSheet(c) { states.append("feuille") }
            if c.role == "AXCheckBox", !isRow { states.append(c.value == "1" ? "coché" : "non coché") }
            if c.expanded == true { states.append("ouvert") }
            var line = "#\(number) \(role)" + (shown.isEmpty ? " (sans nom)" : " « \(shown) »")
            if duplicates.contains(dupKey), !zone.isEmpty { line += " (\(zone))" }
            line += states.map { " [\($0)]" }.joined()
            // banc du 13/12 : l'option choisie d'une liste (« Trier par : Mis en avant »), pour le cerveau et la preuve
            if c.role == "AXPopUpButton", !c.value.isEmpty, norm(c.value) != norm(name) {
                line += " = « \(c.value.prefix(60))\(c.value.count > 60 ? "…" : "") »"
                states.append("choisi : \(c.value.prefix(60))")   // aussi dans « entries » (ce qu'Ana lit)
            }
            if c.textInput {
                if includeValues, !c.value.isEmpty { line += " = « \(c.value.prefix(60))\(c.value.count > 60 ? "…" : "") »" }
                else if !c.value.isEmpty { line += " [rempli]"; states.append("rempli") }
            }
            let occurrence = seen[dupKey, default: 0]; seen[dupKey] = occurrence + 1
            var entry = Entry(number: number, key: "\(dupKey)|\(c.identifier)|\(occurrence)", line: line,
                              label: name.isEmpty ? c.label : name, reference: ApplicationControlReference(c))
            entry.role = role; entry.name = shown; entry.states = states; entry.zone = zone; entry.frame = c.frame
            if includeValues, c.textInput { entry.value = String(c.value.prefix(4000)) }
            entries.append(entry)
        }
        var header = ["\(appName) · fenêtre « \(scene.windowTitle.prefix(80)) »"]
        // adresse sans schéma ni paramètres (URLComponents garde la barre finale, URL.path non)
        if let page = ApplicationContextAnchor.primaryPage(scene)?.url, let u = URLComponents(string: page) {
            header.append("page : \(u.host ?? "")\(u.path)\(u.fragment.map { "#" + $0 } ?? "")")
        }
        if scene.sheetOpen {
            let cancel = scene.sheetCancelButton.map { " ; dismiss appuie sur « \(displayName($0)) » et la referme sans rien enregistrer" } ?? " ; aucun bouton Annuler lisible"
            header.append("feuille ouverte devant la fenêtre : seuls ses contrôles [feuille] répondent\(cancel).")
        }
        header.append("\(picked.count) contrôles — vise un numéro (#12) avec act ; numéros valables pour cette scène seulement.")
        var compact = CompactScene(id: String(UUID().uuidString.prefix(8)).lowercased(), appKey: appKey, appName: appName, header: header,
                                   entries: entries, hidden: Swift.max(0, picked.count - max))
        compact.sheetOpen = scene.sheetOpen
        compact.windowFrame = scene.windowFrame
        if let w = window {
            let frames = scene.controls.filter { ["AXRow", "AXLink", "AXButton", "AXHeading", "AXStaticText"].contains($0.role) }.compactMap(\.frame)
            compact.moreBelow = frames.contains { $0.minY >= w.maxY }
            compact.moreAbove = frames.contains { $0.maxY <= w.minY && $0.height > 1 }
        }
        if compact.moreBelow { compact.footer = "↓ la page continue plus bas (action scroll_down)." }
        return compact
    }

    /// Lignes ajoutées (avec leur nouveau numéro) et retirées depuis `previous`.
    func changes(since previous: CompactScene?) -> String {
        guard let previous, previous.appKey == appKey else { return "(première scène)\n" + text }
        // nouvelle page ou fenêtre : l'ancienne liste ne sert plus, la nouvelle scène si
        if previous.header.prefix(2) != header.prefix(2) { return "(nouvelle page)\n" + text }
        let before = Set(previous.entries.map(\.key)), after = Set(entries.map(\.key))
        var out = entries.filter { !before.contains($0.key) }.map { "+ " + $0.line }
        let gone = previous.entries.filter { !after.contains($0.key) }
        if gone.count > 8 { out.append("− \(gone.count) contrôles disparus") }
        else { out += gone.map { "− " + $0.line.replacingOccurrences(of: #"^#\d+ "#, with: "", options: .regularExpression) } }
        if out.isEmpty { return "(aucun changement visible)" }
        if out.count > 40 { return "(beaucoup de changements)\n" + text }
        return out.joined(separator: "\n")
    }

    static func displayName(_ c: DesktopControl) -> String {
        for candidate in [c.label] + c.visibleText + [c.help] {
            let t = candidate.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
                // onglets Chrome : « … - Utilisation de la mémoire - 84,2 Mo » = bruit
                .replacingOccurrences(of: #"\s*-\s*(?:Utilisation de la mémoire|Memory usage)\s*-\s*[\d.,]+\s*\S+$"#, with: "", options: .regularExpression)
            if !t.isEmpty { return t }
        }
        return ""
    }
    /// Espaces insécables ramenées à une espace : Drive écrit « Mon\u{00A0}Drive » (essai MCP 16/10).
    static func norm(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private static func position(_ f: CGRect, in w: CGRect) -> String {
        let x = (f.midX - w.minX) / max(w.width, 1), y = (f.midY - w.minY) / max(w.height, 1)
        let v = y < 0.34 ? "haut" : (y < 0.67 ? "milieu" : "bas")
        let h = x < 0.34 ? "gauche" : (x < 0.67 ? "centre" : "droite")
        return "\(v) \(h)"
    }
}

/// Effet attendu déclaré par l'IA, VÉRIFIÉ par VoiceAction sur une observation fraîche.
/// Une seule clé : url_contains, title_contains, text_visible, control_visible, control_gone.
struct AssistantCondition: Sendable, Equatable {
    enum Kind: String, CaseIterable, Sendable { case urlContains = "url_contains", titleContains = "title_contains", textVisible = "text_visible", controlVisible = "control_visible", controlGone = "control_gone" }
    let kind: Kind
    let needle: String

    init(kind: Kind, needle: String) { self.kind = kind; self.needle = needle }
    init(_ value: AssistantJSON?) throws {
        guard let o = value?.object, o.count == 1, let (key, raw) = o.first, let kind = Kind(rawValue: key),
              let needle = raw.string?.trimmingCharacters(in: .whitespacesAndNewlines), needle.count >= 2, needle.count <= 256 else {
            throw AssistantBridgeError.invalid("La condition contient exactement une clé parmi " + Kind.allCases.map(\.rawValue).joined(separator: ", ") + ", avec un texte de 2 à 256 caractères.")
        }
        self.kind = kind; self.needle = needle
    }
    var description: String { "\(kind.rawValue) « \(needle) »" }

    /// Nom de contrôle : identique, contenu en mots entiers (« Récents » ⊂ « Éléments récents »),
    /// ou équivalent français ↔ anglais (« Recent ») — comme le moteur de clic (essai 16/10, Drive FR).
    static func nameMatches(_ label: String, _ needle: String) -> Bool {
        let l = InterfaceVocabulary.singular(label), n = InterfaceVocabulary.singular(needle)
        if l == n || (" " + l + " ").contains(" " + n + " ") { return true }
        return InterfaceVocabulary.matches(label, name: needle, contains: true)
    }

    @MainActor
    func holds(in scene: DesktopScene) -> Bool {
        let n = CompactScene.norm(needle)
        func visible(_ c: DesktopControl) -> Bool {
            guard let w = scene.windowFrame, let f = c.frame else { return true }
            return w.intersects(f)
        }
        switch kind {
        case .urlContains:
            let urls = [ApplicationContextAnchor.primaryPage(scene)?.url, scene.windowURL, scene.documentURL].compactMap { $0 }
            return urls.contains { CompactScene.norm($0).contains(n) }
        case .titleContains:
            return CompactScene.norm(scene.windowTitle).contains(n)
        case .textVisible:
            return scene.controls.contains { c in visible(c) && ([c.label, c.value] + c.visibleText).contains { CompactScene.norm($0).contains(n) } }
        case .controlVisible, .controlGone:
            let present = scene.controls.contains { c in
                c.enabled && visible(c) && c.role != "AXStaticText" && c.role != "AXWebArea"
                    && ([c.label] + c.visibleText).contains { Self.nameMatches(CompactScene.norm($0), n) }
            }
            return kind == .controlVisible ? present : !present
        }
    }
}

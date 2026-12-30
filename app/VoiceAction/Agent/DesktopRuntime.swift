import AppKit
import ApplicationServices
import Carbon

struct DesktopControl: Codable, Sendable, Equatable {
    let id: Int
    let role: String
    let label: String
    let value: String
    let actions: [String]
    let editable: Bool
    let enabled: Bool
    var subrole: String = ""
    var identifier: String = ""
    var ancestors: [String] = []
    var url: String = ""
    var selected: Bool = false
    var help: String = ""
    var frame: CGRect? = nil
    var collectionPath: [String]? = nil
    var parentPath: [Int]? = nil
    /// Texte lu dans les pixels de cette observation, jamais une identité AX.
    var visibleText: [String] = []
    var expanded: Bool? = nil
    var textInput: Bool { ["AXTextField", "AXTextArea", "AXComboBox"].contains(role) || (role == "AXStaticText" && identifier == "TokenizedSearchBar_TextView") }
}

struct DesktopScene: Codable, Sendable {
    let revision: UUID
    let bundleID: String
    let windowTitle: String
    let controls: [DesktopControl]
    var documentURL: String = ""
    var windowURL: String = ""
    var windowFrame: CGRect? = nil
    var windowIdentity: String? = nil
    var documentIdentity: String? = nil
    var focusedControlID: Int? = nil
    /// Les feuilles ouvertes (« Enregistrer sous », « Ouvrir ») : identifiants de parcours de chaque feuille. Un contrôle
    /// est dans une feuille si l'un d'eux est dans son `parentPath`.
    var sheetIDs: Set<Int> = []
    /// Les boutons que la feuille elle-même désigne comme son « Annuler » (attribut AXCancelButton, sans dépendre de la langue).
    var sheetCancelIDs: Set<Int> = []
    /// Le nombre de feuilles trouvées (éléments AX distincts) : une feuille refermée se prouve par sa disparition, jamais par
    /// des boutons qu'une lecture aurait manqués (relecture à froid, 06/12).
    var sheetCount: Int = 0

    var digest: String {
        "App: \(bundleID)\nFenêtre: \(windowTitle)\n" + controls.map {
            "[\($0.id)] \($0.role) \($0.label) valeur=\($0.value) actions=\($0.actions.joined(separator: ",")) editable=\($0.editable) actif=\($0.enabled)"
        }.joined(separator: "\n")
    }
}

extension DesktopScene {
    /// Une feuille (« Enregistrer sous », « Ouvrir », « Exporter… ») est ouverte devant la fenêtre : rien d'autre n'y répond.
    var sheetOpen: Bool { sheetCount > 0 || !sheetIDs.isEmpty }
    /// Combien de feuilles entourent ce contrôle : 0 hors feuille, 2 dans une feuille posée sur une autre.
    func sheetLevel(_ control: DesktopControl) -> Int { (control.parentPath ?? []).reduce(0) { $0 + (sheetIDs.contains($1) ? 1 : 0) } }
    func inSheet(_ control: DesktopControl) -> Bool { sheetLevel(control) > 0 }
    /// Dans la feuille du dessus, la seule qui répond (une feuille posée sur une autre bloque celle du dessous).
    func inTopSheet(_ control: DesktopControl) -> Bool { let level = sheetLevel(control); return level > 0 && level == sheetDepth }
    /// La feuille la plus haute (0 : aucune feuille lue).
    var sheetDepth: Int { controls.map(sheetLevel).max() ?? 0 }
    /// Le bouton « Annuler » de la feuille du dessus : celui que la feuille désigne elle-même, sinon un bouton nommé
    /// Annuler ou Cancel. Appuyer dessus referme la feuille sans rien enregistrer ni ouvrir.
    var sheetCancelButton: DesktopControl? {
        let depth = sheetDepth
        guard depth > 0 else { return nil }
        let top = controls.filter { $0.role == "AXButton" && $0.enabled && sheetLevel($0) == depth }
        if let named = top.first(where: { sheetCancelIDs.contains($0.id) }) { return named }
        return top.first { ["annuler", "cancel"].contains(ApplicationTargetResolver.normalized($0.label)) }
    }
}

/// Les frappes et clics que VoiceAction simule elle-même (revue de sécurité du 06/12) : ils ne comptent jamais comme une
/// présence d'Alex. Tout événement posté par l'app passe par `postSynthetic`, qui note l'heure (un test garde-fou l'exige).
enum SyntheticInput {
    nonisolated(unsafe) static var last: Date = .distantPast
    /// Le temps depuis la dernière entrée PHYSIQUE : si le dernier événement vu par le système est arrivé pendant ou juste
    /// après un geste de VoiceAction, il peut être le sien : la personne est tenue pour absente.
    static func humanSeconds(lastEventSecondsAgo seconds: TimeInterval, lastSynthetic: Date = last, now: Date = Date()) -> TimeInterval {
        guard seconds.isFinite else { return .infinity }
        let eventAt = now.addingTimeInterval(-seconds)
        return eventAt <= lastSynthetic.addingTimeInterval(0.5) ? .infinity : seconds
    }
}

extension CGEvent {
    func postSynthetic(tap: CGEventTapLocation) { SyntheticInput.last = Date(); post(tap: tap) }
    func postSyntheticToPid(_ pid: pid_t) { SyntheticInput.last = Date(); postToPid(pid) }
}

/// Refermer une feuille par son Annuler (bug d'Ana, 06/12) : partagé par le pilote des 8 apps et les bras des apps confiées.
/// Le ferme-fenêtres des pages (11/12/2026, Alex : « elle doit aussi apprendre à fermer les pop-up qui peuvent gêner la
/// navigation »). Deux cas, rien d'autre :
/// 1. une bannière de cookies : son bouton qui REFUSE (le choix le plus discret), seulement si un bouton d'acceptation est à
///    côté (sinon ce n'est pas une bannière) ; jamais « Accepter » ;
/// 2. une fenêtre de dialogue de la page (role="dialog" : newsletter, promotion, « Article ajouté ») : son bouton de fermeture
///    (« Fermer », « × », « Non merci », « Plus tard »…), DANS le dialogue. Sur demande expresse (« ferme la pop-up »), aussi un
///    bouton de fermeture seul de la page.
/// Toujours dans la page principale (jamais la barre de Chrome, où « Fermer » ferme l'onglet), jamais un contrôle protégé.
enum PopupCloser {
    static let dialogSubroles: Set<String> = ["AXApplicationDialog", "AXApplicationAlertDialog"]
    static let closeNames: Set<String> = ["fermer", "close", "x", "×", "✕", "✖", "fermer la fenetre", "fermer la popup", "fermer la pop up",
                                          "fermer la boite de dialogue", "fermer le dialogue", "fermer la modale", "close dialog", "close modal",
                                          "close popup", "non merci", "no thanks", "no thank you", "plus tard", "pas maintenant", "maybe later",
                                          "not now", "ignorer", "dismiss", "fermer la banniere", "fermer la publicite", "continuer sans accepter",
                                          "continuer mes achats", "continuer vos achats", "continue shopping", "annuler"]
    private static let acceptHints = ["accepter", "accept", "j accepte", "tout accepter", "accept all", "ok pour moi", "d accord", "agree", "allow all"]

    static func words(_ label: String) -> String { VoiceConfirmation.normalized(ProtectedGestures.visible(label)) }
    /// « clique sur Tout accepter » : le choix d'Alex ; on ne refuse pas les cookies juste avant.
    static func isAccept(_ label: String) -> Bool { acceptHints.contains { words(label) == $0 || words(label).hasPrefix($0 + " ") } }

    /// La page principale et son cadre ; sans page, rien (une app sans page n'a pas de pop-up web).
    static func page(_ scene: DesktopScene) -> DesktopControl? { ApplicationContextAnchor.primaryPage(scene) }

    static func inPage(_ c: DesktopControl, _ page: DesktopControl) -> Bool {
        if c.parentPath?.contains(page.id) == true { return true }
        guard let f = c.frame, let p = page.frame else { return false }
        return p.insetBy(dx: -1, dy: -1).contains(CGPoint(x: f.midX, y: f.midY))
    }

    @MainActor static func safe(_ c: DesktopControl) -> Bool {
        c.enabled && ["AXButton", "AXLink"].contains(c.role) && !ApplicationTargetResolver.protectedControl(c)
            && !AnyAppArms.risky([c.label, c.help, c.identifier].joined(separator: " "))
    }

    private static let consentWords = ["cookie", "cookies", "consentement", "consent", "confidentialite", "privacy", "traceurs", "rgpd", "gdpr",
                                       "donnees personnelles", "vie privee", "partenaires"]

    /// Le bouton qui refuse les cookies, s'il y a une VRAIE bannière (relecture à froid du 11/12 : une invitation à une réunion
    /// porte aussi « Accepter » et « Refuser ») : le refus et l'acceptation dans le MÊME conteneur de la page, et ce conteneur
    /// parle de cookies, de consentement ou de confidentialité.
    @MainActor static func cookieRefusal(_ scene: DesktopScene) -> DesktopControl? {
        guard let page = page(scene) else { return nil }
        let inside = scene.controls.filter { inPage($0, page) }
        let accepts = inside.filter { c in c.role == "AXButton" && acceptHints.contains { words(c.label) == $0 || words(c.label).hasPrefix($0 + " ") } }
        for refusal in inside where safe(refusal) && refusal.role == "AXButton" && LearningBench.cookieRefusals.contains(words(refusal.label)) {
            for accept in accepts {
                guard let box = commonContainer(refusal, accept, page: page) else { continue }
                let text = scene.controls.filter { $0.id == box || $0.parentPath?.contains(box) == true }
                    .map { words([$0.label, $0.value, $0.help, $0.visibleText.joined(separator: " ")].joined(separator: " ")) }.joined(separator: " ")
                if consentWords.contains(where: { " \(text) ".contains(" \($0) ") }) { return refusal }
            }
        }
        return nil
    }

    /// Le plus proche conteneur commun à deux contrôles, sous la page (jamais la page entière).
    static func commonContainer(_ a: DesktopControl, _ b: DesktopControl, page: DesktopControl) -> Int? {
        guard let pa = a.parentPath, let pb = b.parentPath else { return nil }
        let common = pa.filter { pb.contains($0) && $0 != page.id }
        return common.last
    }

    /// Les dialogues ouverts dans la page.
    static func dialogs(_ scene: DesktopScene, page: DesktopControl) -> [DesktopControl] {
        scene.controls.filter { ($0.role == "AXDialog" || dialogSubroles.contains($0.subrole)) && inPage($0, page) }
    }

    static func inside(_ c: DesktopControl, _ dialog: DesktopControl) -> Bool {
        if c.parentPath?.contains(dialog.id) == true { return true }
        guard let f = c.frame, let d = dialog.frame else { return false }
        return d.insetBy(dx: -2, dy: -2).contains(CGPoint(x: f.midX, y: f.midY))
    }

    /// Ce qu'il faut presser pour dégager la page, ou nil. `asked` : Alex (ou Ana) a demandé de fermer une fenêtre.
    @MainActor static func target(_ scene: DesktopScene, asked: Bool = false) -> DesktopControl? {
        if let refusal = cookieRefusal(scene) { return refusal }
        guard let page = page(scene) else { return nil }
        let closers = scene.controls.filter { safe($0) && inPage($0, page) && closeNames.contains(words($0.label.isEmpty ? $0.help : $0.label)) }
        for dialog in dialogs(scene, page: page).reversed() {   // le dialogue le plus récent (lu en dernier) d'abord
            let mine = closers.filter { inside($0, dialog) }
            // « Fermer » ou « × » avant « Non merci », avant « Continuer mes achats » : l'ordre de la liste des noms
            if let best = mine.min(by: { rank($0) < rank($1) }) { return best }
        }
        guard asked else { return nil }
        let strong = closers.filter { ["fermer", "close", "x", "×", "✕", "✖", "fermer la fenetre", "fermer la popup", "fermer la pop up",
                                       "close popup", "close dialog", "close modal", "fermer la publicite", "fermer la banniere", "non merci", "no thanks"]
            .contains(words($0.label.isEmpty ? $0.help : $0.label)) }
        return strong.count == 1 ? strong[0] : nil   // plusieurs « Fermer » sans dialogue : ne pas deviner
    }

    private static func rank(_ c: DesktopControl) -> Int {
        let order = ["fermer", "close", "×", "✕", "✖", "x", "fermer la fenetre", "fermer la popup", "fermer la pop up", "close popup",
                     "close dialog", "close modal", "non merci", "no thanks", "no thank you", "plus tard", "pas maintenant", "maybe later",
                     "not now", "ignorer", "dismiss", "continuer mes achats", "continuer vos achats", "continue shopping", "annuler", "retour"]
        return order.firstIndex(of: words(c.label.isEmpty ? c.help : c.label)) ?? order.count
    }

    /// Fermé : le contrôle pressé n'est plus là (ou son dialogue), vu deux lectures de suite, en 3 s au plus.
    @MainActor static func confirm(_ pressed: DesktopControl, after before: DesktopScene, observe: () async throws -> DesktopScene) async -> Bool {
        let deadline = Date().addingTimeInterval(3)
        var gone = 0
        while Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
            guard let fresh = try? await observe() else { gone = 0; continue }
            let still = fresh.controls.contains { $0.role == pressed.role && $0.label == pressed.label && $0.frame == pressed.frame }
            if still { gone = 0 } else { gone += 1; if gone >= 2 { return true } }
        }
        return false
    }
}

enum SheetCloser {
    /// La fenêtre active est-elle un panneau à traiter comme une feuille ? Mesuré dans le vrai TextEdit (diagnostics du 06/12) :
    /// le panneau « Ouvrir » est une fenêtre ORDINAIRE (AXStandardWindow), sans Annuler désigné ni état modal ; ce qui le
    /// distingue est l'identifiant qu'AppKit lui donne dans toutes les langues, « open-panel » (et « save-panel » pour
    /// « Enregistrer »). Une fenêtre qui désigne son propre Annuler le presse aussi sur Échap : la traiter pareil revient au même.
    static func isPanel(role: String, identifier: String, designatesCancel: Bool) -> Bool {
        if role == "AXSheet" { return true }
        guard [kAXWindowRole as String, "AXDialog"].contains(role) else { return false }
        return designatesCancel || ["open-panel", "save-panel"].contains(identifier)
    }
    /// Un menu est ouvert (même dans la feuille) : Échap le referme d'abord, sans annuler toute la feuille.
    static func menuOpen(_ scene: DesktopScene) -> Bool { scene.controls.contains { $0.role == "AXMenuItem" } }
    /// Le bouton à presser : l'Annuler de la feuille du dessus, s'il n'a rien de risqué. Sinon nil : Échap, comme avant.
    @MainActor static func target(_ scene: DesktopScene) -> DesktopControl? {
        guard scene.sheetOpen, !menuOpen(scene), let cancel = scene.sheetCancelButton else { return nil }
        let shown = [cancel.label, cancel.help, cancel.identifier, cancel.visibleText.joined(separator: " ")].joined(separator: " ")
        if AnyAppArms.risky(shown) || ApplicationTargetResolver.protectedControl(cancel) { return nil }
        return cancel
    }
    enum Outcome: Equatable { case closed(stillOpen: Bool), appWithoutWindow, stillOpen }
    /// Relire jusqu'à 3 s. Fermée : moins de feuilles qu'avant (ou aucune), vu deux lectures de suite ; ou l'app n'a plus de
    /// fenêtre (le panneau « Ouvrir » du lancement refermé), vu deux lectures de suite. Une lecture ratée ne prouve rien.
    @MainActor static func confirm(after before: DesktopScene, observe: () async throws -> DesktopScene,
                                   pause: Duration = .milliseconds(150), seconds: Double = 3) async -> Outcome {
        let deadline = Date().addingTimeInterval(seconds)
        var windowless = 0, gone = 0
        while Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: pause)
            do {
                let fresh = try await observe()
                windowless = 0
                if !fresh.sheetOpen || fresh.sheetCount < before.sheetCount {
                    gone += 1
                    if gone >= 2 { return .closed(stillOpen: fresh.sheetOpen) }
                } else { gone = 0 }
            } catch DesktopRuntimeError.missingControl {
                gone = 0; windowless += 1
                if windowless >= 2 { return .appWithoutWindow }
            } catch DesktopRuntimeError.timedOut {
                return .appWithoutWindow   // le pilote a déjà attendu 4 s une fenêtre active
            } catch { gone = 0; windowless = 0 }
        }
        return .stillOpen
    }
}

enum DesktopWindowGeometry {
    /// WindowServer inclut parfois un bord d'un point que le cadre AX omet.
    /// Comparer les quatre bords, puis exiger une seule fenêtre correspondante.
    static func matches(_ accessibility: CGRect, _ system: CGRect) -> Bool {
        abs(accessibility.minX - system.minX) <= 1.5 && abs(accessibility.minY - system.minY) <= 1.5
            && abs(accessibility.maxX - system.maxX) <= 1.5 && abs(accessibility.maxY - system.maxY) <= 1.5
    }

    /// Banc autonome du 13/12 : deux fenêtres de Chrome agrandies au même endroit ont EXACTEMENT le même cadre
    /// (0, 33, 1470, 956) ; exiger une seule correspondance bloquait tout geste (« navigateur au premier plan » jamais
    /// atteint). La liste du WindowServer va de l'avant vers l'arrière : la première fenêtre du processus qui a ce cadre
    /// est celle que l'on voit, celle qui a le focus et qui reçoit le clic. Aucune correspondance : nil.
    static func frontmostMatch(_ windows: [[String: Any]], pid: pid_t, frame: CGRect) -> Int64? {
        for info in windows {
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  matches(frame, rect) else { continue }
            return (info[kCGWindowNumber as String] as? NSNumber)?.int64Value
        }
        return nil
    }
}

enum DesktopRuntimeError: LocalizedError {
    case permission, outsideScope, staleScene, changedTarget, missingControl, unsupported, timedOut, cannotCloseExisting, alreadyActive

    /// Diagnostic 16/10 : `changedTarget` est levé à ~45 endroits ; le premier essai au micro
    /// n'a laissé que « l'application ou le contrôle a changé ». On garde QUEL garde-fou a
    /// refusé et ce qui différait, pour corriger la cause plutôt que relâcher à l'aveugle.
    nonisolated(unsafe) static var lastReason: String?
    static func changed(_ why: String = "", file: String = #fileID, line: Int = #line) -> DesktopRuntimeError {
        let place = "\(file.split(separator: "/").last ?? ""):\(line)"
        lastReason = why.isEmpty ? place : "\(why) — \(place)"
        return .changedTarget
    }
    /// 28/11 (Lia) : 12 pauses « délai dépassé » sans savoir quelle attente avait expiré ni quelle app
    /// était devant. On garde l'attente, l'app au premier plan (identifiant, aucun contenu) et la ligne.
    nonisolated(unsafe) static var lastTimeout: String?
    static func expired(_ what: String, file: String = #fileID, line: Int = #line) -> DesktopRuntimeError {
        let place = "\(file.split(separator: "/").last ?? ""):\(line)"
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "aucune"
        lastTimeout = "attente : \(what) ; app au premier plan : \(front) — \(place)"
        return .timedOut
    }
    private static var reasonSuffix: String {
        guard let r = lastReason else { return "" }
        return " [\(r)]"
    }
    var errorDescription: String? {
        switch self {
        case .alreadyActive: "L'application est déjà ouverte et active. Choisir un contrôle de l'observation pour poursuivre l'objectif."
        case .permission: "L'autorisation Accessibilité manque pour ce processus."
        case .outsideScope: "Cette application n'est pas dans le périmètre de la mission."
        case .staleScene: "Cette observation a expiré : relire l'interface."
        case .changedTarget: "L'application ou le contrôle a changé : relire l'interface." + Self.reasonSuffix
        case .missingControl: "Le contrôle demandé n'existe pas dans cette observation."
        case .unsupported: "Cette action n'est pas exposée par ce contrôle."
        case .timedOut: "L'application n'a pas atteint l'état attendu dans le délai prévu." + (Self.lastTimeout.map { " [\($0)]" } ?? "")
        case .cannotCloseExisting: "Cette app était déjà ouverte avant la mission ; fermeture non autorisée par cette session."
        }
    }
}

/// Une référence est utilisable une seule fois et uniquement dans son observation.
/// Classe indépendante de macOS pour tester les courses sans cliquer réellement.
@MainActor
final class DesktopObservationLease {
    private var revision: UUID?
    func issue() -> UUID { let id = UUID(); revision = id; return id }
    func invalidate() { revision = nil }
    func consume(_ id: UUID) throws {
        guard revision == id else { throw DesktopRuntimeError.staleScene }
        revision = nil
    }
}

/// Lire les contrôles de navigation avant de parcourir les longs historiques.
/// Les descendants différés restent accessibles dans le budget restant.
struct DesktopTraversalQueue<Node> {
    private var immediate: [Node] = []
    private var deferred: [Node] = []
    private var accessory: [Node] = []
    var isEmpty: Bool { immediate.isEmpty && deferred.isEmpty && accessory.isEmpty }
    mutating func push(_ node: Node, deferContent: Bool = false, deferAccessory: Bool = false) {
        if deferAccessory { accessory.append(node) }
        else if deferContent { deferred.append(node) } else { immediate.append(node) }
    }
    mutating func pop() -> Node? {
        if !immediate.isEmpty { return immediate.removeLast() }
        if !deferred.isEmpty { return deferred.removeLast() }
        return accessory.popLast()
    }
    static func isAccessoryWebArea(role: String, url: String, bundleID: String) -> Bool {
        guard role == "AXWebArea", let scheme = URL(string: url)?.scheme else { return false }
        return (bundleID == SupportedApplication.chrome.bundleID && scheme == "chrome-extension")
            || (bundleID == SupportedApplication.firefox.bundleID && scheme == "moz-extension")
    }
    static func isLongContent(_ role: String) -> Bool {
        ["AXList", "AXTable", "AXOutline", "AXScrollArea"].contains(role)
    }
}

/// Pilote générique AX : aucun libellé ni coordonnée propre à une application.
@MainActor
final class DesktopRuntime {
    let allowedBundleIDs: Set<String>
    private let lease = DesktopObservationLease()
    private var handles: [Int: AXUIElement] = [:]
    private var originalControls: [Int: DesktopControl] = [:]
    private var originalFrames: [Int: CGRect] = [:]
    private var selectionParents: [Int: AXUIElement] = [:]
    private var originalPID: pid_t?
    private var originalWindow: AXUIElement?
    private var originalWindowFrame: CGRect?
    private var openedPIDs: Set<pid_t> = []
    private var contextWindow: AXUIElement?
    private var contextPID: pid_t?
    private var contextWindowID: String?
    private var contextDocument: AXUIElement?
    private var contextDocumentID: String?

    init(allowedBundleIDs: Set<String>) { self.allowedBundleIDs = allowedBundleIDs }
    func cancel() {
        lease.invalidate()
        handles.removeAll()
        originalControls.removeAll()
        originalFrames.removeAll()
        selectionParents.removeAll()
    }

    func openApplication(_ bundleID: String) async throws {
        try Task.checkCancellation()
        guard allowedBundleIDs.contains(bundleID),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw DesktopRuntimeError.outsideScope
        }
        // Dans une chaîne, garder la fenêtre de travail déjà active. Chaque
        // action continuera à lire et revalider ses contrôles frais.
        // 28/11 (Lia) : Firefox devant SANS fenêtre (onglets fermés) passait pour prêt ; chaque recherche
        // attendait une fenêtre en vain et macOS donnait la main à une autre app (Chrome, Aperçu…).
        // Sans fenêtre, relancer l'app : macOS lui demande de rouvrir une fenêtre, comme un clic dans le Dock.
        if let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundleID,
           Self.element(AXUIElementCreateApplication(front.processIdentifier), kAXFocusedWindowAttribute) != nil { return }
        cancel()
        let previous = Set(NSWorkspace.shared.runningApplications.map(\.processIdentifier))
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: bundleID)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        if !previous.contains(app.processIdentifier) { openedPIDs.insert(app.processIdentifier) }
        try Task.checkCancellation()
        app.activate(options: [])
        try await waitUntil("app cible au premier plan après activation") { NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        if let window = Self.element(root, kAXFocusedWindowAttribute) {
            _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
        // L'activation AX peut précéder l'apparition de la fenêtre dans le
        // WindowServer (changement d'écran/espace). Attendre une concordance
        // réelle, sans ralentissement fixe ajouté à chaque action.
        try await waitUntil("fenêtre de l'app cible visible au premier plan") {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                  let window = Self.element(root, kAXFocusedWindowAttribute),
                  let frame = Self.frame(window) else { return false }
            return (try? self.matchingWindowID(pid: app.processIdentifier, frame: frame)) != nil
        }
    }

    func closeApplication(_ bundleID: String) async throws {
        try Task.checkCancellation()
        guard allowedBundleIDs.contains(bundleID) else { throw DesktopRuntimeError.outsideScope }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return }
        guard openedPIDs.contains(app.processIdentifier) else { throw DesktopRuntimeError.cannotCloseExisting }
        cancel()
        guard app.terminate() else { throw DesktopRuntimeError.unsupported }
        try await waitUntil("fermeture de l'app") { app.isTerminated }
        openedPIDs.remove(app.processIdentifier)
    }

    func observe(bundleID requestedBundle: String? = nil) throws -> DesktopScene {
        try Task.checkCancellation()
        cancel()
        guard AXIsProcessTrusted() else { throw DesktopRuntimeError.permission }
        let target: NSRunningApplication?
        if let requestedBundle {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: requestedBundle)
            target = apps.count == 1 ? apps[0] : nil
        } else { target = NSWorkspace.shared.frontmostApplication }
        guard let app = target,
              let bundleID = app.bundleIdentifier, allowedBundleIDs.contains(bundleID) else {
            throw DesktopRuntimeError.outsideScope
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        if bundleID == SupportedApplication.firefox.bundleID {
            // Gecko initialise son accessibilité lors de la lecture du rôle
            // de l'application. Sans cette lecture, les fenêtres peuvent être
            // exposées avant leurs pages. Ne dépendre d'aucun autre lecteur AX.
            // https://searchfox.org/firefox-main/source/accessible/mac/Platform.mm
            _ = Self.string(root, kAXRoleAttribute)
        }
        // Expose les contrôles Chromium sans déplacer le focus.
        if bundleID.contains("Chrome") || bundleID.contains("chromium") || bundleID == "com.openai.codex" {
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            // Chromium peut exposer les libellés sans les états numériques en
            // mode partiel. Demander son interface enrichie, comme un client
            // d'accessibilité complet, plutôt que déduire vide == décoché.
            AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        guard let focused = Self.element(root, kAXFocusedWindowAttribute) else { throw DesktopRuntimeError.missingControl }
        if contextPID != app.processIdentifier || contextWindow.map({ CFEqual($0, focused) }) != true {
            contextWindow = focused; contextPID = app.processIdentifier; contextWindowID = UUID().uuidString
            contextDocument = nil; contextDocumentID = nil
        }
        originalPID = app.processIdentifier
        originalWindow = focused
        originalWindowFrame = Self.frame(focused)
        var queue = DesktopTraversalQueue<(AXUIElement, Int, [String], AXUIElement?, [String], [Int], Bool)>()
        if let menu = Self.element(root, kAXMenuBarAttribute) { queue.push((menu, 0, [], nil, [], [], false), deferContent: true) }
        queue.push((focused, 0, [], nil, [], [], false))
        // Dans les pages longues, le champ actif est le geste de travail.
        // Le lire avant l'historique permet de le garder dans le budget AX.
        if let activeField = Self.element(root, kAXFocusedUIElementAttribute),
           [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(Self.string(activeField, kAXRoleAttribute)) {
            // Alex, 01/12 : la fenêtre « Nouveau message » de Gmail est à la fin de la page, après les 800
            // contrôles lus : elle n'était jamais vue. Si le champ actif est dans une boîte de dialogue de la
            // page, lire cette boîte entière en premier (ses autres champs et ses boutons).
            var first = activeField, node = activeField
            for _ in 0..<25 {
                guard let parent = Self.element(node, kAXParentAttribute) else { break }
                let parentRole = Self.string(parent, kAXRoleAttribute)
                if parentRole == "AXWebArea" || parentRole == kAXWindowRole { break }
                if Self.string(parent, kAXSubroleAttribute).contains("Dialog") { first = parent; break }
                node = parent
            }
            // Le champ actif d'abord dans la pile, la boîte ensuite : la boîte est lue en premier et le champ y garde
            // sa place (mêmes parents d'une lecture à l'autre). Le champ seul ne sert que si l'arbre ne le donne pas
            // (Firefox ne donne le champ « À » de Gmail que par le focus).
            queue.push((activeField, 0, [], nil, [], [], false))
            if first != activeField { queue.push((first, 0, [], nil, [], [], false)) }
        }
        // Une feuille (« Enregistrer sous », « Ouvrir », « Exporter… ») : son explorateur de fichiers, lent et long, épuisait
        // le budget avant ses boutons (essais d'Ana, 06/12 : « Échap envoyé ; rien ne s'est refermé », app bloquée). Lire
        // d'abord ses boutons, champs et menus, sans entrer dans l'explorateur ; chaque feuille imbriquée (« Nouveau
        // dossier » par-dessus) a sa propre marque, pour viser la plus profonde.
        // Un panneau « Ouvrir » autonome se traite comme une feuille (voir SheetCloser.isPanel).
        var sheetIDs = Set<Int>()
        var sheetCancelNodes: [AXUIElement] = []
        let focusedIsPanel = SheetCloser.isPanel(role: Self.string(focused, kAXRoleAttribute), identifier: Self.string(focused, kAXIdentifierAttribute),
                                                 designatesCancel: Self.element(focused, kAXCancelButtonAttribute) != nil)
        // La fenêtre active EST le panneau (ou la feuille) : ses feuilles enfants sont trouvées DEDANS, un niveau plus haut
        // (relecture à froid : comptées à part, elles tombaient au niveau du panneau et son Annuler était pressé à leur place).
        let topSheets = focusedIsPanel ? [focused]
            : ((Self.attribute(focused, kAXChildrenAttribute) as? [AXUIElement]) ?? []).filter { Self.string($0, kAXRoleAttribute) == "AXSheet" }
        var sheetElements: [AXUIElement] = []
        let sheetDeadline = Date().addingTimeInterval(0.8)
        for (index, sheet) in topSheets.prefix(5).enumerated() {
            try Task.checkCancellation()
            let read = Self.sheetEssentials(sheet, deadline: sheetDeadline)
            for found in read.sheets where !sheetElements.contains(where: { CFEqual($0, found) }) { sheetElements.append(found) }
            sheetCancelNodes += read.sheets.compactMap { Self.element($0, kAXCancelButtonAttribute) }
            for found in read.controls.reversed() {
                let markers = found.levels.map { -(index * 10 + $0 + 1) }
                sheetIDs.formUnion(markers)
                queue.push((found.node, markers.count, [], nil, [], markers, false))
            }
            sheetIDs.insert(-(index * 10 + 1))
        }
        var cursor = 0
        var seen = Set<AXUIElement>()
        var controls: [DesktopControl] = []
        let deadline = Date().addingTimeInterval(2)
        // Parcours en profondeur : les contrôles de la fenêtre passent AVANT
        // les menus. En largeur, les menus épuisaient les 100 places avant
        // d'atteindre le clavier de Calculatrice, pourtant visible à l'écran.
        while !queue.isEmpty, cursor < 2200, controls.count < 800, Date() < deadline {
            try Task.checkCancellation()
            guard let (node, depth, ancestors, selectionParent, collections, parents, accessoryBranch) = queue.pop() else { break }
            cursor += 1
            guard depth <= 40, seen.insert(node).inserted else { continue }
            let role = Self.string(node, kAXRoleAttribute)
            // Ni lire ni remplir un champ sécurisé.
            if Self.string(node, kAXSubroleAttribute) == "AXSecureTextField" { continue }
            // Les conteneurs sans libellé ont aussi une identité : leurs
            // descendants doivent rester liés à la bonne ligne ou au bon lien.
            let id = cursor
            if role == "AXSheet" || (focusedIsPanel && CFEqual(node, focused)) {
                sheetIDs.insert(id)
                if !sheetElements.contains(where: { CFEqual($0, node) }) { sheetElements.append(node) }
            }
            var control = Self.control(node, id: id)
            control.ancestors = ancestors
            control.collectionPath = collections.isEmpty ? nil : collections
            control.parentPath = parents.isEmpty ? nil : parents
            if let selectionParent { control.selected = control.selected || Self.bool(selectionParent, kAXSelectedAttribute, fallback: false) }
            // 11/12 : une fenêtre de dialogue d'une page (role="dialog" : newsletter, promotion, choix) est gardée, même sans nom,
            // pour que le ferme-fenêtres (PopupCloser) sache quels boutons sont DANS elle
            if !control.label.isEmpty || !control.value.isEmpty || !control.actions.isEmpty || control.editable || ["AXWebArea", "AXRow", "AXTable", "AXList", "AXOutline"].contains(role)
                || PopupCloser.dialogSubroles.contains(control.subrole) || role == "AXDialog" {
                handles[id] = node
                originalControls[id] = control
                originalFrames[id] = Self.frame(node)
                selectionParents[id] = selectionParent
                controls.append(control)
            }
            let isMenuEntry = role == "AXMenuItem" || role == "AXMenuBarItem"
            if !isMenuEntry || Self.bool(node, "AXExpanded", fallback: false) || Self.bool(node, kAXSelectedAttribute, fallback: false) {
                let path = control.identifier.isEmpty ? ancestors : ancestors + [control.identifier]
                let childCollections = ["AXTable", "AXList", "AXOutline"].contains(role)
                    ? collections + ["\(id)|\(role)|\(control.label)"] : collections
                let selection = role == kAXRowRole ? node : selectionParent
                let children = Self.attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
                // Les vues scindées placent souvent une longue barre latérale
                // avant le contenu. Lire le panneau de contenu d'abord, puis
                // les enfants sélectionnés avant le reste d'une liste.
                let ordered = role == kAXSplitGroupRole ? children : Array(children.reversed())
                // Une conversation longue ne doit pas consommer le budget
                // avant le champ Search ou la barre d'outils. Visiter d'abord
                // les frères du contenu ; garder les éléments sélectionnés.
                let deferContent = DesktopTraversalQueue<AXUIElement>.isLongContent(role)
                let accessory = accessoryBranch || DesktopTraversalQueue<AXUIElement>.isAccessoryWebArea(role: role, url: control.url, bundleID: bundleID)
                for child in ordered { queue.push((child, depth + 1, path, selection, childCollections, parents + [id], accessory), deferContent: deferContent, deferAccessory: accessory) }
                for child in (Self.attribute(node, kAXSelectedChildrenAttribute) as? [AXUIElement] ?? []).reversed() {
                    queue.push((child, depth + 1, path, selection, childCollections, parents + [id], accessory), deferAccessory: accessory)
                }
                if role == "AXTable" || role == "AXOutline" {
                    // Les tableaux Chromium exposent leurs lignes par AXRows,
                    // tandis qu'AXChildren peut présenter les mêmes cellules
                    // regroupées en colonnes. Lire les lignes en priorité garde
                    // les relations sujet → lien → message dans le budget.
                    let rows = (Self.attribute(node, "AXVisibleRows") as? [AXUIElement])
                        ?? (Self.attribute(node, "AXRows") as? [AXUIElement]) ?? []
                    for row in rows.reversed() {
                        queue.push((row, depth + 1, path, selection, childCollections, parents + [id], accessory), deferAccessory: accessory)
                    }
                }
            }
        }
        let areas = controls.filter { $0.role == "AXWebArea" }
        let pages = areas.filter { area in
            !areas.contains { $0.id != area.id && area.parentPath?.contains($0.id) == true }
                && !DesktopTraversalQueue<AXUIElement>.isAccessoryWebArea(role: area.role, url: area.url, bundleID: bundleID)
        }
        if pages.count == 1, let node = handles[pages[0].id] {
            if contextDocument.map({ CFEqual($0, node) }) != true { contextDocument = node; contextDocumentID = UUID().uuidString }
        } else { contextDocument = nil; contextDocumentID = nil }
        let activeNode = Self.element(root, kAXFocusedUIElementAttribute)
        let activeID = handles.first { entry in activeNode.map { CFEqual(entry.value, $0) } == true }?.key
        let sheetCancelIDs = Set(handles.filter { entry in sheetCancelNodes.contains { CFEqual($0, entry.value) } }.keys)
        return DesktopScene(revision: lease.issue(), bundleID: bundleID,
                            windowTitle: Self.string(focused, kAXTitleAttribute), controls: controls,
                            documentURL: Self.string(focused, kAXDocumentAttribute), windowURL: Self.string(focused, kAXURLAttribute), windowFrame: originalWindowFrame, windowIdentity: contextWindowID, documentIdentity: contextDocumentID, focusedControlID: activeID,
                            sheetIDs: sheetIDs, sheetCancelIDs: sheetCancelIDs, sheetCount: sheetElements.count)
    }

    /// Les boutons, champs et menus d'une feuille, sans entrer dans ses listes de fichiers (lentes et longues) ; `levels` :
    /// les feuilles traversées pour l'atteindre (0 = la feuille du haut, 1 = une feuille posée dessus…).
    static func sheetEssentials(_ sheet: AXUIElement, budget: Int = 300, deadline: Date = Date().addingTimeInterval(0.8)) -> (controls: [(node: AXUIElement, levels: [Int])], sheets: [AXUIElement]) {
        let wanted: Set<String> = ["AXButton", "AXTextField", "AXPopUpButton", "AXCheckBox", "AXMenuButton", "AXComboBox", "AXRadioButton"]
        let skipped: Set<String> = ["AXOutline", "AXList", "AXTable", "AXBrowser", "AXScrollArea", "AXWebArea", "AXColumn"]
        var found: [(node: AXUIElement, levels: [Int])] = []
        var sheets = [sheet]
        var queue: [(AXUIElement, [Int])] = [(sheet, [0])]
        var visited = 0
        while !queue.isEmpty, visited < budget, Date() < deadline {
            let (node, levels) = queue.removeFirst()
            visited += 1
            let role = string(node, kAXRoleAttribute)
            if wanted.contains(role) {
                if string(node, kAXSubroleAttribute) != "AXSecureTextField" { found.append((node, levels)) }
                continue
            }
            if skipped.contains(role) { continue }
            for child in (attribute(node, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                let isSheet = string(child, kAXRoleAttribute) == "AXSheet"
                if isSheet { sheets.append(child) }
                queue.append((child, isSheet ? levels + [levels.count] : levels))
            }
        }
        return (found, sheets)
    }

    /// Seule la fenêtre mémorisée est réactivée depuis le panneau du pilote.
    /// Une autre application au premier plan exige une nouvelle consigne.
    func activateContextWindow(_ identity: String?) async throws {
        guard let identity, identity == contextWindowID, let window = contextWindow, let pid = contextPID,
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Bundle.main.bundleIdentifier else { throw DesktopRuntimeError.changed() }
        guard let focused = Self.element(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute), CFEqual(focused, window) else { throw DesktopRuntimeError.changed() }
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: app.bundleIdentifier ?? "")
        app.activate(options: [])
        guard AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success else { throw DesktopRuntimeError.changed() }
        try await waitUntil("fenêtre mémorisée au premier plan") { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        guard let current = Self.element(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute), CFEqual(current, window) else { throw DesktopRuntimeError.changed() }
    }
    func focus(controlID: Int, in scene: DesktopScene) async throws {
        guard originalControls[controlID]?.textInput == true else { throw DesktopRuntimeError.unsupported }
        // Les navigateurs n'exposent pas tous un AXFocused modifiable.
        // Un seul clic validé, puis la mission attend le focus réellement lu.
        try await press(controlID: controlID, in: scene, forcePointer: true, foregroundPointer: true, requireVisibleHit: true)
    }
    /// Apps depuis lesquelles une IA pilote VoiceAction (MCP). Vide hors mission confiée par une IA :
    /// un humain qui change d'application décide, on ne lui reprend jamais le premier plan.
    var controllerBundles: Set<String> = []
    static let knownControllers: Set<String> = [
        "com.anthropic.claudefordesktop", "com.openai.codex", "com.apple.Terminal", "com.googlecode.iterm2",
        "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
        // le panneau ou le HUD de VoiceAction lui-même (17/10) ; « Stop » y arrête la mission de toute façon
        "io.github.af2l.voiceaction",
    ]
    /// 17/10 : l'app de l'IA (Claude) repassait devant pendant l'analyse ou juste avant le clic, et le
    /// geste était perdu (garde-fous DesktopRuntime.swift:681, ApplicationMission.swift:789).
    /// Seulement si l'app de devant est l'app pilote, que l'app visée est la même que celle observée
    /// et que sa fenêtre est la même, au même cadre : réactiver cette fenêtre. Aucune garde n'est
    /// relâchée ; la relecture, l'identité du contrôle et le test au point de clic suivent comme avant.
    /// La décision, sans effet : testable.
    static func shouldRegain(controllers: Set<String>, frontBundle: String?, frontIsOriginal: Bool,
                             originalBundle: String?, expectedBundle: String, sameWindow: Bool, sameFrame: Bool) -> Bool {
        guard !frontIsOriginal, let frontBundle, controllers.contains(frontBundle), frontBundle != expectedBundle else { return false }
        return originalBundle == expectedBundle && sameWindow && sameFrame
    }
    @discardableResult
    func regainForeground(expectedBundle: String) async -> Bool {
        guard !controllerBundles.isEmpty, let front = NSWorkspace.shared.frontmostApplication,
              let pid = originalPID, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              let window = originalWindow else { return false }
        let focused = Self.element(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute)
        guard Self.shouldRegain(controllers: controllerBundles, frontBundle: front.bundleIdentifier, frontIsOriginal: front.processIdentifier == pid,
                                originalBundle: app.bundleIdentifier, expectedBundle: expectedBundle,
                                sameWindow: focused.map { CFEqual($0, window) } ?? false,
                                sameFrame: focused.map { Self.frame($0) == originalWindowFrame } ?? false) else { return false }
        // activate() seul est ignoré depuis l'arrière-plan (macOS 14+) : céder l'activation puis rouvrir
        // l'app DÉJÀ lancée, comme le moteur pour ses gestes ; aucun nouveau lancement possible ici.
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: expectedBundle)
        if let url = app.bundleURL {
            let config = NSWorkspace.OpenConfiguration(); config.activates = true; config.createsNewApplicationInstance = false
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
        }
        app.activate(options: [])
        _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        for _ in 0..<20 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
    func reobserveSameWindow(_ scene: DesktopScene, allowLayoutChange: Bool = false) throws -> DesktopScene {
        _ = try validatedWindow(scene, allowLayoutChange: allowLayoutChange)
        return try observe()
    }
    func captureInfo(in scene: DesktopScene) throws -> FrontmostAppInfo {
        let pid = try validatedWindow(scene)
        guard let frame = scene.windowFrame, let id = try matchingWindowID(pid: pid, frame: frame) else {
            throw DesktopRuntimeError.changed()
        }
        return FrontmostAppInfo(bundleID: scene.bundleID, name: scene.bundleID,
            windowTitle: scene.windowTitle, windowID: CGWindowID(id), windowBounds: frame)
    }

    /// `retryAfterNoEffect` : second geste au pointeur quand le premier n'a RIEN changé à l'écran
    /// (onglets Gmail) ; même hit-test et mêmes gardes que les vues connues ci-dessous.
    func press(controlID: Int, in scene: DesktopScene, forcePointer: Bool = false, foregroundPointer: Bool = false, requireVisibleHit: Bool = false, retryAfterNoEffect: Bool = false) async throws {
        await regainForeground(expectedBundle: scene.bundleID)
        // Clic au premier plan réservé aux deux vues connues et aux champs
        // explicitement ciblés, avec validation fraîche et hit-test système.
        if foregroundPointer {
            let control = originalControls[controlID]
            let telegram = scene.bundleID == "com.tdesktop.Telegram" && control?.role == "AXMenuButton" && control?.label == "Main menu"
            let yukkai = scene.bundleID == "com.yukkai.app" && control.map(ApplicationTargetResolver.isYukkaiNewChat) == true
            let field = control?.textInput == true
            guard forcePointer, telegram || yukkai || field || retryAfterNoEffect else { throw DesktopRuntimeError.unsupported }
        }
        let element = try validated(controlID, scene: scene)
        var stretchedLinkOnly = false
        if requireVisibleHit {
            do {
                guard let frame = originalFrames[controlID], let window = originalWindowFrame,
                      frame.width > 1, frame.height > 1,
                      window.contains(CGPoint(x: frame.midX, y: frame.midY)), let pid = originalPID else { throw DesktopRuntimeError.unsupported }
                try await DesktopHitReadiness.verify(retryApproximation: [SupportedApplication.chrome.bundleID,SupportedApplication.firefox.bundleID].contains(scene.bundleID), probe: {
                    let pressable = self.originalControls[controlID]?.actions.contains(kAXPressAction) == true
                    stretchedLinkOnly = try self.validateHit(at: CGPoint(x: frame.midX, y: frame.midY), expected: element, pid: pid,
                                                             allowStretchedLink: pressable)
                }, revalidate: {
                    _ = try self.validatedWindow(scene)
                    guard let before = self.originalControls[controlID] else { throw DesktopRuntimeError.changed() }
                    var fresh = Self.control(element, id: controlID)
                    fresh.ancestors = before.ancestors; fresh.collectionPath = before.collectionPath; fresh.parentPath = before.parentPath
                    if let parent = self.selectionParents[controlID] { fresh.selected = fresh.selected || Self.bool(parent, kAXSelectedAttribute, fallback: false) }
                    guard Self.sameTarget(before, fresh) else { throw DesktopRuntimeError.changed("au clic, « \(before.label.prefix(30)) » relu différent : \(Self.differences(before, fresh))") }
                    let now = Self.frame(element)
                    guard now == frame else { throw DesktopRuntimeError.changed("au clic, « \(before.label.prefix(30)) » déplacé \(Self.describe(frame)) → \(Self.describe(now))") }
                })
            } catch { throw ApplicationActionError.notExecuted(error.localizedDescription) }
        }
        if !forcePointer, originalControls[controlID]?.actions.contains(kAXPressAction) == true,
           AXUIElementPerformAction(element, kAXPressAction as CFString) == .success { return }
        // lien étalé sous sa carte : seulement par l'accessibilité ; un clic au pointeur tomberait sur le contenu
        if stretchedLinkOnly { throw ApplicationActionError.notExecuted("Le lien « \(originalControls[controlID]?.label.prefix(40) ?? "") » est sous sa carte et refuse l'appui : aucun clic.") }
        // Certaines vues UIKit/Qt ont un nom et un cadre précis, mais aucune
        // AXPress. Repli lié au processus après la même validation du contrôle.
        guard let control = originalControls[controlID],
              ["AXButton", "AXMenuButton", "AXPopUpButton", "AXLink", "AXStaticText", "AXRadioButton", "AXCheckBox", "AXTab", "AXRow", "AXTextField", "AXTextArea", "AXComboBox"].contains(control.role),
              let rectangle = originalFrames[controlID], rectangle.width > 0, rectangle.height > 0,
              let windowFrame = originalWindowFrame, windowFrame.contains(CGPoint(x: rectangle.midX, y: rectangle.midY)),
              let pid = originalPID,
              let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: CGPoint(x: rectangle.midX, y: rectangle.midY), mouseButton: .left),
              let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: CGPoint(x: rectangle.midX, y: rectangle.midY), mouseButton: .left) else { throw DesktopRuntimeError.unsupported }
        // postToPid ne passe pas par l'annotation du WindowServer. Donner
        // explicitement la fenêtre et le clic simple à l'app destinataire.
        guard let windowID = try matchingWindowID(pid: pid, frame: windowFrame) else {
            throw ApplicationActionError.noEvidence("Clic arrêté : aucune fenêtre système unique ne correspond au cadre observé \(windowFrame).")
        }
        let eventNumber = Int64(ProcessInfo.processInfo.systemUptime * 1000) % Int64(UInt32.max)
        for event in [down, up] {
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.setIntegerValueField(.mouseEventNumber, value: eventNumber)
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: windowID)
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: windowID)
        }
        down.setDoubleValueField(.mouseEventPressure, value: 1)
        up.setDoubleValueField(.mouseEventPressure, value: 0)
        try Task.checkCancellation()
        if foregroundPointer {
            _ = try validatedWindow(scene)
            let point = CGPoint(x: rectangle.midX, y: rectangle.midY)
            try validateHit(at: point, expected: element, pid: pid)
            guard let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) else { throw DesktopRuntimeError.unsupported }
            move.postSynthetic(tap: .cghidEventTap)
            try await Task.sleep(for: .milliseconds(50))
            try Task.checkCancellation()
            _ = try validatedWindow(scene)
            guard Self.frame(element) == rectangle else { throw DesktopRuntimeError.changed() }
            try validateHit(at: point, expected: element, pid: pid)
            // Ces vues ignorent le clic livré directement au PID. La voie HID
            // utilise le hit-test système, après vérification de l'occlusion.
            down.timestamp = DispatchTime.now().uptimeNanoseconds
            down.postSynthetic(tap: .cghidEventTap)
            // Toujours relâcher, même si Stop arrive pendant l'appui. Les
            // vues SwiftUI doivent recevoir un vrai intervalle d'appui.
            defer { up.timestamp = DispatchTime.now().uptimeNanoseconds; up.postSynthetic(tap: .cghidEventTap) }
            try await Task.sleep(for: .milliseconds(50))
        } else {
            down.postSyntheticToPid(pid); up.postSyntheticToPid(pid)
        }
    }

    /// AXPress seul, sans clic de secours au pointeur : pour l'Annuler d'une feuille. Un clic de secours (relecture à froid,
    /// 06/12) tomberait dans la fenêtre derrière si la feuille venait de se refermer. « Ne peut aboutir » laisse la relecture
    /// juger (un panneau servi par un autre programme peut le répondre en se refermant).
    func pressAXOnly(controlID: Int, in scene: DesktopScene) async throws {
        await regainForeground(expectedBundle: scene.bundleID)
        let element = try validated(controlID, scene: scene)
        try Task.checkCancellation()
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        guard result == .success || result == .cannotComplete else { throw DesktopRuntimeError.unsupported }
    }

    /// Double-clic au pointeur sur un élément de liste (dossier, fichier) : mêmes gardes qu'un clic au
    /// premier plan — contrôle revalidé, cadre inchangé, aucune autre app dessous — avant et pendant.
    func doubleClick(controlID: Int, in scene: DesktopScene) async throws {
        await regainForeground(expectedBundle: scene.bundleID)
        let element = try validated(controlID, scene: scene)
        guard let rectangle = originalFrames[controlID], rectangle.width > 1, rectangle.height > 1,
              let windowFrame = originalWindowFrame, let pid = originalPID else { throw DesktopRuntimeError.unsupported }
        // viser le début de la cellule (le nom), pas son centre souvent vide dans une grande ligne
        let point = CGPoint(x: min(rectangle.midX, rectangle.minX + 60), y: rectangle.midY)
        guard windowFrame.contains(point) else { throw ApplicationActionError.notExecuted("L'élément n'est pas visible dans la fenêtre ; fais-le défiler.") }
        _ = try validatedWindow(scene)
        try validateHit(at: point, expected: element, pid: pid)
        guard let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) else { throw DesktopRuntimeError.unsupported }
        move.postSynthetic(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(60))
        try Task.checkCancellation()
        _ = try validatedWindow(scene)
        guard Self.frame(element) == rectangle else { throw DesktopRuntimeError.changed("élément déplacé avant le double-clic") }
        try validateHit(at: point, expected: element, pid: pid)
        let number = Int64(ProcessInfo.processInfo.systemUptime * 1000) % Int64(UInt32.max)
        for state in [Int64(1), 2] {
            guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else { throw DesktopRuntimeError.unsupported }
            for event in [down, up] {
                event.setIntegerValueField(.mouseEventClickState, value: state)
                event.setIntegerValueField(.mouseEventNumber, value: number)
            }
            down.postSynthetic(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(30))
            up.postSynthetic(tap: .cghidEventTap)
            if state == 1 { try? await Task.sleep(for: .milliseconds(80)) }
        }
    }

    /// Rend `true` quand la cible n'est acceptée que comme lien étalé sous sa carte (`allowStretchedLink`) : l'appelant
    /// ne doit alors l'activer que par l'accessibilité, jamais au pointeur.
    @discardableResult
    private func validateHit(at point: CGPoint, expected: AXUIElement, pid: pid_t, allowStretchedLink: Bool = false) throws -> Bool {
        let root = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root, 0.5)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { throw ApplicationActionError.noEvidence("Clic arrêté : cible sous le pointeur non lisible.") }
        var hitPID: pid_t = 0
        guard AXUIElementGetPid(hit, &hitPID) == .success, hitPID == pid else {
            throw ApplicationActionError.noEvidence("Clic arrêté : une autre application recouvre le bouton demandé.")
        }
        // La version Qt installée renvoie seulement AXWindow pour ce test
        // système. La fenêtre exacte suffit pour prouver l'absence de
        // recouvrement ; le contrôle et son cadre viennent d'être revalidés.
        if Self.string(hit, kAXRoleAttribute) == kAXWindowRole,
           let originalWindow, CFEqual(hit, originalWindow) { return false }
        // Un enfant du bouton est acceptable, un autre contrôle ne l'est pas.
        var cursor: AXUIElement? = hit
        for _ in 0..<40 {
            guard let node = cursor else { break }
            if CFEqual(node, expected) { return false }
            cursor = Self.element(node, kAXParentAttribute)
        }
        // Banc du 13/12 (Leboncoin, « Voir l'annonce ») : un lien posé sur TOUTE sa carte (lien « étalé », sous le titre et
        // l'image de la carte). Au point de clic, macOS rend le contenu de la carte, pas le lien. Accepté seulement si :
        // c'est un lien, il couvre exactement la carte qui le contient, et le point touché est dans cette même carte.
        if allowStretchedLink, Self.string(expected, kAXRoleAttribute) == "AXLink",
           let parent = Self.element(expected, kAXParentAttribute),
           let linkFrame = Self.frame(expected), let cardFrame = Self.frame(parent),
           Self.stretchedLinkCovers(link: linkFrame, card: cardFrame, point: point) {
            var node: AXUIElement? = hit
            for _ in 0..<40 {
                guard let current = node else { break }
                if CFEqual(current, parent) { return true }
                node = Self.element(current, kAXParentAttribute)
            }
        }
        let observed = Self.control(hit, id: 0)
        throw DesktopHitApproximation(message: "Clic arrêté : au point \(point), macOS renvoie \(observed.role) « \(observed.label) », pas le bouton demandé.")
    }

    private func matchingWindowID(pid: pid_t, frame: CGRect) throws -> Int64? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        guard let id = DesktopWindowGeometry.frontmostMatch(windows, pid: pid, frame: frame) else {
            let observed = windows.filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid }
                .compactMap { $0[kCGWindowBounds as String] }.map { String(describing: $0) }.joined(separator: "; ")
            throw ApplicationActionError.noEvidence("Fenêtre système non concordante. Cadre AX : \(frame). Cadres système du même processus : \(observed).")
        }
        return id
    }

    func setValue(_ value: String, controlID: Int, in scene: DesktopScene) throws {
        guard value.count <= 4000 else { throw DesktopRuntimeError.unsupported }
        let element = try validated(controlID, scene: scene)
        guard originalControls[controlID]?.editable == true else { throw DesktopRuntimeError.unsupported }
        guard AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, value as CFString) == .success else {
            throw DesktopRuntimeError.unsupported
        }
    }

    func openURL(_ url: URL, bundleID: String) async throws {
        try Task.checkCancellation()
        guard allowedBundleIDs.contains(bundleID), ["https", "http"].contains(url.scheme ?? ""),
              let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { throw DesktopRuntimeError.outsideScope }
        cancel()
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: bundleID)
        let config = NSWorkspace.OpenConfiguration(); config.activates = true
        let opened = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<NSRunningApplication, Error>) in
            NSWorkspace.shared.open([url], withApplicationAt: application, configuration: config) { app, error in
                if let error { continuation.resume(throwing: error) }
                else if let app { continuation.resume(returning: app) }
                else { continuation.resume(throwing: DesktopRuntimeError.missingControl) }
            }
        }
        try Task.checkCancellation()
        guard opened.bundleIdentifier == bundleID else { throw DesktopRuntimeError.outsideScope }
        opened.activate(options: [])
        // Le callback prouve la remise de l'adresse, pas l'activation. Attendre
        // le processus et sa fenêtre réelle avant de lire la page. Aucun second
        // envoi de l'adresse ou clic pour contourner un refus.
        let root = AXUIElementCreateApplication(opened.processIdentifier)
        try await waitUntil("navigateur au premier plan après ouverture de l'adresse") {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == opened.processIdentifier,
                  let window = Self.element(root, kAXFocusedWindowAttribute),
                  let frame = Self.frame(window) else { return false }
            return (try? self.matchingWindowID(pid: opened.processIdentifier, frame: frame)) != nil
        }
    }

    /// Repli clavier borné, envoyé au PID dont la fenêtre a été revérifiée.
    /// Jamais de Return dans un champ de message.
    func key(_ code: CGKeyCode, flags: CGEventFlags = [], in scene: DesktopScene) throws {
        try Task.checkCancellation()
        try lease.consume(scene.revision)
        let pid = try validatedWindow(scene)
        guard [3, 48, 53, 45, 17, 37, 33, 121, 116].contains(code) || (code == 15 && flags == .maskCommand) else { throw DesktopRuntimeError.unsupported }
        try postKey(code, flags: flags, pid: pid)
    }

    /// Amener un contrôle validé dans la partie visible (action d'accessibilité du navigateur) ; aucun clic.
    func scrollToVisible(controlID: Int, in scene: DesktopScene) throws {
        let node = try validated(controlID, scene: scene)
        guard AXUIElementPerformAction(node, "AXScrollToVisible" as CFString) == .success else { throw DesktopRuntimeError.unsupported }
    }
    /// Entrée dans un champ de RECHERCHE de page, et seulement là : le champ validé doit porter « recherche »
    /// dans son nom ou son rôle et tenir le focus. Jamais dans un champ de message (Entrée peut envoyer).
    func submitSearch(controlID: Int, in scene: DesktopScene) async throws {
        let node = try validated(controlID, scene: scene)
        guard let control = originalControls[controlID], ApplicationTargetResolver.isSearchField(control), let pid = originalPID else { throw DesktopRuntimeError.unsupported }
        let root = AXUIElementCreateApplication(pid)
        if let focused = Self.element(root, kAXFocusedUIElementAttribute), !CFEqual(focused, node) {
            _ = AXUIElementSetAttributeValue(node, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            try await Task.sleep(for: .milliseconds(150))
        }
        guard let focused = Self.element(root, kAXFocusedUIElementAttribute), CFEqual(focused, node) else {
            throw DesktopRuntimeError.changed("le champ de recherche n'a pas le focus : Entrée non envoyée")
        }
        try postKey(36, flags: [], pid: pid)
    }
    /// Effacement réservé au nettoyage des données synthétiques des autotests,
    /// après reconnaissance exacte par l'appelant et validation fraîche.
    func clearAcceptanceText(controlID: Int, in scene: DesktopScene, expected: String) throws {
        guard scene.bundleID == SupportedApplication.yukkai.bundleID, !expected.isEmpty else { throw DesktopRuntimeError.outsideScope }
        let node = try validated(controlID, scene: scene)
        guard let item = originalControls[controlID], item.role == "AXTextArea", item.editable, item.value == expected,
              ApplicationTargetResolver.yukkaiNewChatView(scene) else { throw DesktopRuntimeError.changed() }
        guard AXUIElementSetAttributeValue(node, kAXValueAttribute as CFString, "" as CFString) == .success else { throw DesktopRuntimeError.unsupported }
    }

    /// D41 (11/12) : coller un FICHIER dans le champ du message (comme un fichier copié dans le Finder), jamais la touche
    /// Entrée. Le presse-papiers d'Alex est gardé en mémoire et remis s'il n'a pas changé entre-temps.
    func pasteFile(_ url: URL, controlID: Int, in scene: DesktopScene, attached: @escaping () async -> Bool = { false }) async throws {
        let node = try validated(controlID, scene: scene)
        guard let before = originalControls[controlID], before.textInput, let pid = originalPID else { throw DesktopRuntimeError.unsupported }
        let root = AXUIElementCreateApplication(pid)
        if let focused = Self.element(root, kAXFocusedUIElementAttribute), !CFEqual(focused, node) {
            guard AXUIElementSetAttributeValue(node, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { throw DesktopRuntimeError.unsupported }
        }
        _ = try validatedWindow(scene)
        guard let focused = Self.element(root, kAXFocusedUIElementAttribute), CFEqual(focused, node) else { throw DesktopRuntimeError.changed() }
        let pasteboard = NSPasteboard.general
        let previous = (pasteboard.pasteboardItems ?? []).map { item -> NSPasteboardItem in
            let saved = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { saved.setData(data, forType: type) } }
            return saved
        }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([url as NSURL]) else {
            pasteboard.clearContents()
            if !previous.isEmpty { pasteboard.writeObjects(previous) }
            throw DesktopRuntimeError.unsupported
        }
        let owned = pasteboard.changeCount
        defer {
            if pasteboard.changeCount == owned {
                pasteboard.clearContents()
                if !previous.isEmpty { pasteboard.writeObjects(previous) }
            }
        }
        try postKey(9, flags: .maskCommand, pid: pid, foreground: true)
        // le presse-papiers n'est rendu qu'une fois la pièce jointe vue (5 s au plus) : l'app a fini de lire le fichier
        for _ in 0..<25 {
            try await Task.sleep(for: .milliseconds(200))
            if await attached() { break }
        }
    }

    func enterText(_ text: String, controlID: Int, in scene: DesktopScene, replaceExisting: Bool = false, expectedExisting: String? = nil) async throws {
        guard text.count <= 4000, !text.isEmpty else { throw DesktopRuntimeError.unsupported }
        let node = try validated(controlID, scene: scene)
        guard let before = originalControls[controlID], before.textInput else { throw DesktopRuntimeError.unsupported }
        // ChatGPT expose parfois son texte indicatif comme AXValue. Taper
        // sans sélectionner ni remplacer permet au vrai éditeur de l'effacer.
        // Si ce texte était une vraie saisie, elle est conservée et la preuve
        // exacte échoue : aucun effacement fondé sur cette heuristique.
        if let expectedExisting, before.value != expectedExisting && before.value != text { throw DesktopRuntimeError.changed() }
        let hintTyping = ApplicationTargetResolver.requiresHintTyping(before, scene: scene)
        // WebKit can report AXSetValue success while leaving an existing
        // textarea unchanged. Replace it through a fully selected native
        // edit, then let the caller read the actual result.
        let nativeInput = ApplicationMailResolver.requiresNativeInput(before, scene: scene)
            || (scene.bundleID == SupportedApplication.safari.bundleID && replaceExisting && before.role == "AXTextArea")
        let existingText = ApplicationMailResolver.draftText(before, scene: scene)
        guard replaceExisting || existingText.isEmpty || existingText == text || hintTyping else { throw ApplicationActionError.existingDraft }
        if before.value == text && !nativeInput { return }
        // WebKit et Firefox peuvent accepter AXSetValue sans changer un éditeur non focalisé.
        // Prendre le focus du contrôle validé avant la saisie, puis revérifier
        // le même contrôle ; aucun clic ni sélection d'un autre champ.
        if ["com.apple.Safari", "org.mozilla.firefox"].contains(scene.bundleID) {
            guard AXUIElementSetAttributeValue(node, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { throw DesktopRuntimeError.unsupported }
            guard let pid = originalPID,
                  let focus = Self.element(AXUIElementCreateApplication(pid), kAXFocusedUIElementAttribute), CFEqual(focus, node) else { throw DesktopRuntimeError.changed() }
        }
        // Une prise de focus peut reconstruire ou modifier l'éditeur.
        // Ne remplacer que la valeur exactement observée, dans la même fenêtre.
        _ = try validatedWindow(scene)
        guard Self.textValue(node, role: before.role) == before.value else { throw DesktopRuntimeError.changed() }
        if !nativeInput, !hintTyping, before.editable, AXUIElementSetAttributeValue(node, kAXValueAttribute as CFString, text as CFString) == .success { return }
        guard let pid = originalPID else { throw DesktopRuntimeError.unsupported }
        let root = AXUIElementCreateApplication(pid)
        if let focused = Self.element(root, kAXFocusedUIElementAttribute), !CFEqual(focused, node) {
            guard AXUIElementSetAttributeValue(node, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { throw DesktopRuntimeError.unsupported }
        }
        guard let focused = Self.element(root, kAXFocusedUIElementAttribute), CFEqual(focused, node),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw DesktopRuntimeError.changed() }
        guard Self.textValue(node, role: before.role) == before.value else { throw DesktopRuntimeError.changed() }
        if replaceExisting || existingText == text {
            if nativeInput {
                try postKey(0, flags: .maskCommand, pid: pid, foreground: true)
                try await Task.sleep(for: .milliseconds(100))
                _ = try validatedWindow(scene)
                guard let focus = Self.element(root, kAXFocusedUIElementAttribute), CFEqual(focus, node),
                      Self.textValue(node, role: before.role) == before.value else { throw DesktopRuntimeError.changed() }
                var selected = CFRange()
                guard let value = Self.attribute(node, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
                      AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &selected),
                      ApplicationMailResolver.fullNativeSelection(location: selected.location, length: selected.length, existing: before.value) else {
                    throw ApplicationActionError.notExecuted("Le texte à remplacer n'est pas sélectionné intégralement (\(selected.location), \(selected.length)/\(before.value.utf16.count)). Aucune nouvelle saisie.")
                }
            } else { try postKey(0, flags: .maskCommand, pid: pid) }
        }
        if nativeInput {
            // Gmail traite correctement l'événement de collage natif. Le
            // presse-papiers antérieur est conservé en mémoire, sans journal,
            // puis restauré seulement s'il n'a pas changé entre-temps.
            let pasteboard = NSPasteboard.general
            let beforeCount = pasteboard.changeCount
            let previous = (pasteboard.pasteboardItems ?? []).map { item -> NSPasteboardItem in
                let saved = NSPasteboardItem()
                for type in item.types { if let data = item.data(forType: type) { saved.setData(data, forType: type) } }
                return saved
            }
            guard pasteboard.changeCount == beforeCount else { throw DesktopRuntimeError.changed() }
            pasteboard.clearContents()
            guard pasteboard.setString(text, forType: .string) else { throw DesktopRuntimeError.unsupported }
            let ownedCount = pasteboard.changeCount
            defer {
                if pasteboard.changeCount == ownedCount {
                    pasteboard.clearContents()
                    if !previous.isEmpty { pasteboard.writeObjects(previous) }
                }
            }
            _ = try validatedWindow(scene)
            guard let focus = Self.element(root, kAXFocusedUIElementAttribute), CFEqual(focus, node),
                  Self.textValue(node, role: before.role) == before.value else { throw DesktopRuntimeError.changed() }
            try postKey(9, flags: .maskCommand, pid: pid, foreground: true)
            // Alex, 01/12 : Gmail colle parfois plus de 0,2 s après la touche ; l'ancien presse-papiers était déjà
            // remis et rien n'arrivait dans le message. Attendre que le champ ait changé (1,5 s au plus) avant de
            // rendre le presse-papiers.
            var pasted = false
            for _ in 0..<15 {
                try await Task.sleep(for: .milliseconds(100))
                if Self.textValue(node, role: before.role) != before.value { pasted = true; break }
            }
            if !pasted {
                // Le raccourci envoyé au système n'a rien collé (constaté le 01/12 dans Firefox et Chrome, champ visé
                // au focus, presse-papiers intact). Second essai : le même raccourci remis directement au
                // navigateur validé, comme la touche Tab. Même champ, même presse-papiers, aucun autre geste.
                _ = try validatedWindow(scene)
                guard let focus = Self.element(root, kAXFocusedUIElementAttribute), CFEqual(focus, node),
                      Self.textValue(node, role: before.role) == before.value, pasteboard.changeCount == ownedCount else { throw DesktopRuntimeError.changed() }
                try postKey(9, flags: .maskCommand, pid: pid)
                for _ in 0..<15 {
                    try await Task.sleep(for: .milliseconds(100))
                    if Self.textValue(node, role: before.role) != before.value { pasted = true; break }
                }
            }
            try await Task.sleep(for: .milliseconds(100))
            if !pasted {
                // dire pourquoi (sans contenu) : qui a le focus, et si le presse-papiers est resté le nôtre
                let now = Self.element(root, kAXFocusedUIElementAttribute)
                let who = now.map { Self.string($0, kAXRoleAttribute) + (CFEqual($0, node) ? " (le champ visé)" : " (un autre élément)") } ?? "aucun"
                throw DesktopRuntimeError.changed("collage sans effet ; focus : \(who) ; presse-papiers intact : \(pasteboard.changeCount == ownedCount) ; app devant : \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "aucune")")
            }
            return
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { throw DesktopRuntimeError.unsupported }
        let chars = Array(text.utf16)
        chars.withUnsafeBufferPointer { buffer in
            down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress!)
            up.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress!)
        }
        try Task.checkCancellation()
        down.postSyntheticToPid(pid); up.postSyntheticToPid(pid)
    }

    private func postKey(_ code: CGKeyCode, flags: CGEventFlags, pid: pid_t, foreground: Bool = false) throws {
        // La touche ANSI A porte Q sur AZERTY. Le raccourci Tout sélectionner
        // doit suivre la disposition de l'utilisateur, même pour un texte Unicode.
        let actualCode = code == 0 && flags == .maskCommand ? try Self.selectAllKeyCode() : code
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: actualCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: actualCode, keyDown: false) else { throw DesktopRuntimeError.unsupported }
        down.flags = flags; up.flags = flags
        try Task.checkCancellation()
        if foreground {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw DesktopRuntimeError.changed() }
            guard flags == .maskCommand,
                  let modifierDown = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: true),
                  let modifierUp = CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: false) else { throw DesktopRuntimeError.unsupported }
            modifierDown.flags = .maskCommand
            modifierUp.flags = []
            // Envoyer aussi l'appui et le relâchement de Command : les éditeurs
            // web doivent recevoir la même séquence qu'un raccourci humain.
            modifierDown.postSynthetic(tap: .cghidEventTap)
            defer { modifierUp.timestamp = DispatchTime.now().uptimeNanoseconds; modifierUp.postSynthetic(tap: .cghidEventTap) }
            down.timestamp = DispatchTime.now().uptimeNanoseconds; down.postSynthetic(tap: .cghidEventTap)
            up.timestamp = DispatchTime.now().uptimeNanoseconds; up.postSynthetic(tap: .cghidEventTap)
        } else { down.postSyntheticToPid(pid); up.postSyntheticToPid(pid) }
    }

    private static func selectAllKeyCode() throws -> CGKeyCode {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { throw DesktopRuntimeError.unsupported }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { throw DesktopRuntimeError.unsupported }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        for key: UInt16 in 0..<128 {
            var dead: UInt32 = 0, count: Int = 0
            var chars = [UniChar](repeating: 0, count: 8)
            let status = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()), UInt32(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &count, &chars)
            if status == noErr && count == 1 && chars[0] == 97 { return key }
        }
        throw DesktopRuntimeError.unsupported
    }

    private func validatedWindow(_ scene: DesktopScene, allowLayoutChange: Bool = false) throws -> pid_t {
        let app = try validatedFrontmost(scene)
        let root = AXUIElementCreateApplication(app.processIdentifier)
        try validateFocusedWindow(root, allowLayoutChange: allowLayoutChange)
        return app.processIdentifier
    }

    // Gardes détaillées (diagnostic 16/10) : même règle qu'avant, mais chaque refus dit
    // laquelle a sauté et la valeur observée.
    private func validatedFrontmost(_ scene: DesktopScene) throws -> NSRunningApplication {
        guard let app = NSWorkspace.shared.frontmostApplication else { throw DesktopRuntimeError.changed("aucune app au premier plan") }
        guard app.processIdentifier == originalPID, app.bundleIdentifier == scene.bundleID else {
            throw DesktopRuntimeError.changed("premier plan = \(app.bundleIdentifier ?? "?"), attendu \(scene.bundleID)")
        }
        guard allowedBundleIDs.contains(scene.bundleID) else { throw DesktopRuntimeError.changed("\(scene.bundleID) hors périmètre") }
        return app
    }

    private func validateFocusedWindow(_ root: AXUIElement, allowLayoutChange: Bool = false) throws {
        guard let window = Self.element(root, kAXFocusedWindowAttribute) else { throw DesktopRuntimeError.changed("aucune fenêtre focalisée") }
        guard let originalWindow, CFEqual(window, originalWindow) else { throw DesktopRuntimeError.changed("autre fenêtre focalisée : « \(Self.string(window, kAXTitleAttribute))»") }
        let now = Self.frame(window)
        guard allowLayoutChange || now == originalWindowFrame else {
            throw DesktopRuntimeError.changed("cadre de fenêtre \(Self.describe(originalWindowFrame)) → \(Self.describe(now))")
        }
    }

    static func describe(_ r: CGRect?) -> String {
        guard let r else { return "nil" }
        return "(\(Int(r.minX)),\(Int(r.minY)) \(Int(r.width))×\(Int(r.height)))"
    }

    /// Même cible ? (16/10) Identité et géométrie toujours strictes. Les contrôles à état
    /// (cases, choix, champs) restent comparés à l'identique ; pour un bouton, un lien ou un
    /// onglet, un changement de valeur, de sélection, d'aide ou de dépliage ne change pas la
    /// cible — Drive et Gmail en produisent en continu (survol, compteurs, chargement).
    nonisolated static func sameTarget(_ a: DesktopControl, _ b: DesktopControl) -> Bool {
        let stateful: Set<String> = ["AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXSlider", "AXSwitch", "AXIncrementor"]
        if a.textInput || b.textInput || stateful.contains(a.role) { return a == b }
        return a.role == b.role && a.subrole == b.subrole && a.label == b.label && a.identifier == b.identifier
            && a.actions == b.actions && a.enabled == b.enabled && a.editable == b.editable && a.url == b.url
            && a.ancestors == b.ancestors && a.collectionPath == b.collectionPath && a.parentPath == b.parentPath
            && a.frame == b.frame
    }

    /// Champs qui diffèrent entre le contrôle observé et sa relecture.
    static func differences(_ a: DesktopControl, _ b: DesktopControl) -> String {
        var d: [String] = []
        if a.role != b.role { d.append("rôle \(a.role)→\(b.role)") }
        if a.label != b.label { d.append("libellé «\(a.label.prefix(30))»→«\(b.label.prefix(30))»") }
        if a.value != b.value { d.append("valeur «\(a.value.prefix(30))»→«\(b.value.prefix(30))»") }
        if a.actions != b.actions { d.append("actions \(a.actions)→\(b.actions)") }
        if a.editable != b.editable { d.append("éditable") }
        if a.enabled != b.enabled { d.append("activé \(a.enabled)→\(b.enabled)") }
        if a.subrole != b.subrole { d.append("sous-rôle") }
        if a.identifier != b.identifier { d.append("identifiant") }
        if a.url != b.url { d.append("url") }
        if a.selected != b.selected { d.append("sélection \(a.selected)→\(b.selected)") }
        if a.help != b.help { d.append("aide") }
        if a.frame != b.frame { d.append("cadre \(describe(a.frame))→\(describe(b.frame))") }
        if a.expanded != b.expanded { d.append("déplié") }
        if a.ancestors != b.ancestors || a.collectionPath != b.collectionPath || a.parentPath != b.parentPath { d.append("ascendance") }
        return d.isEmpty ? "identique" : d.joined(separator: ", ")
    }

    private func validated(_ id: Int, scene: DesktopScene) throws -> AXUIElement {
        try Task.checkCancellation()
        try lease.consume(scene.revision)
        let app = try validatedFrontmost(scene)
        let root = AXUIElementCreateApplication(app.processIdentifier)
        try validateFocusedWindow(root)
        guard let node = handles[id], let before = originalControls[id] else { throw DesktopRuntimeError.missingControl }
        var current = Self.control(node, id: id)
        current.ancestors = before.ancestors
        current.collectionPath = before.collectionPath
        current.parentPath = before.parentPath
        if let parent = selectionParents[id] { current.selected = current.selected || Self.bool(parent, kAXSelectedAttribute, fallback: false) }
        guard before.enabled else { throw DesktopRuntimeError.changed("contrôle « \(before.label.prefix(30)) » désactivé") }
        guard Self.sameTarget(before, current) else {
            throw DesktopRuntimeError.changed("contrôle « \(before.label.prefix(30)) » relu différent : \(Self.differences(before, current))")
        }
        let now = Self.frame(node)
        guard now == originalFrames[id] else {
            throw DesktopRuntimeError.changed("contrôle « \(before.label.prefix(30)) » déplacé \(Self.describe(originalFrames[id])) → \(Self.describe(now))")
        }
        return node
    }

    private func waitUntil(_ what: String, file: String = #fileID, line: Int = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<50 {
            try Task.checkCancellation()
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw DesktopRuntimeError.expired(what, file: file, line: line)
    }

    private static func textValue(_ node: AXUIElement, role: String) -> String {
        let direct = string(node, kAXValueAttribute)
        // Un compteur en retard ne doit jamais masquer un brouillon existant.
        if !direct.isEmpty { return direct }
        guard [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role),
              let count = attribute(node, kAXNumberOfCharactersAttribute) as? NSNumber,
              count.intValue >= 0, count.intValue <= 12000 else { return string(node, kAXValueAttribute) }
        if count.intValue == 0 { return "" }
        var range = CFRange(location: 0, length: count.intValue)
        guard let axRange = AXValueCreate(.cfRange, &range) else { return string(node, kAXValueAttribute) }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(node, kAXStringForRangeParameterizedAttribute as CFString, axRange, &result) == .success,
              let text = result as? String else { return string(node, kAXValueAttribute) }
        return text
    }

    private static func control(_ node: AXUIElement, id: Int) -> DesktopControl {
        let role = string(node, kAXRoleAttribute)
        let label = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXSubroleAttribute, kAXIdentifierAttribute]
            .map { string(node, $0) }.first { !$0.isEmpty } ?? ""
        var actions: CFArray?
        AXUIElementCopyActionNames(node, &actions)
        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(node, kAXValueAttribute as CFString, &settable)
        // Alex, 01/12 : Firefox déclare « désactivé » le champ Destinataires de Gmail alors qu'il a le focus et
        // reçoit la frappe. Un champ de texte qui tient le focus clavier est utilisable.
        var enabled = bool(node, kAXEnabledAttribute, fallback: true)
        if !enabled, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role) { enabled = bool(node, kAXFocusedAttribute, fallback: false) }
        return DesktopControl(id: id, role: role, label: String(label.prefix(120)),
            value: String(textValue(node, role: role).prefix([kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role) ? 12000 : 240)),
            actions: (actions as? [String] ?? []).sorted(),
            editable: settable.boolValue && [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
            enabled: enabled, subrole: string(node, kAXSubroleAttribute), identifier: string(node, kAXIdentifierAttribute),
            url: string(node, kAXURLAttribute), selected: bool(node, kAXSelectedAttribute, fallback: false),
            help: String(string(node, kAXHelpAttribute).prefix(240)), frame: frame(node), expanded: (attribute(node, "AXExpanded") as? NSNumber)?.boolValue)
    }
    private static func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success else { return nil }
        return value
    }
    private static func element(_ node: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(node, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }
    private static func string(_ node: AXUIElement, _ name: String) -> String {
        guard let value = attribute(node, name) else { return "" }
        return value as? String ?? (value as? URL)?.absoluteString ?? (value as? NSNumber)?.stringValue ?? ""
    }
    private static func bool(_ node: AXUIElement, _ name: String, fallback: Bool) -> Bool {
        (attribute(node, name) as? NSNumber)?.boolValue ?? fallback
    }
    /// Un lien « étalé » : il a la taille de sa carte (à 2 points près) et le point visé est dedans.
    static func stretchedLinkCovers(link: CGRect, card: CGRect, point: CGPoint) -> Bool {
        guard link.width > 1, link.height > 1, card.contains(point), link.contains(point) else { return false }
        return abs(link.minX - card.minX) <= 2 && abs(link.minY - card.minY) <= 2
            && abs(link.maxX - card.maxX) <= 2 && abs(link.maxY - card.maxY) <= 2
    }

    private static func frame(_ node: AXUIElement) -> CGRect? {
        guard let p = attribute(node, kAXPositionAttribute), let s = attribute(node, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero; var size = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(p, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(s, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
}

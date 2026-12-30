//
//  ProtectedGestures.swift
//  VoiceAction
//
//  Décision d'Alex du 03/12/2026 (D30, confirmée dans la session VoiceAction) : quatre familles de gestes
//  aujourd'hui refusées deviennent possibles, chacune par son interrupteur, éteint au départ :
//  envoyer ou publier, appeler, partager ou transférer, supprimer (corbeille seulement).
//  Payer ou acheter et donner un accès restent bloqués, sans interrupteur.
//  « Je valide à chaque fois » : un interrupteur allumé ne laisse rien partir tout seul ; chaque geste
//  attend l'accord d'Alex, par son empreinte sur le Mac (ou une preuve signée de son téléphone, plus tard).
//
//  Branché le 03/12 dans le clic demandé par l'humain (`ApplicationMission`, `ApplicationSequence`), derrière une
//  garde fermée par défaut (`ClosedProtectedGate`) : tant qu'aucune garde ouverte n'est donnée au pilote, il refuse
//  tout, comme avant. Une mission confiée par une IA reste refusée (la preuve du téléphone viendra par la porte).
//
//  Ce qui protège vraiment, c'est l'accord par empreinte à chaque geste : un clic simulé ne le donne pas.
//  L'interrupteur n'est qu'une intention. Il est rangé dans le trousseau plutôt que dans les préférences
//  de l'app (qu'un `defaults write` de n'importe quel programme changerait) ; illisible ou absent = refus.
//

import Foundation
import LocalAuthentication
import Security

/// Les familles de gestes protégés. Les six mêmes que la rubrique Envois (`ProtectedActionCatalog`).
enum ProtectedFamily: String, CaseIterable, Codable, Sendable {
    case send, call, share, delete, pay, access

    var title: String {
        switch self {
        case .send: "Envoyer ou publier"
        case .call: "Appeler"
        case .share: "Partager ou transférer"
        case .delete: "Supprimer"
        case .pay: "Payer ou acheter"
        case .access: "Donner un accès"
        }
    }

    /// D41 (11/12/2026) : les six familles ont un interrupteur, éteint au départ. Payer (sous plafond) et donner un accès
    /// deviennent possibles avec le « oui » d'Alex (avant : jamais, D30).
    var switchable: Bool { true }
    /// D41 : payer et donner un accès, et supprimer pour de bon : les gestes les plus lourds (confirmation renforcée possible).
    var heavy: Bool { self == .pay || self == .access }
}

enum ProtectedDecision: Equatable {
    /// Le libellé n'a rien de protégé.
    case free
    /// Refusé, comme aujourd'hui.
    case refused
    /// Possible, mais seulement après l'accord d'Alex pour ce geste précis.
    case needsHuman(Set<ProtectedFamily>)
}

enum ProtectedGestures {
    // Les mêmes mots que `ApplicationTargetResolver.protected`, rangés par famille.
    private static let words: [ProtectedFamily: Set<String>] = [
        .send: ["envoyer", "envoie", "send", "submit", "publier", "publish"],
        .delete: ["supprimer", "delete", "effacer", "erase"],
        .pay: ["acheter", "buy", "payer", "pay", "purchase", "checkout", "commander", "paiement", "payment"],
        .share: ["transferer", "transfer", "partager", "share"],
        .access: ["autoriser", "allow", "authorize", "logout", "deconnecter", "disconnect"],
    ]
    private static let callPhrases = [" appeler ", " demarrer l appel ", " lancer l appel ", " appel video ", " appel vocal ", " appel audio ",
                                      " start call ", " start a call ", " start video call ", " start voice call ", " video call ",
                                      " voice call ", " audio call ", " call back ", " nouvel appel ", " nouveau lien d appel ",
                                      " appel de groupe ", " new call ", " call link ", " group call "]
    /// Passer une commande est un paiement (relecture à froid du 06/12 : « Passer la commande » passait dans les navigateurs).
    /// Des phrases, pas le mot « commande » seul : « Mes commandes » se lit sans rien payer.
    private static let orderPhrases = [" passer la commande ", " passer commande ", " passer ma commande ", " valider la commande ", " valider ma commande ",
                                       " confirmer la commande ", " confirmer ma commande ", " finaliser la commande ", " finaliser ma commande ",
                                       " proceder au paiement ", " place order ", " place your order ", " place the order ", " confirm order ",
                                       " confirm your order ", " complete order ", " complete your order ", " complete purchase ", " order now "]
    /// Clore ou lancer un sprint agit pour toute une équipe : jamais réglable, rangé avec « donner un accès ».
    private static let teamPhrases = [" terminer le sprint ", " demarrer le sprint ", " complete sprint ", " start sprint ", " cloturer le sprint "]
    /// Un transfert d'argent est un paiement, pas un partage.
    private static let moneyWords: Set<String> = ["argent", "virement", "euro", "euros", "eur", "montant", "money", "funds", "payment", "paiement", "banque", "bank", "dollars", "usd"]
    /// D41 : supprimer pour de bon devient possible avec le « oui » (sur le Mac, « à la confirmation ») ; supprimer un COMPTE
    /// reste refusé (le plus grave en ligne, non levé par Alex).
    private static let permanentWords: Set<String> = ["definitivement", "definitive", "permanently", "permanent", "forever", "irreversible"]
    private static let accountWords: Set<String> = ["compte", "account", "profil", "profile"]
    static func accountDeletion(_ label: String) -> Bool { !accountWords.isDisjoint(with: Set(FileVoiceTarget.words(label))) }
    /// Clore ou lancer un sprint agit pour toute une équipe : toujours refusé (non levé par D41).
    static func teamAction(_ label: String) -> Bool {
        let text = " " + FileVoiceTarget.words(label).joined(separator: " ") + " "
        return teamPhrases.contains(where: text.contains)
    }
    private static let permanentPhrases = [" vider la corbeille ", " empty trash ", " empty bin ", " empty the trash ", " empty the bin ", " vider le dossier "]
    /// Mettre à la corbeille : une suppression (qu'on peut défaire), rangée « supprimer » comme le font les gardes.
    private static let trashPhrases = [" placer dans la corbeille ", " mettre a la corbeille ", " mettre dans la corbeille ", " deplacer vers la corbeille ",
                                       " move to trash ", " move to bin ", " move to the trash "]

    /// Toutes les familles qu'un libellé touche. Vide : rien de protégé.
    static func families(in label: String) -> Set<ProtectedFamily> {
        var found = recognizedFamilies(in: label)
        // filet : un libellé que le pilote juge protégé sans qu'une famille soit reconnue reste refusé
        if found.isEmpty, ApplicationTargetResolver.protected(label) { found.insert(.access) }
        return found
    }

    /// Les familles reconnues par le vocabulaire, sans le filet. Le pilote des 8 apps les lit aussi
    /// (`ApplicationTargetResolver.protected`) : un seul vocabulaire pour toutes les gardes.
    static func recognizedFamilies(in label: String) -> Set<ProtectedFamily> {
        let tokens = FileVoiceTarget.words(label)
        let set = Set(tokens)
        let text = " " + tokens.joined(separator: " ") + " "
        var found = Set(words.filter { !$0.value.isDisjoint(with: set) }.keys)
        if callPhrases.contains(where: text.contains) { found.insert(.call) }
        if orderPhrases.contains(where: text.contains) { found.insert(.pay) }
        if teamPhrases.contains(where: text.contains) { found.insert(.access) }
        if found.contains(.share), !moneyWords.isDisjoint(with: set) { found.insert(.pay) }
        // « Vider la corbeille » ne porte aucun mot de suppression, mais c'en est une, et définitive
        if permanentPhrases.contains(where: text.contains) || trashPhrases.contains(where: text.contains) { found.insert(.delete) }
        return found
    }

    static func permanentDeletion(_ label: String) -> Bool {
        let tokens = FileVoiceTarget.words(label)
        let text = " " + tokens.joined(separator: " ") + " "
        return !permanentWords.isDisjoint(with: Set(tokens)) || permanentPhrases.contains(where: text.contains)
    }

    /// Ce qu'il faut faire d'un libellé, selon les interrupteurs allumés.
    /// Interrupteurs éteints (le départ) : tout ce qui est protégé reste refusé.
    static func decide(label: String, enabled: Set<ProtectedFamily>) -> ProtectedDecision {
        let found = families(in: label)
        guard !found.isEmpty else { return .free }
        guard found.allSatisfy({ $0.switchable && enabled.contains($0) }) else { return .refused }
        if found.contains(.delete), accountDeletion(label) { return .refused }
        if teamAction(label) { return .refused }
        return .needsHuman(found)
    }

    /// La même décision pour un vrai contrôle trouvé à l'écran : son nom, son texte visible, son identifiant.
    /// Un bouton « Corbeille » sans mot de suppression est une mise à la corbeille (famille « supprimer »).
    static func decide(control item: DesktopControl, enabled: Set<ProtectedFamily>) -> ProtectedDecision {
        guard ApplicationTargetResolver.protectedControl(item) else { return .free }
        let shown = item.label + " " + item.visibleText.joined(separator: " ")
        var found = families(in: shown).union(families(in: item.identifier))
        if found.isEmpty { found = [.delete] }
        guard found.allSatisfy({ $0.switchable && enabled.contains($0) }) else { return .refused }
        if found.contains(.delete), accountDeletion(shown) { return .refused }
        if teamAction(shown) { return .refused }
        return .needsHuman(found)
    }

    /// Les caractères invisibles de direction (U+200E…) que WhatsApp met devant beaucoup de noms.
    static func visible(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter {
            !(0x200B...0x200F).contains($0.value) && !(0x202A...0x202E).contains($0.value) && !(0x2066...0x2069).contains($0.value) && $0.value != 0xFEFF
        })).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// « Démarrer l'appel vocal avec <nom> » : le nom de la discussion ouverte (WhatsApp, vu le 04/12/2026).
    private static let callWith = try! NSRegularExpression(
        pattern: #"^(?:d[ée]marrer l['’]appel (?:vocal|vid[ée]o)|start (?:a )?(?:voice|video) call|(?:voice|video) call) with (.+)$|^d[ée]marrer l['’]appel (?:vocal|vid[ée]o) avec (.+)$"#,
        options: [.caseInsensitive])

    /// Ce qui est prêt à partir dans une messagerie : la discussion ouverte, lue sur son bouton d'appel, et le
    /// texte du champ de saisie le plus bas de la fenêtre (le champ de recherche, en haut, ne compte pas).
    /// Formes relevées dans le vrai WhatsApp par la session d'Ana le 04/12/2026. Rien d'inventé : sans bouton
    /// d'appel, le destinataire reste vide.
    static func messagingOutgoing(in scene: DesktopScene) -> (recipient: String, text: String) {
        var names: [String] = []
        for control in scene.controls where control.enabled && control.role == "AXButton" {
            let label = visible(control.label)
            let range = NSRange(label.startIndex..., in: label)
            guard let match = callWith.firstMatch(in: label, range: range) else { continue }
            for group in [1, 2] where match.range(at: group).location != NSNotFound {
                if let found = Range(match.range(at: group), in: label) { names.append(String(label[found]).trimmingCharacters(in: .whitespaces)) }
            }
        }
        var distinct = Array(Set(names))
        // sans bouton d'appel (discussion avec soi-même, par exemple) : le titre de la discussion, seul bouton de la
        // barre du haut de la conversation qui n'est pas un outil. Plusieurs candidats : on ne devine pas.
        if distinct.isEmpty { distinct = headerTitles(in: scene) }
        let inputs = scene.controls.filter { $0.textInput && $0.enabled }
        let composer = inputs.max { ($0.frame?.midY ?? -1) < ($1.frame?.midY ?? -1) }
        return (distinct.count == 1 ? distinct[0] : "", composer.map { $0.value.trimmingCharacters(in: .whitespacesAndNewlines) } ?? "")
    }

    /// Le titre de la discussion ouverte, quand il n'y a pas de bouton d'appel. Relevé dans le vrai WhatsApp le 04/12/2026
    /// (discussion avec soi-même, par la session d'Ana) : la barre du haut porte « ‹LRM›Options », « ‹LRM›Nouvelle
    /// discussion » et le titre « Alex » ; WhatsApp met un caractère invisible U+200E devant le nom de SES boutons,
    /// jamais devant un nom de personne. Règle : un bouton du haut de la fenêtre (15 %), hors du tiers gauche (liste des
    /// discussions), sans U+200E, qui n'est pas un outil connu. Sert aussi au rapport du banc quand rien n'est reconnu.
    static func headerTitles(in scene: DesktopScene) -> [String] {
        guard let window = scene.windowFrame, window.width > 0, window.height > 0 else { return [] }
        let tools: Set<String> = ["rechercher", "recherche", "search", "menu", "plus d options", "more options", "options", "infos", "info",
                                  "appel", "appel vocal", "appel video", "call", "voice call", "video call", "fermer", "close", "retour", "back",
                                  "nouvelle discussion", "new chat", "discussions", "chats"]
        var titles: [String] = []
        for control in scene.controls where control.enabled && control.role == "AXButton" {
            guard let frame = control.frame else { continue }
            let x = (frame.midX - window.minX) / window.width, y = (frame.midY - window.minY) / window.height
            let label = visible(control.label)
            let markedByApp = control.label.unicodeScalars.contains { (0x200E...0x200F).contains($0.value) }
            guard y < 0.15, x >= 0.34, !markedByApp, !label.isEmpty, !tools.contains(VoiceConfirmation.normalized(label)),
                  callWith.firstMatch(in: label, range: NSRange(label.startIndex..., in: label)) == nil else { continue }
            if !titles.contains(label) { titles.append(label) }
        }
        return titles
    }

    /// Ce qui est prêt à partir dans une fenêtre : le destinataire et le texte. Une messagerie se lit à sa façon
    /// (ci-dessus) ; les autres fenêtres par leurs champs de saisie. Rien d'inventé : un champ vide reste vide.
    static func outgoing(in scene: DesktopScene, app: SupportedApplication? = nil) -> (recipient: String, text: String) {
        if app == .whatsapp { return messagingOutgoing(in: scene) }
        return outgoing(in: scene)
    }

    /// Première lecture, la même pour toutes les apps : les champs de saisie de la fenêtre.
    static func outgoing(in scene: DesktopScene) -> (recipient: String, text: String) {
        let recipientNames: Set<String> = ["a", "to", "destinataires", "destinataire", "recipients", "recipient", "cc", "cci", "bcc"]
        var recipients: [String] = []
        var texts: [String] = []
        for field in scene.controls where field.textInput && field.enabled {
            let value = field.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            let name = ApplicationTargetResolver.normalized(field.label)
            if recipientNames.contains(name) || recipientNames.contains(where: { name.hasPrefix($0 + " ") }) { recipients.append(value) }
            else { texts.append(field.label.isEmpty ? value : field.label + " : " + value) }
        }
        return (recipients.joined(separator: ", "), texts.joined(separator: "\n"))
    }
}

extension ProtectedDecision {
    /// Les familles qui attendent l'accord de l'humain ; nil si le geste est libre ou refusé.
    var families: Set<ProtectedFamily>? { if case .needsHuman(let found) = self { found } else { nil } }
}

/// Ce que le pilote s'apprête à faire, montré en entier à l'humain avant son accord.
struct ProtectedGestureRequest: Equatable, Sendable {
    let families: Set<ProtectedFamily>
    let app: String
    let window: String
    let control: String
    let recipient: String
    let text: String
}

/// La garde des gestes protégés, donnée au pilote. Elle dit quelles familles sont allumées et demande
/// l'accord de l'humain pour un geste précis. Une IA ne passe jamais par elle pour valider.
@MainActor
protocol ProtectedGestureGate: AnyObject {
    var enabledFamilies: Set<ProtectedFamily> { get }
    func authorize(_ request: ProtectedGestureRequest) async -> Bool
    /// D31 (décision d'Alex du 04/12/2026, « Ma voix seule ») : les familles qu'une IA peut demander, l'accord
    /// étant dit à voix haute par l'humain et entendu par l'app elle-même. Aucune par défaut.
    var voiceFamilies: Set<ProtectedFamily> { get }
    /// D31 : l'app dit elle-même ce qui va partir, écoute la réponse de l'humain dans le micro, et rend son choix.
    /// Ce n'est jamais l'IA qui rapporte l'accord.
    func authorizeByVoice(_ request: ProtectedGestureRequest) async -> Bool
    /// Pourquoi le dernier accord à la voix a été refusé, en une phrase à redire à l'humain (sans nom ni texte).
    var voiceRefusal: String? { get }
    /// D37 : un « oui » d'Alex à la voix pour autre chose qu'un envoi (étape d'achat, banc demandé par une IA).
    func confirmByVoice(_ question: String, what: String) async -> Bool
}

extension ProtectedGestureGate {
    var voiceFamilies: Set<ProtectedFamily> { [] }
    func authorizeByVoice(_ request: ProtectedGestureRequest) async -> Bool { false }
    var voiceRefusal: String? { nil }
    func confirmByVoice(_ question: String, what: String) async -> Bool { false }
}

/// La garde de départ : rien d'allumé, aucun accord. Le pilote refuse alors tout, comme avant D30.
@MainActor
final class ClosedProtectedGate: ProtectedGestureGate {
    var enabledFamilies: Set<ProtectedFamily> { [] }
    func authorize(_ request: ProtectedGestureRequest) async -> Bool { false }
}

/// D41 (contrôle de sécurité du 11/12) : le plafond par paiement et l'accord renforcé, rangés dans le trousseau comme les
/// interrupteurs (un `defaults write` ne les change pas). Jamais réglés : 50 € et « oui » seul (le choix d'Alex). Illisibles :
/// la position sûre (aucun paiement, empreinte exigée). Le plafond ne dépasse jamais ce que propose l'écran de réglage.
struct HeavySettingsStore {
    struct Settings: Codable, Equatable { var ceiling: Int; var strong: Bool }
    static let fresh = Settings(ceiling: 50, strong: false)
    static let safe = Settings(ceiling: 0, strong: true)
    static let account = "paiement-et-accord"
    static let configuredKey = "VoiceAction.paiement.regle-une-fois"
    let service: String
    init(service: String = ProtectedSwitchStore.defaultService) { self.service = service }
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: Self.account]
    }
    func read() -> Settings {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound {
            // relecture à froid du 11/12 : réglé une fois puis effacé du trousseau = position sûre (jamais 50 € sans empreinte)
            if UserDefaults.standard.bool(forKey: Self.configuredKey) { return Self.safe }
            // un ancien réglage dans les préférences (versions d'essai) : le plus strict des deux l'emporte
            let old = UserDefaults.standard
            guard old.object(forKey: GuardRules.PaymentCeiling.key) != nil || old.object(forKey: GuardRules.StrongConsentKey.key) != nil else { return Self.fresh }
            let ceiling = old.object(forKey: GuardRules.PaymentCeiling.key) == nil ? Self.fresh.ceiling : min(Self.fresh.ceiling, max(0, old.integer(forKey: GuardRules.PaymentCeiling.key)))
            return Settings(ceiling: GuardRules.PaymentCeiling.choices.last(where: { $0 <= ceiling }) ?? 0,
                            strong: Self.fresh.strong || old.bool(forKey: GuardRules.StrongConsentKey.key))
        }
        guard status == errSecSuccess, let data = item as? Data, let s = try? JSONDecoder().decode(Settings.self, from: data),
              GuardRules.PaymentCeiling.choices.contains(s.ceiling) else { return Self.safe }
        return s
    }
    @discardableResult
    func save(_ s: Settings) -> Bool {
        guard GuardRules.PaymentCeiling.choices.contains(s.ceiling), let data = try? JSONEncoder().encode(s) else { return false }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "VoiceAction : plafond de paiement et accord renforcé"
        let ok = SecItemAdd(item as CFDictionary, nil) == errSecSuccess
        if ok, service == ProtectedSwitchStore.defaultService { UserDefaults.standard.set(true, forKey: Self.configuredKey) }
        return ok
    }
    @discardableResult
    func erase() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// Les interrupteurs, rangés dans le trousseau. Illisible, absent ou incohérent = tout éteint.
struct ProtectedSwitchStore {
    static let defaultService = "io.github.af2l.voiceaction.gestes-proteges"
    static let account = "interrupteurs"
    let service: String

    init(service: String = ProtectedSwitchStore.defaultService) { self.service = service }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: Self.account]
    }

    /// Les familles allumées. Tout ce qui ne se lit pas exactement comme prévu vaut « tout éteint ».
    func enabled() -> Set<ProtectedFamily> {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return [] }
        return Self.decode(data)
    }

    static func decode(_ data: Data) -> Set<ProtectedFamily> {
        guard let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        let families = names.compactMap(ProtectedFamily.init(rawValue:))
        // un nom inconnu, un doublon ou une famille qui ne s'allume jamais : le réglage est tenu pour illisible
        guard families.count == names.count, Set(families).count == families.count, families.allSatisfy(\.switchable) else { return [] }
        return Set(families)
    }

    /// Remplace l'état. Rend faux si le trousseau refuse ; l'appelant doit alors considérer tout éteint.
    @discardableResult
    func save(_ families: Set<ProtectedFamily>) -> Bool {
        let kept = families.filter(\.switchable).map(\.rawValue).sorted()
        guard let data = try? JSONEncoder().encode(kept) else { return false }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "VoiceAction : gestes protégés"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult
    func erase() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// L'accord d'Alex, donné par lui-même : une IA ne valide jamais à sa place.
protocol HumanPresence: Sendable {
    /// Demande l'accord pour une raison dite en clair. Faux si refusé, annulé ou impossible.
    func confirm(_ reason: String) async -> Bool
}

/// L'empreinte (Touch ID), demandée par le système : un clic simulé à l'écran ne la donne pas.
/// Sans empreinte possible (capot fermé, clavier sans lecteur), le Mac propose son mot de passe.
struct TouchIDPresence: HumanPresence {
    func confirm(_ reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// Une présence dont la réponse est fixée d'avance : pour l'essai à l'écran et les tests, jamais dans l'app réelle.
struct FixedPresence: HumanPresence {
    let answer: Bool
    func confirm(_ reason: String) async -> Bool { answer }
}

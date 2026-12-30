//
//  GuardRules.swift
//  VoiceAction
//
//  Les règles uniques (étape 1 du plan docs/app-complete-plan.md, D36-D37). Audit du 06/12 (docs/audit-gestes.md) :
//  deux listes d'apps interdites qui ne se suivaient pas (Ana 10, VoiceAction 67), et un classement et des gardes qui ne
//  parlaient pas le même vocabulaire. Désormais :
//  - un SOCLE dans le code (`AnyAppArms.neverPiloted` et ses préfixes) que personne ne retire ;
//  - des apps interdites EN PLUS, ajoutées par l'utilisateur (jamais retirées du socle) ;
//  - les étapes d'achat (« Ajouter au panier »…) et un banc découverte demandé par une IA : le « oui » d'Alex à la voix
//    (D37), entendu par VoiceAction elle-même ; payer reste toujours refusé ;
//  - un fichier exporté pour Ana (`garde-fous.json`) : une COPIE en lecture pour elle, la règle vit ici.
//

import Foundation

@MainActor
enum GuardRules {
    static let extraAppsKey = "VoiceAction.regles.appsInterditesEnPlus"
    /// Les réglages de l'app ; sous les tests, un domaine à part (relecture du 06/12 : les tests tournent DANS l'app et
    /// vidaient la vraie liste d'Alex le temps d'un essai).
    nonisolated(unsafe) static var defaults: UserDefaults = RunContext.underTests ? UserDefaults(suiteName: "VoiceActionTests.regles")! : .standard

    /// Les apps qu'une IA ne pilote jamais, ajoutées par l'utilisateur en plus du socle.
    static var extraNeverPiloted: Set<String> {
        get { Set((defaults.stringArray(forKey: extraAppsKey) ?? []).map { $0.lowercased() }) }
        set { defaults.set(newValue.map { $0.lowercased() }.sorted(), forKey: extraAppsKey) }
    }

    /// Le socle : ce que le code interdit, sans réglage possible.
    static func inCore(_ bundleID: String) -> Bool { !AnyAppArms.mayPilotCore(bundleID) }

    /// Ajouter une app à interdire (le socle n'a pas besoin d'être ajouté, il l'est déjà).
    static func forbid(_ bundleID: String) {
        let id = bundleID.lowercased()
        guard !id.isEmpty, !inCore(id) else { return }
        extraNeverPiloted.insert(id)
    }

    /// Retirer une app des ajouts de l'utilisateur ; une app du socle reste interdite quoi qu'on fasse.
    @discardableResult
    static func allow(_ bundleID: String) -> Bool {
        let id = bundleID.lowercased()
        guard !inCore(id) else { return false }
        extraNeverPiloted.remove(id)
        return true
    }

    // MARK: Étapes d'achat (D37)

    // relecture à froid du 06/12 : « Ajouter les deux au panier », « Add to shopping cart » passaient ; un verbe d'ajout ET un
    // mot de panier, n'importe où, suffisent désormais, et les adresses collées (« addtocart ») comptent aussi
    private static let addVerbs: Set<String> = ["ajouter", "ajoute", "ajoutez", "ajout", "mettre", "mets", "mettez", "add", "put"]
    private static let cartWords: Set<String> = ["panier", "caddie", "cart", "basket", "bag", "trolley"]
    private static let gluedSteps = ["addtocart", "addtobasket", "addtobag", "add2cart", "ajoutpanier", "ajouterpanier", "ajoutaupanier", "cartadd", "basketadd"]

    /// Une étape vers un achat (pas un paiement : celui-ci reste toujours refusé).
    static func isPurchaseStep(_ label: String) -> Bool {
        let tokens = FileVoiceTarget.words(label)
        if !addVerbs.isDisjoint(with: tokens), !cartWords.isDisjoint(with: tokens) { return true }
        if tokens.contains(where: { t in gluedSteps.contains(where: t.contains) }) { return true }
        // « /cart/add?id=… » : le panier puis l'ajout
        return zip(tokens, tokens.dropFirst()).contains { cartWords.contains($0.0) && addVerbs.contains($0.1) }
    }

    /// D41 : « accord renforcé » (empreinte en plus du « oui ») pour payer, donner un accès, supprimer pour de bon ; éteint
    /// au départ (« juste oui pour le moment, mais configurable dans l'app »).
    enum StrongConsentKey { static let key = "VoiceAction.accord.renforce" }   // ancien rangement (préférences), plus lu

    // MARK: Paiement (D41, décision d'Alex du 11/12/2026 : « oui, plafond géré, un système pour le régler dans l'app ;
    // seulement les données déjà enregistrées, ou si l'utilisateur saisit lui-même les données »)

    enum PaymentCeiling {
        static let key = "VoiceAction.paiement.plafond"   // ancien rangement (préférences), plus lu
        static let choices = [0, 20, 50, 100, 200, 500, 1000]
        /// Où sont rangés le plafond et l'accord renforcé (le trousseau ; un essai en donne un à part).
        nonisolated(unsafe) static var store = HeavySettingsStore()
        /// Le plafond par paiement, en euros ; 0 = aucun paiement possible. 50 € au départ.
        static func euros() -> Int { store.read().ceiling }
    }

    /// Le montant à payer lu sur la page : d'abord une ligne qui dit « total », « à payer » ou « montant », sinon le bouton
    /// lui-même (« Payer 24,99 € ») ; nil si rien de lisible ou plusieurs montants différents sans total (jamais deviné).
    static func paymentAmount(_ scene: DesktopScene, button: DesktopControl) -> Decimal? {
        // relecture à froid du 11/12 : jamais un nombre lu à moitié (« 1500 € » lu 500) ; un nombre commence et finit sur
        // une limite (ni chiffre, ni séparateur suivi d'un chiffre) ; « 1,234.56 » (ambigu) n'est pas lu du tout
        let number = #"((?:\d{1,3}(?:[ .\x{202F}\x{00A0}]\d{3})+|\d+)(?:[.,]\d{1,2})?)"#
        let pattern = #"(?<![\d.,])(?:€|\beur\b)\s*"# + number + #"(?![.,]?\d)|(?<![\d.,])"# + number + #"(?![.,]?\d)\s*(?:€|\beur\b|\beuros?\b)"#
        func amounts(_ text: String) -> [Decimal] {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
                let r = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
                guard let range = Range(r, in: text) else { return nil }
                var s = String(text[range]).replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: " ", with: "")
                if s.contains(",") { s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
                else if s.filter({ $0 == "." }).count > 1 || (s.split(separator: ".").last.map { $0.count == 3 } ?? false) { s = s.replacingOccurrences(of: ".", with: "") }
                return Decimal(string: s)
            }
        }
        func text(_ c: DesktopControl) -> String { [c.label, c.value, c.visibleText.joined(separator: " ")].joined(separator: " ") }
        let all = scene.controls.map(text)
        // une autre monnaie sur la page : on ne sait pas ce qui sera débité, on ne lit rien
        let foreign = #"[$£¥]|\b(?:usd|gbp|chf|cad|jpy|dollars?)\b"#
        if all.contains(where: { $0.range(of: foreign, options: [.regularExpression, .caseInsensitive]) != nil }) { return nil }
        // contrôle de sécurité du 11/12 : un montant en euros que la lecture ne sait pas lire, n'importe où sur la page : on ne lit
        // rien (jamais un repli sur des montants plus petits)
        let euroNear = #"(?:€|\beur\b)\s*\d|\d\s*(?:€|\beur\b|\beuros?\b)"#
        // chaque montant en euros, un par un : il en faut autant de lus que de « € » collés à un chiffre sur la ligne
        let euroRegex = try? NSRegularExpression(pattern: euroNear, options: .caseInsensitive)
        for line in all + [text(button)] {
            let marks = euroRegex?.numberOfMatches(in: line, range: NSRange(line.startIndex..., in: line)) ?? 0
            if marks > amounts(line).count { return nil }
        }
        // le PLUS GRAND de tous les montants de la page et du bouton : le plafond se juge sur lui, et c'est lui qui est dit à
        // Alex ; aucune ligne (« total », « payer en 4 fois ») ne peut en cacher une autre
        return (amounts(text(button)) + all.flatMap(amounts)).max()
    }

    static func euros(_ amount: Decimal) -> String {
        let f = NumberFormatter(); f.numberStyle = .currency; f.currencyCode = "EUR"; f.locale = Locale(identifier: "fr_FR")
        return f.string(from: amount as NSDecimalNumber) ?? "\(amount) €"
    }

    // MARK: Panier (D40, décision d'Alex du 11/12/2026)
    // Retirer un article d'un PANIER, ou aller du panier au formulaire de commande : une étape d'achat (le « oui » d'Alex à
    // voix haute quand une IA le demande), SEULEMENT sur une page de panier. Ailleurs : supprimer et commander restent
    // refusés ; payer, confirmer, finaliser une commande : toujours refusés, panier ou pas.

    // mots EXACTS du chemin : « bag » seul est écarté (une catégorie « bags » n'est pas un panier)
    private static let cartPathWords: Set<String> = ["panier", "cart", "basket", "caddie", "shoppingcart", "shoppingbag", "minicart", "monpanier"]
    private static let removeWords: Set<String> = ["supprimer", "retirer", "enlever", "remove", "delete", "effacer", "corbeille", "trash"]
    private static let checkoutPhrases = [" passer commande ", " passer la commande ", " passer ma commande ", " commander ", " valider mon panier ",
                                          " valider le panier ", " valider votre panier ", " continuer ma commande ", " continuer la commande ",
                                          " proceed to checkout ", " go to checkout ", " checkout ", " check out ", " continue to checkout "]
    /// Ce qui reste un paiement, même sur un panier : jamais une étape de panier.
    private static let neverCartWords: Set<String> = ["payer", "pay", "paiement", "payment", "acheter", "buy", "purchase", "confirmer", "confirm",
                                                      "finaliser", "complete", "place", "maintenant", "now", "definitivement", "compte", "account",
                                                      // relecture à froid du 11/12 : paiements express, cartes et adresses enregistrées
                                                      "paypal", "klarna", "alma", "oney", "applepay", "gpay", "express", "clic", "click", "carte",
                                                      "card", "cartes", "cards", "adresse", "address", "iban", "cb", "visa", "mastercard", "abonnement",
                                                      "subscription", "enregistree", "enregistre", "saved", "wallet", "portefeuille"]

    /// Des morceaux d'adresse qui disent paiement, livraison, récapitulatif ou confirmation : jamais un panier.
    private static let notCartSegments: Set<String> = ["payment", "paiement", "pay", "payer", "review", "confirm", "confirmation", "confirmer",
                                                       "order", "orders", "commande", "commandes", "livraison", "shipping", "delivery", "billing",
                                                       "facturation", "success", "thankyou", "merci", "receipt", "recapitulatif", "summary", "place",
                                                       "placeorder", "buy", "purchase", "achat", "valider", "validation"]
    private static let cartTail: Set<String> = ["view", "index", "show", "default"]

    /// Une page de panier (contrôle de sécurité du 11/12) : le DERNIER morceau du chemin est un mot de panier (« /checkout/cart »,
    /// « /panier », « /gp/cart/view.html ») ; aucun morceau ne parle de paiement, de livraison ou de confirmation. Ni le domaine,
    /// ni la recherche (« ?q=panier ») ne comptent.
    static func cartPage(_ url: String) -> Bool {
        guard let u = URL(string: url.trimmingCharacters(in: .whitespaces)), let host = u.host, !host.isEmpty else { return false }
        // relecture à froid du 11/12 : « /cart?step=payment », « /cart#checkout » : la suite de l'adresse compte aussi
        let tail = [u.query ?? "", u.fragment ?? ""].joined(separator: " ")
        if !notCartSegments.isDisjoint(with: FileVoiceTarget.words(tail)) || FileVoiceTarget.words(tail).contains("checkout") { return false }
        let segments = u.path.split(separator: "/").map { String($0.split(separator: ".").first ?? "") }
            .filter { !$0.isEmpty && !$0.allSatisfy(\.isNumber) }
        guard !segments.isEmpty else { return false }
        if segments.contains(where: { !notCartSegments.isDisjoint(with: FileVoiceTarget.words($0)) }) { return false }
        var last = segments[segments.count - 1].lowercased()
        if cartTail.contains(last), segments.count >= 2 { last = segments[segments.count - 2].lowercased() }
        let words = FileVoiceTarget.words(last)
        return cartPathWords.contains(last) || (words.count <= 3 && !cartPathWords.isDisjoint(with: words))
    }

    /// La forme d'un bouton de panier : retirer un article, ou aller au formulaire. Jamais un paiement.
    static func cartStepLabel(_ label: String) -> Bool {
        let tokens = FileVoiceTarget.words(label)
        guard !tokens.isEmpty, neverCartWords.isDisjoint(with: tokens) else { return false }
        let text = " " + tokens.joined(separator: " ") + " "
        return !removeWords.isDisjoint(with: tokens) || checkoutPhrases.contains(where: text.contains)
    }

    /// Le libellé qui fait de ce clic une étape de panier (D40), sur cette page ; nil sinon. Un SEUL libellé payant parmi
    /// ceux du contrôle suffit à refuser (son nom dit « Supprimer » mais son texte « Payer » : refusé).
    static func cartStep(_ labels: [String], urls: [String]) -> String? {
        guard urls.contains(where: cartPage) else { return nil }
        let shown = labels.filter { !$0.isEmpty }
        guard shown.allSatisfy({ neverCartWords.isDisjoint(with: FileVoiceTarget.words($0)) }) else { return nil }
        return shown.first(where: cartStepLabel)
    }

    /// Une page qui montre des champs de carte ou de paiement n'est jamais un panier (tiroir de paiement ouvert sur /cart).
    static func paymentFieldsVisible(_ scene: DesktopScene) -> Bool {
        let words: Set<String> = ["cvv", "cvc", "cryptogramme", "expiration", "expiry", "iban"]
        return scene.controls.contains { c in
            let w = Set(FileVoiceTarget.words(c.label + " " + c.help + " " + c.identifier))
            return c.textInput && (!words.isDisjoint(with: w) || (w.contains("carte") && w.contains("numero")) || (w.contains("card") && w.contains("number")))
        }
    }

    static func cartQuestion(_ label: String, app: String) -> String {
        "Dans \(app), Ana veut faire une étape du panier : « \(String(label.prefix(80))) ». Tu es d'accord ? Dis oui pour continuer."
    }

    /// Le texte d'un contrôle qui en fait une étape d'achat : son nom, son texte visible, son identifiant, ou le nom demandé.
    static func purchaseText(_ control: DesktopControl, asked: String? = nil) -> String? {
        [control.label, control.visibleText.joined(separator: " "), control.identifier, asked ?? ""]
            .first { !$0.isEmpty && isPurchaseStep($0) }
    }

    static func purchaseQuestion(_ label: String, app: String) -> String {
        "Dans \(app), Ana veut faire une étape d'achat : « \(String(label.prefix(80))) ». Tu es d'accord ? Dis oui pour continuer."
    }

    static func aiBenchQuestion(_ app: String) -> String {
        "Ana veut lancer le banc découverte sur \(String(app.prefix(60))) : il va essayer des gestes sans risque et remettre l'app comme avant. Tu es d'accord ? Dis oui pour lancer."
    }

    // MARK: Le fichier pour Ana

    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction", isDirectory: true)
    }

    /// Le contenu exporté : la règle telle que VoiceAction l'applique, pour qu'Ana ne propose jamais plus large.
    static func document(voiceFamilies: Set<ProtectedFamily>) -> [String: Any] {
        ["version": 1,
         "note": "Copie des règles de VoiceAction pour Ana (lecture seule). VoiceAction reste le dernier verrou : un fichier absent ou illisible = tout refuser.",
         "apps_jamais_pilotees_socle": AnyAppArms.neverPiloted.sorted(),
         "prefixes_jamais_pilotes_socle": AnyAppArms.neverPilotedPrefixes.sorted(),
         "apps_jamais_pilotees_en_plus": extraNeverPiloted.sorted(),
         // relecture à froid du 06/12 : ChatGPT et Claude sont dans le socle (« bundle: » refusé) ET pilotés par leur nom
         "apps_connues_par_leur_nom": SupportedApplication.allCases.map { $0.rawValue + " = " + $0.bundleID },
         "note_apps": "Le socle vaut pour « bundle:<identifiant> ». Les apps connues se pilotent par leur nom (chrome, whatsapp, chatGPT…), avec leurs propres gardes ; jamais par « bundle: ».",
         "messageries_lecture_seule": AnyAppArms.messagingBundles.sorted(),
         "familles_toujours_refusees": ["payer", "donner un accès", "supprimer pour de bon"],
         "familles_avec_oui_a_la_voix": voiceFamilies.map(\.title).sorted(),
         "etapes_achat": "oui à la voix d'Alex (D37)",
         "banc_decouverte_par_une_ia": "frappe ou clic récent + oui à la voix d'Alex (D37)",
         "mis_a_jour": ISO8601DateFormatter().string(from: Date())]
    }

    /// Écrit `garde-fous.json` (dossier privé de VoiceAction) d'un coup.
    static func export(voiceFamilies: Set<ProtectedFamily>, folder: URL = defaultFolder) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: document(voiceFamilies: voiceFamilies), options: [.prettyPrinted, .sortedKeys])
        let file = folder.appendingPathComponent("garde-fous.json")
        try data.write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// D41 : l'empreinte en plus du « oui » pour les gestes lourds, si Alex l'allume.
enum StrongConsent {
    static func enabled() -> Bool { GuardRules.PaymentCeiling.store.read().strong }
}

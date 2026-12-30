import Foundation

/// L'identité d'essai des tests d'achat (11/12/2026, D40 : « les formulaires d'essai se remplissent avec une identité d'essai,
/// jamais de carte, jamais envoyés »). Un faux nom et une adresse d'exemple, réglables dans la rubrique « Tests d'achat » ;
/// rangés dans ~/Library/Application Support/VoiceAction/identite-essai.json. Jamais un numéro de carte, un code ou un mot
/// de passe : une valeur qui y ressemble est refusée à l'enregistrement comme au remplissage.
struct TestIdentity: Codable, Equatable, Sendable {
    var prenom = "Jean"
    var nom = "Essai"
    var email = "jean.essai@example.com"
    var telephone = "0600000000"
    var adresse = "12 rue de l'Exemple"
    var codePostal = "75001"
    var ville = "Paris"

    static let fileName = "identite-essai.json"

    static func fileURL(base: URL? = nil) -> URL {
        let root = base ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "VoiceAction")
        return root.appending(path: fileName)
    }

    static func load(base: URL? = nil) -> TestIdentity {
        guard let data = try? Data(contentsOf: fileURL(base: base)), let id = try? JSONDecoder().decode(TestIdentity.self, from: data),
              id.problem == nil else { return TestIdentity() }
        return id
    }

    func save(base: URL? = nil) throws {
        if let problem { throw ApplicationActionError.guarded(problem) }
        let url = Self.fileURL(base: base)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    /// Les champs, dans l'ordre d'un formulaire, avec les noms qu'un site leur donne (désaccentués, minuscules).
    var fields: [(key: String, value: String, names: [String])] {
        [("prenom", prenom, ["prenom", "first name", "firstname", "given name", "votre prenom"]),
         ("nom", nom, ["nom", "last name", "lastname", "family name", "surname", "nom de famille", "votre nom"]),
         ("email", email, ["e mail", "email", "adresse e mail", "adresse email", "courriel", "mail", "votre e mail", "votre email", "adresse mail"]),
         ("telephone", telephone, ["telephone", "numero de telephone", "phone", "phone number", "mobile", "portable", "tel", "telephone mobile"]),
         ("adresse", adresse, ["adresse", "address", "rue", "adresse postale", "numero et rue", "street", "street address", "address line 1", "adresse ligne 1", "ligne d adresse 1"]),
         ("codePostal", codePostal, ["code postal", "postal code", "zip", "zip code", "cp", "postcode"]),
         ("ville", ville, ["ville", "city", "commune", "localite", "town"])]
    }

    /// Une raison de refuser cette identité, ou nil : jamais une suite de 12 chiffres ou plus (carte, IBAN), ni un champ vide.
    var problem: String? {
        for f in fields {
            let v = f.value.trimmingCharacters(in: .whitespaces)
            if v.isEmpty { return "Le champ « \(f.key) » de l'identité d'essai est vide." }
            if v.count > 120 { return "Le champ « \(f.key) » de l'identité d'essai est trop long." }
            if Self.looksLikeCard(v) { return "L'identité d'essai ne contient jamais de numéro de carte ou de compte (« \(f.key) »)." }
        }
        return nil
    }

    static func looksLikeCard(_ text: String) -> Bool {
        let digits = text.filter(\.isNumber)
        let compact = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        return digits.count >= 12 || compact.range(of: #"[A-Za-z]{2}\d{2}[A-Za-z0-9]{10,}"#, options: .regularExpression) != nil
    }

    /// Un champ qu'on ne remplit JAMAIS, même s'il porte un nom connu : carte, code, mot de passe, IBAN, date de naissance.
    static func forbiddenField(_ label: String) -> Bool {
        let words = Set(FileVoiceTarget.words(label))
        let never: Set<String> = ["carte", "card", "cvv", "cvc", "cryptogramme", "expiration", "expiry", "iban", "bic", "swift", "rib",
                                  "password", "passe", "pin", "code", "securite", "security", "naissance", "birth", "secu", "siret", "tva"]
        let n = " " + FileVoiceTarget.words(label).joined(separator: " ") + " "
        if n.contains(" code postal ") || n.contains(" postal code ") || n.contains(" zip code ") { return false }
        return !never.isDisjoint(with: words)
    }

    /// La valeur à écrire dans un champ de ce nom, ou nil (nom inconnu, ou champ interdit).
    func value(forField label: String) -> (key: String, value: String)? {
        guard !Self.forbiddenField(label) else { return nil }
        let n = FileVoiceTarget.words(label).joined(separator: " ")
        guard !n.isEmpty else { return nil }
        // nom exact d'abord, puis un nom connu contenu (« Votre adresse e-mail * ») ; « Nom » ne prend jamais « Prénom »
        if let f = fields.first(where: { $0.names.contains(n) }) { return (f.key, f.value) }
        let padded = " " + n + " "
        // « adresse e-mail » contient « adresse » et « e mail » : le nom connu le plus long gagne
        var best: (key: String, value: String, length: Int)?
        for f in fields {
            for name in f.names where padded.contains(" " + name + " ") && name.count > (best?.length ?? 0) {
                best = (f.key, f.value, name.count)
            }
        }
        return best.map { ($0.key, $0.value) }
    }

    /// Une page de commande (livraison, coordonnées, invité), jamais un compte, un profil ou des réglages.
    static func checkoutPage(_ url: String) -> Bool {
        guard let u = URL(string: url), u.host != nil else { return false }
        let words = Set(FileVoiceTarget.words(u.path + " " + (u.query ?? "") + " " + (u.fragment ?? "")))
        let never: Set<String> = ["compte", "account", "profil", "profile", "settings", "parametres", "reglages", "preferences", "moncompte", "myaccount"]
        let yes: Set<String> = ["checkout", "commande", "commander", "livraison", "delivery", "shipping", "order", "coordonnees", "guest",
                                "invite", "adresse", "address", "panier", "cart", "basket", "identification", "informations", "information"]
        return never.isDisjoint(with: words) && !yes.isDisjoint(with: words)
    }

    // MARK: Délai du « oui » (réglable dans la même rubrique)

    static let delayKey = "VoiceAction.achats.delaiOui"
    /// Le temps laissé à Alex pour dire « oui », de 15 à 90 s (30 s au départ).
    static func yesDelaySeconds(_ defaults: UserDefaults = .standard) -> Int {
        let v = defaults.integer(forKey: delayKey)
        return v == 0 ? 30 : min(90, max(15, v))
    }
}

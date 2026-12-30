//
//  AllowedContacts.swift
//  VoiceAction
//
//  La liste des personnes à qui Ana a le droit d'écrire (demande d'Alex, 03/12/2026 : « les contacts
//  autorisés aussi on doit le mettre, c'est important »). C'est une clé du garde-fou d'Ana : vide, elle
//  n'écrit à personne.
//
//  Le fichier est celui d'Ana, qu'elle relit à chaque demande d'envoi : un nom par ligne, en UTF-8 ; les
//  lignes vides et celles qui commencent par « # » ne comptent pas. Le nom entier est comparé sans tenir
//  compte des accents, des majuscules, des apostrophes, des tirets ni des espaces en trop (décision d'Alex
//  du 03/12/2026, « Oui, ignore les accents » ; chez Ana : chef/outils.py, cle_contact ; « œ » vaut « oe » et
//  « æ » vaut « ae »). Rien de plus large :
//  les mots restent entiers et dans leur ordre. `AllowedContacts.key` doit rester la même règle qu'Ana.
//
//  Règles à garder :
//  1. La liste ne se change qu'à la main, au clavier, dans la fenêtre : jamais à la voix, jamais par la
//     porte des IA, jamais par une consigne ou une mission. Ce fichier n'est donc utilisé que par la
//     fenêtre (un test le vérifie).
//  2. La porte des IA ne rend jamais son contenu ; le journal ne note que des nombres, pas les noms.
//  3. Le fichier est écrit en entier d'un coup (fichier à côté, puis remplacement), reste lisible par
//     Alex seul (droits 0600) et garde ses lignes « # ».
//  4. Il est relu à chaque ouverture de la rubrique, et juste avant chaque écriture.
//
//  Les fiches (prénom, mail, téléphone, WhatsApp…) sont dans un second fichier du même dossier,
//  contacts-coordonnees.json, avec les mêmes règles. Elles ne donnent aucun droit : seule la liste compte.
//
//  Depuis la 0.9.1, une fiche écrit dans la liste toutes les façons naturelles de dire la personne (voir
//  `ContactDirectory`, en bas) : toujours par un geste d'Alex dans la fenêtre, jamais autrement.
//

import Foundation

struct AllowedContacts: Equatable {
    /// Les lignes du fichier, telles quelles : commentaires et lignes vides compris.
    private(set) var lines: [String]

    static let maxLength = 80
    /// L'en-tête qu'Ana écrit quand elle crée le fichier.
    static let header = "# Une personne par ligne. Vide : l'assistant n'écrit à personne."

    enum AddOutcome: Equatable { case added, empty, comment, tooLong, multiline, duplicate, noLetters }

    init(text: String) {
        var parts = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if parts.last == "" { parts.removeLast() }   // le retour à la ligne final n'est pas une ligne
        lines = parts
    }

    /// Une ligne compte comme un nom si elle n'est ni vide ni un commentaire (même règle qu'Ana).
    private static func isEntry(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !trimmed.hasPrefix("#")
    }

    /// Ce qu'Ana compare, lettre pour lettre comme son `cle_contact`, dans le même ordre : sans majuscules ;
    /// « œ » → « oe » et « æ » → « ae » ; sans accents ni cédille ; apostrophes ôtées ; tout autre signe changé en
    /// espace ; espaces en trop retirés.
    /// « Gregoire Dupont » = « GRÉGOIRE  DUPONT » ; « Marie-Ève O'Neil » = « Marie Eve ONeil » ; « Cœur » = « Coeur ».
    static func key(_ name: String) -> String {
        let folded = name.lowercased().folding(options: .caseInsensitive, locale: nil)
            .replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "æ", with: "ae")
            .decomposedStringWithCompatibilityMapping.lowercased()
        var kept = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars {
            if scalar.properties.canonicalCombiningClass != .notReordered { continue }   // accent, cédille, tréma
            if "'’`´ʼ".unicodeScalars.contains(scalar) { continue }
            let plain = (97...122).contains(scalar.value) || (48...57).contains(scalar.value)   // a-z, 0-9
            kept.append(plain ? scalar : " ")
        }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// Les noms, dans l'ordre du fichier.
    var names: [String] {
        lines.filter(Self.isEntry).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func contains(_ name: String) -> Bool {
        let wanted = Self.key(name)
        return names.contains { Self.key($0) == wanted }
    }

    /// Un nom de la liste apparaît-il, en mots entiers, dans ce texte ? (D33 : une proposition d'Ana ne garde aucun nom.)
    func mentioned(in text: String) -> Bool {
        let haystack = " " + Self.key(text) + " "
        return names.contains { name in
            let wanted = Self.key(name)
            return !wanted.isEmpty && haystack.contains(" " + wanted + " ")
        }
    }

    /// Un nom peut-il être écrit dans la liste ? (`.added` : oui ; ne regarde pas s'il y est déjà.)
    static func validate(_ raw: String) -> AddOutcome {
        guard !raw.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) else { return .multiline }
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return .empty }
        guard !name.hasPrefix("#") else { return .comment }
        guard name.count <= Self.maxLength else { return .tooLong }
        guard !key(name).isEmpty else { return .noLetters }   // Ana ne pourrait jamais le reconnaître
        return .added
    }

    /// Ajoute un nom en fin de liste, s'il est acceptable. Ne touche à aucune autre ligne.
    mutating func add(_ raw: String) -> AddOutcome {
        let outcome = Self.validate(raw)
        guard outcome == .added else { return outcome }
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !contains(name) else { return .duplicate }
        lines.append(name)
        return .added
    }

    /// Retire toutes les lignes dont le nom (comparé comme Ana) est dans cet ensemble. Les commentaires restent.
    mutating func removeAll(keys: Set<String>) {
        lines.removeAll { Self.isEntry($0) && keys.contains(Self.key($0)) }
    }

    /// Retire ce nom (toutes ses lignes, s'il était écrit deux fois). Les commentaires restent.
    @discardableResult
    mutating func remove(_ name: String) -> Bool {
        let wanted = Self.key(name)
        let before = lines.count
        lines.removeAll { Self.isEntry($0) && Self.key($0) == wanted }
        return lines.count != before
    }

    /// Le texte du fichier : chaque ligne, puis un retour à la ligne.
    var text: String { lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n" }
}

/// Lit et écrit le fichier de la liste. N'est utilisé que par la fenêtre.
struct AllowedContactsStore {
    enum Failure: Error, Equatable { case notInstalled, unreadable, writeFailed, verificationFailed }

    let url: URL

    /// Le fichier d'Ana, dans son dossier de réglages (lisible par Alex seul).
    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/echo-vocal/contacts-autorises.txt")
    }

    init(url: URL = AllowedContactsStore.defaultURL) { self.url = url }

    /// Vrai si le dossier de réglages d'Ana existe : sans lui, la liste n'a pas de sens et rien n'est créé.
    var available: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    func load() throws -> AllowedContacts {
        guard available else { throw Failure.notInstalled }
        guard FileManager.default.fileExists(atPath: url.path) else { return AllowedContacts(text: AllowedContacts.header + "\n") }
        guard let data = FileManager.default.contents(atPath: url.path), let text = String(data: data, encoding: .utf8) else {
            throw Failure.unreadable
        }
        return AllowedContacts(text: text)
    }

    /// Écrit le fichier entier d'un coup : un fichier à côté, en 0600, qui remplace l'ancien ; puis relit et compare.
    func save(_ contacts: AllowedContacts) throws {
        guard available else { throw Failure.notInstalled }
        try Self.writePrivately(Data(contacts.text.utf8), to: url)
    }

    /// L'écriture sûre, commune à la liste et aux fiches.
    static func writePrivately(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard FileManager.default.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw Failure.writeFailed
        }
        guard chmod(temporary.path, 0o600) == 0, rename(temporary.path, url.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw Failure.writeFailed
        }
        let rights = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
        guard FileManager.default.contents(atPath: url.path) == data, rights == 0o600 else { throw Failure.verificationFailed }
    }

    /// Les fiches (coordonnées) rangées à côté de la liste, dans le même dossier.
    var details: ContactDetailsStore {
        ContactDetailsStore(url: url.deletingLastPathComponent().appendingPathComponent(ContactDetailsStore.fileName), list: self)
    }
}

// MARK: - La fiche d'un contact

/// Comment joindre un contact autorisé, app par app (demande d'Alex, 03/12/2026 : « son prénom, son adresse mail,
/// son numéro de téléphone, son nom de famille… Telegram, Instagram »). Le nom est celui de la liste : c'est lui
/// qu'Ana compare. Tout le reste est facultatif. Les fiches ne donnent aucun droit : seule la liste des noms compte.
struct ContactCard: Codable, Equatable {
    var nom: String
    var prenom = ""
    var famille = ""
    var mail = ""
    var telephone = ""
    var whatsapp = ""
    var telegram = ""
    var instagram = ""

    init(nom: String, prenom: String = "", famille: String = "", mail: String = "", telephone: String = "",
         whatsapp: String = "", telegram: String = "", instagram: String = "") {
        self.nom = nom; self.prenom = prenom; self.famille = famille; self.mail = mail
        self.telephone = telephone; self.whatsapp = whatsapp; self.telegram = telegram; self.instagram = instagram
    }

    /// Un champ absent du fichier vaut « vide » : le fichier peut avoir été retouché à la main.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        nom = try values.decode(String.self, forKey: .nom)
        prenom = try values.decodeIfPresent(String.self, forKey: .prenom) ?? ""
        famille = try values.decodeIfPresent(String.self, forKey: .famille) ?? ""
        mail = try values.decodeIfPresent(String.self, forKey: .mail) ?? ""
        telephone = try values.decodeIfPresent(String.self, forKey: .telephone) ?? ""
        whatsapp = try values.decodeIfPresent(String.self, forKey: .whatsapp) ?? ""
        telegram = try values.decodeIfPresent(String.self, forKey: .telegram) ?? ""
        instagram = try values.decodeIfPresent(String.self, forKey: .instagram) ?? ""
    }

    enum Field: String, CaseIterable {
        case prenom, famille, mail, telephone, whatsapp, telegram, instagram

        var title: String {
            switch self {
            case .prenom: "Prénom"
            case .famille: "Nom de famille"
            case .mail: "Adresse mail"
            case .telephone: "Téléphone"
            case .whatsapp: "WhatsApp"
            case .telegram: "Telegram"
            case .instagram: "Instagram"
            }
        }

        var placeholder: String {
            switch self {
            case .prenom: "facultatif"
            case .famille: "facultatif"
            case .mail: "prenom@exemple.fr"
            case .telephone: "+33 6 12 34 56 78"
            case .whatsapp: "le nom de la discussion dans WhatsApp"
            case .telegram: "le nom de la discussion, ou @identifiant"
            case .instagram: "@identifiant"
            }
        }
    }

    subscript(field: Field) -> String {
        get {
            switch field {
            case .prenom: prenom
            case .famille: famille
            case .mail: mail
            case .telephone: telephone
            case .whatsapp: whatsapp
            case .telegram: telegram
            case .instagram: instagram
            }
        }
        set {
            switch field {
            case .prenom: prenom = newValue
            case .famille: famille = newValue
            case .mail: mail = newValue
            case .telephone: telephone = newValue
            case .whatsapp: whatsapp = newValue
            case .telegram: telegram = newValue
            case .instagram: instagram = newValue
            }
        }
    }

    var isEmpty: Bool { Field.allCases.allSatisfy { self[$0].isEmpty } }

    /// Ce qui est renseigné, sur une ligne.
    var summary: String {
        var parts: [String] = []
        let person = [prenom, famille].filter { !$0.isEmpty }.joined(separator: " ")
        if !person.isEmpty { parts.append(person) }
        if !mail.isEmpty { parts.append(mail) }
        if !telephone.isEmpty { parts.append(telephone) }
        for field in [Field.whatsapp, .telegram, .instagram] where !self[field].isEmpty { parts.append("\(field.title) : \(self[field])") }
        return parts.joined(separator: " · ")
    }

    /// Nettoie les bords et vérifie chaque champ. Rend la phrase à montrer si quelque chose ne va pas.
    mutating func normalize() -> String? {
        nom = nom.trimmingCharacters(in: .whitespaces)
        for field in Field.allCases {
            let value = self[field]
            guard !value.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) else {
                return "« \(field.title) » : une seule ligne, sans retour à la ligne."
            }
            self[field] = value.trimmingCharacters(in: .whitespaces)
            guard self[field].count <= AllowedContacts.maxLength else { return "« \(field.title) » est trop long (\(AllowedContacts.maxLength) caractères au plus)." }
        }
        if !mail.isEmpty {
            let parts = mail.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."), !parts[1].hasSuffix("."), !mail.contains(" ") else {
                return "L'adresse mail ne ressemble pas à une adresse (il faut quelque chose comme prenom@exemple.fr)."
            }
        }
        if !telephone.isEmpty {
            let allowed = CharacterSet(charactersIn: "+0123456789 ().-")
            guard telephone.unicodeScalars.allSatisfy(allowed.contains), telephone.filter(\.isNumber).count >= 6 else {
                return "Le téléphone ne doit contenir que des chiffres, des espaces et un + au début."
            }
        }
        return nil
    }
}

/// Lit et écrit les fiches. Même règles que la liste : à la main dans la fenêtre seulement, écriture d'un coup,
/// lisible par Alex seul. Une fiche dont le nom n'est pas dans la liste est ignorée, puis retirée à l'écriture suivante.
/// Une fiche sans coordonnées est gardée aussi : c'est elle qui dit quelles lignes de la liste vont ensemble.
struct ContactDetailsStore {
    static let fileName = "contacts-coordonnees.json"
    let url: URL
    let list: AllowedContactsStore

    private struct File: Codable {
        var version = 1
        var contacts: [ContactCard]
    }

    /// Les fiches des noms de la liste. Fichier absent ou illisible : aucune fiche (cela ne retire aucun droit).
    func load() -> [ContactCard] {
        guard let allowed = try? list.load(), let data = FileManager.default.contents(atPath: url.path),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.contacts.filter { allowed.contains($0.nom) }
    }

    func card(for name: String) -> ContactCard? {
        let wanted = AllowedContacts.key(name)
        return load().first { AllowedContacts.key($0.nom) == wanted }
    }

    /// Remplace toutes les fiches. Seules celles des noms de la liste sont gardées.
    func save(_ cards: [ContactCard]) throws {
        guard list.available else { throw AllowedContactsStore.Failure.notInstalled }
        let allowed = try list.load()
        var seen = Set<String>()
        let kept = cards.filter { allowed.contains($0.nom) && seen.insert(AllowedContacts.key($0.nom)).inserted }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard var data = try? encoder.encode(File(contacts: kept)) else { throw AllowedContactsStore.Failure.writeFailed }
        data.append(Data("\n".utf8))
        try AllowedContactsStore.writePrivately(data, to: url)
    }
}

// MARK: - Toutes les façons de dire un contact

/// Ana compare le nom qu'elle entend à une ligne entière de la liste. Alex a dit le nom WhatsApp d'une personne
/// alors que sa fiche portait un autre nom : refusé (constat du 03/12/2026 à 12 h 03). Chaque fiche
/// écrit donc dans la liste toutes les façons naturelles de dire la personne. La liste reste le seul fichier
/// qui donne un droit ; les fiches servent seulement à savoir quelles lignes vont ensemble.
enum ContactDirectory {
    /// Une personne de la liste : sa fiche si elle en a une, ce qu'Ana reconnaît déjà, et ce qui manque encore.
    struct Person: Equatable {
        let name: String
        let card: ContactCard?
        /// Les autres façons de la dire déjà écrites dans la liste.
        let recognized: [String]
        /// Celles que la fiche donnerait mais qui ne sont pas dans la liste (fiche d'avant la 0.9.1) :
        /// elles n'y entrent que quand Alex enregistre cette fiche.
        let missing: [String]
    }

    enum SaveOutcome: Equatable { case saved, gone, taken, invalid(AllowedContacts.AddOutcome) }

    /// Une façon de dire quelqu'un se prononce : ni « @identifiant », ni numéro.
    private static func speakable(_ value: String) -> Bool {
        !value.hasPrefix("@") && !value.hasPrefix("+") && value.contains(where: \.isLetter) && AllowedContacts.validate(value) == .added
    }

    /// Ce qu'une fiche propose, seule : son nom (toujours), « prénom nom de famille », son nom WhatsApp ou Telegram, son prénom.
    private static func candidates(_ card: ContactCard) -> [String] {
        var others: [String] = []
        if !card.prenom.isEmpty, !card.famille.isEmpty { others.append(card.prenom + " " + card.famille) }
        others.append(contentsOf: [card.whatsapp, card.telegram].filter { !$0.isEmpty })
        if !card.prenom.isEmpty { others.append(card.prenom) }
        return [card.nom] + others.filter(speakable)
    }

    /// Les façons de dire cette fiche parmi toutes les fiches : son nom d'abord, sans doublon (comparé comme Ana :
    /// « Grégoire » et « Gregoire » ne font qu'un), et jamais une façon qu'une autre fiche propose aussi
    /// (un prénom porté par deux contacts ne désigne personne).
    static func spokenForms(of card: ContactCard, among cards: [ContactCard]) -> [String] {
        let mine = AllowedContacts.key(card.nom)
        var elsewhere = Set<String>()
        for other in cards where AllowedContacts.key(other.nom) != mine {
            for form in candidates(other) { elsewhere.insert(AllowedContacts.key(form)) }
        }
        var seen = Set<String>()
        return candidates(card).filter { form in
            let key = AllowedContacts.key(form)
            return (key == mine || !elsewhere.contains(key)) && seen.insert(key).inserted
        }
    }

    /// Remet la liste en accord avec les fiches après un geste d'Alex. Les lignes que plus aucune fiche ne
    /// donne sont retirées. Sont écrites : toutes les façons de la fiche qu'il vient d'enregistrer (`name`), et
    /// pour les autres fiches seulement ce qui vient de changer (un prénom redevenu unique). Une ancienne fiche
    /// n'est donc jamais complétée dans son dos.
    static func synchronize(list: inout AllowedContacts, before: [ContactCard], after: [ContactCard], touching name: String?) {
        let old = Set(before.flatMap { spokenForms(of: $0, among: before) }.map(AllowedContacts.key))
        let touched = name.map(AllowedContacts.key)
        var kept = Set<String>()
        var wanted: [String] = []
        for card in after {
            let whole = AllowedContacts.key(card.nom) == touched
            for form in spokenForms(of: card, among: after) {
                let key = AllowedContacts.key(form)
                kept.insert(key)
                if whole || !old.contains(key) { wanted.append(form) }
            }
        }
        list.removeAll(keys: old.subtracting(kept))
        for form in wanted { _ = list.add(form) }
    }

    /// Enregistre une fiche : nouvelle (`original` absent), ou à la place de celle qui s'appelait `original`.
    /// Rien n'est changé si le nom est refusé, déjà pris par quelqu'un d'autre, ou si le contact a quitté la liste.
    static func save(_ card: ContactCard, replacing original: String?, list: inout AllowedContacts, cards: inout [ContactCard]) -> SaveOutcome {
        let check = AllowedContacts.validate(card.nom)
        guard check == .added else { return .invalid(check) }
        if let original, !list.contains(original) { return .gone }
        let newKey = AllowedContacts.key(card.nom)
        let oldKey = original.map(AllowedContacts.key)
        let previous = cards.firstIndex { AllowedContacts.key($0.nom) == oldKey }
        // ce nom désigne-t-il déjà quelqu'un d'autre ? (ses propres lignes ne comptent pas)
        var own = Set((previous.map { spokenForms(of: cards[$0], among: cards) } ?? []).map(AllowedContacts.key))
        if let oldKey { own.insert(oldKey) }
        if list.contains(card.nom), !own.contains(newKey) { return .taken }
        let before = cards
        if let previous { cards[previous] = card } else { cards.append(card) }
        // un nom écrit seul, sans fiche, qui change : son ancienne ligne part
        if previous == nil, let original, oldKey != newKey { list.remove(original) }
        synchronize(list: &list, before: before, after: cards, touching: card.nom)
        return .saved
    }

    /// Retire une personne : sa ligne, sa fiche, et toutes les façons de la dire que sa fiche avait écrites.
    @discardableResult
    static func remove(_ name: String, list: inout AllowedContacts, cards: inout [ContactCard]) -> Bool {
        guard list.contains(name) else { return false }
        let key = AllowedContacts.key(name)
        let before = cards
        cards.removeAll { AllowedContacts.key($0.nom) == key }
        list.remove(name)
        synchronize(list: &list, before: before, after: cards, touching: nil)
        return true
    }

    /// Les personnes à montrer, dans l'ordre de la liste : chaque fiche une fois, puis les noms écrits seuls.
    /// Une ligne qui n'est qu'une autre façon de dire une fiche n'est pas une personne de plus.
    static func persons(list: AllowedContacts, cards: [ContactCard]) -> [Person] {
        var owned = Set<String>()
        for card in cards { for form in spokenForms(of: card, among: cards) { owned.insert(AllowedContacts.key(form)) } }
        var persons: [Person] = []
        var shown = Set<String>()
        for name in list.names {
            let key = AllowedContacts.key(name)
            if let card = cards.first(where: { AllowedContacts.key($0.nom) == key }) {
                guard shown.insert(key).inserted else { continue }
                let forms = spokenForms(of: card, among: cards)
                persons.append(Person(name: card.nom, card: card,
                                      recognized: forms.dropFirst().filter(list.contains),
                                      missing: forms.filter { !list.contains($0) }))
            } else if !owned.contains(key) {
                persons.append(Person(name: name, card: nil, recognized: [], missing: []))
            }
        }
        return persons
    }
}

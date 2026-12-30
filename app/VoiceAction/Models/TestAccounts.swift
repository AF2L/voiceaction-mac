//
//  TestAccounts.swift
//  VoiceAction
//
//  Les comptes d'essai du banc d'apprentissage (décision D32 d'Alex, 04/12/2026) : un contact WhatsApp d'essai et
//  une adresse mail d'essai. Pendant le banc, et seulement pendant lui, un envoi vers EUX part sans « oui » ; tout autre
//  destinataire suit la règle de la voix (D31).
//
//  Règles, les mêmes que pour la liste des contacts :
//  1. ils ne se règlent qu'à la main, au clavier, dans la fenêtre : jamais à la voix, par la porte ou une mission ;
//  2. le fichier est écrit d'un coup, lisible par Alex seul (droits 0600) ;
//  3. aucun mot de passe ici : Alex crée et connecte lui-même le compte mail dans son navigateur.
//

import Foundation

struct TestAccounts: Codable, Equatable {
    /// Le nom de la discussion tel que WhatsApp l'affiche (bouton « Démarrer l'appel vocal avec <nom> »).
    var whatsappName = ""
    /// Le numéro, pour ouvrir la discussion d'essai (lien whatsapp://send?phone=…).
    var whatsappPhone = ""
    /// L'adresse mail d'essai, créée et connectée par Alex lui-même.
    var mailAddress = ""
    /// Le navigateur où ce compte d'essai est connecté.
    var mailBrowser = SupportedApplication.safari.rawValue

    static let browsers: [SupportedApplication] = [.safari, .firefox, .chrome]

    var browser: SupportedApplication { SupportedApplication(rawValue: mailBrowser).flatMap { Self.browsers.contains($0) ? $0 : nil } ?? .safari }
    var hasWhatsApp: Bool { !whatsappName.isEmpty && !digits.isEmpty }
    var hasMail: Bool { !mailAddress.isEmpty }
    /// Les chiffres du numéro, sans « + » ni espaces.
    var digits: String { whatsappPhone.filter(\.isNumber) }

    /// Nettoie les bords et vérifie chaque champ. Rend la phrase à montrer si quelque chose ne va pas.
    mutating func normalize() -> String? {
        for (title, value) in [("Nom WhatsApp", whatsappName), ("Numéro WhatsApp", whatsappPhone), ("Adresse mail", mailAddress)] {
            guard !value.unicodeScalars.contains(where: { CharacterSet.newlines.contains($0) || CharacterSet.controlCharacters.contains($0) }) else {
                return "« \(title) » : une seule ligne."
            }
            guard value.count <= AllowedContacts.maxLength else { return "« \(title) » est trop long." }
        }
        whatsappName = whatsappName.trimmingCharacters(in: .whitespaces)
        whatsappPhone = whatsappPhone.trimmingCharacters(in: .whitespaces)
        mailAddress = mailAddress.trimmingCharacters(in: .whitespaces).lowercased()
        if whatsappName.isEmpty != whatsappPhone.isEmpty { return "Pour WhatsApp, il faut le nom ET le numéro du contact d'essai (ou aucun des deux)." }
        if !whatsappPhone.isEmpty {
            let allowed = CharacterSet(charactersIn: "+0123456789 ().-")
            guard whatsappPhone.unicodeScalars.allSatisfy(allowed.contains), digits.count >= 6 else {
                return "Le numéro ne doit contenir que des chiffres, des espaces et un + au début."
            }
        }
        if !mailAddress.isEmpty, Self.addresses(in: mailAddress) != [mailAddress] {
            return "L'adresse mail ne ressemble pas à une adresse (il faut quelque chose comme essai@example.net)."
        }
        guard Self.browsers.map(\.rawValue).contains(mailBrowser) else { return "Choisis Safari, Firefox ou Chrome." }
        return nil
    }

    /// Les adresses mail écrites dans un texte, en minuscules.
    static func addresses(in text: String) -> [String] {
        let pattern = #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]).lowercased() }
        }
    }

    /// Ce destinataire est-il exactement un compte d'essai ? Refus au moindre doute.
    /// WhatsApp : le nom de la discussion, comparé comme Ana. Mail : seulement dans le navigateur choisi, et CHAQUE
    /// destinataire lu (À, Cc, Cci, séparés par « , » ou « ; ») doit être l'adresse d'essai, seule ou précédée d'un nom
    /// (« Essai <essai@example.net> ») ; un destinataire sans adresse lisible (« Maman ») fait tout refuser.
    func isTestRecipient(_ recipient: String, app: String) -> Bool {
        if app == SupportedApplication.whatsapp.name {
            return hasWhatsApp && AllowedContacts.key(recipient) == AllowedContacts.key(whatsappName) && !AllowedContacts.key(recipient).isEmpty
        }
        guard hasMail, app == browser.name else { return false }
        let tokens = recipient.split(whereSeparator: { ",;\n\r".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return false }
        return tokens.allSatisfy { token in
            let found = Self.addresses(in: token)
            guard found == [mailAddress] else { return false }
            if token.lowercased() == mailAddress { return true }
            // « Nom <adresse> » : l'adresse entre chevrons, à la fin, et rien d'autre après
            return token.hasSuffix(">") && token.lowercased().hasSuffix("<" + mailAddress + ">") && !token.dropLast(mailAddress.count + 2).contains(where: { "<>@".contains($0) })
        }
    }
}

/// Lit et écrit les comptes d'essai. N'est utilisé que par la fenêtre (écriture) et par le banc (lecture).
struct TestAccountsStore {
    let url: URL

    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/VoiceAction/banc/comptes-essai.json")
    }

    init(url: URL = TestAccountsStore.defaultURL) { self.url = url }

    /// Absent ou illisible : aucun compte d'essai (le banc ne fait alors aucun envoi).
    func load() -> TestAccounts {
        guard let data = FileManager.default.contents(atPath: url.path),
              let accounts = try? JSONDecoder().decode(TestAccounts.self, from: data) else { return TestAccounts() }
        return accounts
    }

    func save(_ accounts: TestAccounts) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(accounts)
        data.append(Data("\n".utf8))
        try AllowedContactsStore.writePrivately(data, to: url)
    }
}

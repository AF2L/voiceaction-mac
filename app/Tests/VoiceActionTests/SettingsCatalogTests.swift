import AppKit
import AVFoundation
import CryptoKit
import ServiceManagement
import WebKit
import Foundation
import Testing
@testable import VoiceAction

/// Fenêtre de réglages unique (02/12/2026) : ce qu'elle annonce doit être vrai dans le moteur.
/// Une liste de contacts dans un dossier d'essai : les tests ne lisent ni n'écrivent jamais la vraie liste.
private func temporaryContacts() -> AllowedContactsStore {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-tests-contacts-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return AllowedContactsStore(url: folder.appendingPathComponent("contacts-autorises.txt"))
}

@Suite("Réglages : rubriques, refus affichés, porte pour les IA")
struct SettingsCatalogTests {
    @Test("Les rubriques de la fenêtre unique, dans l'ordre")
    func sections() {
        #expect(SettingsSection.allCases.map(\.title) == [
            "Accueil", "Consignes", "Personnage", "Voix et micro", "Cerveau", "Mémoire", "Bras", "Apprentissage", "Envois", "Modules", "Journal", "Avancé",
        ])
        #expect(Set(SettingsSection.allCases.map(\.symbol)).count == SettingsSection.allCases.count)
        for section in SettingsSection.allCases {
            #expect(NSImage(systemSymbolName: section.symbol, accessibilityDescription: nil) != nil, "symbole absent : \(section.symbol)")
        }
    }

    @Test("Chaque exemple affiché « Refusé » est vraiment refusé par les bras")
    func refusedExamplesAreRefused() {
        #expect(ProtectedActionCatalog.families.count >= 5)
        for family in ProtectedActionCatalog.families {
            #expect(!family.examples.isEmpty)
            for example in family.examples {
                #expect(ApplicationTargetResolver.protected(example), "affiché refusé mais accepté : \(example)")
            }
        }
    }

    @Test("Les cinq refus de la direction produit sont tous affichés")
    func promisedRefusalsAreListed() {
        let shown = ProtectedActionCatalog.families.flatMap(\.examples)
        for word in ["Envoyer", "Supprimer", "Payer", "Appeler", "Partager"] {
            #expect(shown.contains(word), "refus non affiché : \(word)")
        }
    }

    @Test("Un libellé sans risque n'est pas refusé (le test des refus peut échouer)")
    func harmlessLabelIsNotRefused() {
        #expect(!ApplicationTargetResolver.protected("Brouillons"))
        #expect(!ApplicationTargetResolver.protected("Ouvrir"))
    }

    @Test("La porte pour les IA est rangée dans l'app")
    func gatewayScriptIsBundled() throws {
        let url = try #require(AssistantGateway.scriptURL(bundle: Bundle(for: AppDelegate.self)))
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("voiceaction_scene"))
        #expect(text.contains("voiceaction_act"))
    }

    /// Correction d'Alex (02/12/2026) : Yukkai était affiché « Bientôt » alors qu'il marche depuis novembre.
    @MainActor @Test("« Bientôt » : seules lignes vraiment nouvelles, jamais ce qui marche déjà")
    func onlyNewRowsSaySoon() {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        _ = controller.view
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        func rows(tagged tag: String) -> [String] {
            all(NSTextField.self, controller.view).filter { $0.stringValue == tag }.compactMap { label in
                guard let line = label.superview as? NSStackView, let texts = line.arrangedSubviews.first as? NSStackView,
                      let name = texts.arrangedSubviews.first as? NSTextField else { return nil }
                return name.stringValue
            }
        }
        var soon: [String] = []
        var withAna: [String] = []
        for section in SettingsSection.allCases {
            controller.show(section)
            soon += rows(tagged: "Bientôt")
            withAna += rows(tagged: "Avec Ana")
        }
        #expect(Set(soon) == NotYetBuilt.rows, "lignes « Bientôt » : \(soon.sorted())")
        #expect(soon.count == NotYetBuilt.rows.count)
        #expect(!soon.contains("Yukkai"))
        for name in ["Cerveau local", "Carnet d'Ana", "Téléphone", "Travaux confiés à Claude Code", "Mot de réveil « Ana »", "Visage"] {
            #expect(withAna.contains(name), "devrait être « Avec Ana » : \(name)")
        }
        // 07/12 (D38) : la voix d'Ana se règle maintenant DANS l'app (catalogue de voix) : ni « Avec Ana » ni « Bientôt »
        #expect(!withAna.contains("Voix d'Ana") && !soon.contains("Voix d'Ana"))
    }

    @Test("Yukkai : « Activé » dès qu'il est installé, avec ce qu'il sait faire")
    func yukkaiState() {
        #expect(YukkaiModule.label(installed: true) == "Activé")
        #expect(YukkaiModule.label(installed: false) == "Absent de ce Mac")
        #expect(YukkaiModule.hint(installed: true, running: true).contains("Yukkai est ouvert"))
        #expect(YukkaiModule.hint(installed: true, running: false).contains("Ana l'ouvre seule"))
        #expect(YukkaiModule.hint(installed: true, running: false).contains("Les bras agissent dans sa fenêtre"))
        #expect(SupportedApplication.allCases.contains(.yukkai))
    }

    // MARK: Ana démarrée et arrêtée depuis l'app, exactement comme par le Bouton Ana

    @Test("« Ana tourne » se lit comme le Bouton Ana : un Python qui lance chef/lia.py, sans --fichier")
    func anaProcessRule() {
        #expect(AnaCompanion.isAna(commandLine: "/Users/x/.local/share/echo-vocal/voix-pocket/bin/python -I chef/lia.py"))
        #expect(AnaCompanion.isAna(commandLine: "Python -I /chemin avec/chef/lia.py --contacts liste.txt"))
        // un essai (--fichier) n'est pas Ana ; une commande qui cite seulement le fichier non plus
        #expect(!AnaCompanion.isAna(commandLine: "/x/bin/python -I chef/lia.py --fichier essai.wav"))
        #expect(!AnaCompanion.isAna(commandLine: "grep chef/lia.py"))
        #expect(!AnaCompanion.isAna(commandLine: "/bin/zsh -c pgrep -f chef/lia.py"))
        #expect(!AnaCompanion.isAna(commandLine: "/x/bin/python -I chef/portes.py"))
    }

    @Test("Les fichiers d'Ana sont cherchés sur le Bureau, puis dans le dossier d'Ana, puis dans l'ancien Bouton")
    func anaScriptLookup() {
        let desktop = URL(fileURLWithPath: "/Users/x/Desktop", isDirectory: true)
        let commands = URL(fileURLWithPath: "/Users/x/.local/share/echo-vocal/commandes", isDirectory: true)
        let button = URL(fileURLWithPath: "/Users/x/Applications/Bouton Ana.app")
        let onDesktop = "/Users/x/Desktop/Lancer Ana.command"
        let inCommands = "/Users/x/.local/share/echo-vocal/commandes/Lancer Ana.command"
        let inButton = "/Users/x/Applications/Bouton Ana.app/Contents/Resources/Lancer Ana.command"
        func find(_ present: Set<String>, commands: URL? = commands, button: URL? = button) -> String? {
            AnaCompanion.script("Lancer Ana", desktop: desktop, commands: commands, buttonApp: button) { present.contains($0) }?.path
        }
        #expect(find([onDesktop, inCommands, inButton]) == onDesktop)
        #expect(find([inCommands, inButton]) == inCommands)
        #expect(find([inButton]) == inButton)
        // l'ancien Bouton retiré : le dossier d'Ana suffit
        #expect(find([inCommands], button: nil) == inCommands)
        #expect(find([]) == nil)
        #expect(find([inButton], button: nil) == nil)
    }

    @Test("L'état d'Ana et le texte du bouton : arrêtée, démarre (25 s), en marche, pas installée")
    func anaStates() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(AnaCompanion.state(scriptsFound: true, running: false, startingUntil: .distantPast, now: now) == .stopped)
        #expect(AnaCompanion.state(scriptsFound: true, running: false, startingUntil: now.addingTimeInterval(10), now: now) == .starting)
        #expect(AnaCompanion.state(scriptsFound: true, running: false, startingUntil: now.addingTimeInterval(-1), now: now) == .stopped)
        #expect(AnaCompanion.state(scriptsFound: true, running: true, startingUntil: now.addingTimeInterval(10), now: now) == .running)
        #expect(AnaCompanion.state(scriptsFound: false, running: false, startingUntil: .distantPast, now: now) == .notInstalled)
        // lancée autrement (par le Bouton) alors que ses fichiers manquent ici : elle est quand même « en marche »
        #expect(AnaCompanion.state(scriptsFound: false, running: true, startingUntil: .distantPast, now: now) == .running)
        #expect(AnaCompanion.buttonTitle(.stopped) == "Démarrer Ana")
        #expect(AnaCompanion.buttonTitle(.running) == "Arrêter Ana")
        #expect(AnaCompanion.buttonTitle(.starting) == "Ana démarre…")
        #expect(AnaCompanion.buttonTitle(.notInstalled) == nil)
        #expect(AnaCompanion.startGrace == 25)
    }

    @MainActor @Test("L'Accueil porte le bouton d'Ana et celui du personnage")
    func homeCarriesAnaButton() {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        _ = controller.view
        controller.show(.home)
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        let buttons = all(NSButton.self, controller.view)
        let main = buttons.first { $0.identifier?.rawValue == "ana" }
        #expect(main != nil)
        #expect(["Démarrer Ana", "Arrêter Ana", "Ana démarre…"].contains(main?.title ?? ""))
        #expect(buttons.contains { $0.identifier?.rawValue == "personnage" })
    }

    // MARK: Contacts autorisés : une liste réglable, à la main seulement

    @Test("La liste des contacts se lit comme Ana la lit : un nom par ligne, # et lignes vides ignorés")
    func contactsParsing() {
        let list = AllowedContacts(text: "# Une personne par ligne.\n\n  Marie Curie  \n#Paul\nJean Valjean\n")
        #expect(list.names == ["Marie Curie", "Jean Valjean"])
        #expect(list.contains("marie curie") && list.contains("  JEAN VALJEAN "))
        #expect(!list.contains("Paul") && !list.contains("Marie"))
        // le fichier ressort tel qu'il est entré : commentaires et lignes vides gardés
        #expect(list.text == "# Une personne par ligne.\n\n  Marie Curie  \n#Paul\nJean Valjean\n")
        #expect(AllowedContacts(text: "").names.isEmpty && AllowedContacts(text: "").text == "")
    }

    @Test("Un nom se compare comme chez Ana (cle_contact) : accents, majuscules, apostrophes, tirets et espaces en trop ne comptent pas ; rien de plus large")
    func contactsKeyLikeAna() {
        // valeurs calculées avec la fonction d'Ana elle-même (chef/outils.py, cle_contact, version du 03/12/2026 à 22 h 42)
        let expected: [(String, String)] = [
            ("Gregoire Dupont", "gregoire dupont"), ("GRÉGOIRE  DUPONT", "gregoire dupont"), ("  grégoire dupont ", "gregoire dupont"),
            ("Marie-Ève O'Neil", "marie eve oneil"), ("Marie Eve ONeil", "marie eve oneil"), ("Marie-Ève O’Neil", "marie eve oneil"),
            ("Grégoire", "gregoire"), ("Grégoire Dupond", "gregoire dupond"), ("Gré goire Dupont", "gre goire dupont"),
            ("Zoé", "zoe"), ("Jean V.", "jean v"), ("Marie C.", "marie c"), ("Cœur de Lion", "coeur de lion"), ("CŒUR DE LION", "coeur de lion"), ("Coeur de Lion", "coeur de lion"), ("C ur de Lion", "c ur de lion"),
            ("Lætitia", "laetitia"), ("LÆTITIA", "laetitia"), ("Laetitia", "laetitia"), ("Letitia", "letitia"), ("Straße 12", "strasse 12"),
            ("李明", ""), ("!!!", ""), ("@gmartin", "gmartin"), ("Maman Chérie", "maman cherie"), ("ﬁnale Ⅷ", "finale viii"),
            ("Élodie\u{a0}Martin", "elodie martin"), ("Paül", "paul"),
        ]
        for (name, key) in expected { #expect(AllowedContacts.key(name) == key, "« \(name) » donne « \(AllowedContacts.key(name)) », Ana donne « \(key) »") }
        let list = AllowedContacts(text: "Gregoire Dupont\nMarie-Ève O'Neil\n")
        #expect(list.contains("GRÉGOIRE  DUPONT") && list.contains("grégoire dupont") && list.contains("Marie Eve ONeil"))
        // les mots restent entiers et dans leur ordre : ni prénom seul, ni nom seul, ni à peu près
        for other in ["Grégoire", "Dupont", "Grégoire Dupond", "Gré goire Dupont", "Dupont Grégoire", "Grégoire Dupont junior"] {
            #expect(!list.contains(other), "reconnu à tort : \(other)")
        }
        // un nom sans lettre ni chiffre qu'Ana sache lire ne peut pas entrer dans la liste
        #expect(AllowedContacts.validate("李明") == .noLetters && AllowedContacts.validate("!!!") == .noLetters && AllowedContacts.validate("Zoé") == .added)
    }

    @Test("Ajouter un nom : refusé s'il est vide, déjà là, un commentaire, trop long ou sur plusieurs lignes")
    func contactsAdding() {
        var list = AllowedContacts(text: "# en-tête\nMarie Curie\n")
        do { let outcome = list.add("  Jean Valjean "); #expect(outcome == .added) }
        #expect(list.names == ["Marie Curie", "Jean Valjean"])
        do { let outcome = list.add("MARIE CURIE"); #expect(outcome == .duplicate) }
        do { let outcome = list.add("Jean-Valjean"); #expect(outcome == .duplicate) }   // même nom pour Ana
        do { let outcome = list.add("   "); #expect(outcome == .empty) }
        do { let outcome = list.add("# Paul"); #expect(outcome == .comment) }
        do { let outcome = list.add("Paul\nJacques"); #expect(outcome == .multiline) }
        do { let outcome = list.add(String(repeating: "a", count: AllowedContacts.maxLength + 1)); #expect(outcome == .tooLong) }
        #expect(list.names == ["Marie Curie", "Jean Valjean"])
        #expect(list.text == "# en-tête\nMarie Curie\nJean Valjean\n")
    }

    @Test("Retirer un nom garde les commentaires et les autres noms")
    func contactsRemoving() {
        var list = AllowedContacts(text: "# en-tête\nMarie Curie\n# note\nJean Valjean\nmarie curie\n")
        do { let removed = list.remove("MARIE CURIE"); #expect(removed) }
        #expect(list.text == "# en-tête\n# note\nJean Valjean\n")
        do { let removed = list.remove("Personne"); #expect(!removed) }
    }

    @Test("Le fichier est écrit d'un coup, reste lisible par son propriétaire seul, et rien n'est créé sans le dossier d'Ana")
    func contactsStore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AllowedContactsStore(url: folder.appendingPathComponent("contacts-autorises.txt"))
        // pas encore de fichier : l'en-tête d'Ana, aucun nom
        var list = try store.load()
        #expect(list.names.isEmpty && list.text == AllowedContacts.header + "\n")
        do { let outcome = list.add("Marie Curie"); #expect(outcome == .added) }
        try store.save(list)
        #expect(try String(contentsOf: store.url, encoding: .utf8) == AllowedContacts.header + "\nMarie Curie\n")
        #expect((try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["contacts-autorises.txt"], "un fichier de travail est resté")
        // un fichier trop ouvert redevient privé à l'écriture suivante
        chmod(store.url.path, 0o644)
        do { let outcome = list.add("Jean Valjean"); #expect(outcome == .added) }
        try store.save(list)
        #expect((try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try store.load().names == ["Marie Curie", "Jean Valjean"])
        // sans le dossier d'Ana : erreur, et rien n'est créé
        let absent = AllowedContactsStore(url: folder.appendingPathComponent("absent/contacts-autorises.txt"))
        #expect(throws: AllowedContactsStore.Failure.notInstalled) { try absent.load() }
        #expect(throws: AllowedContactsStore.Failure.notInstalled) { try absent.save(list) }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("absent").path))
    }

    @Test("Une fiche de contact : champs nettoyés, mail et téléphone vérifiés, résumé sur une ligne")
    func contactCard() {
        var card = ContactCard(nom: "  Marie Curie ", prenom: " Marie", famille: "Curie ", mail: " marie@exemple.fr ", telephone: "+33 6 12 34 56 78", whatsapp: "Marie C.")
        #expect(card.normalize() == nil)
        #expect(card.nom == "Marie Curie" && card.prenom == "Marie" && card.mail == "marie@exemple.fr")
        #expect(card.summary == "Marie Curie · marie@exemple.fr · +33 6 12 34 56 78 · WhatsApp : Marie C.")
        #expect(ContactCard(nom: "Paul").isEmpty && ContactCard(nom: "Paul").summary.isEmpty)
        for bad in ["pas une adresse", "a@b", "@exemple.fr", "a b@exemple.fr", "a@.fr"] {
            var wrong = ContactCard(nom: "Paul", mail: bad)
            #expect(wrong.normalize() != nil, "adresse acceptée à tort : \(bad)")
        }
        for bad in ["appelle-moi", "12", "06 12 34 56 78 poste 4"] {
            var wrong = ContactCard(nom: "Paul", telephone: bad)
            #expect(wrong.normalize() != nil, "téléphone accepté à tort : \(bad)")
        }
        var twoLines = ContactCard(nom: "Paul", telegram: "paul\nautre")
        #expect(twoLines.normalize() != nil)
        var long = ContactCard(nom: "Paul", instagram: String(repeating: "a", count: AllowedContacts.maxLength + 1))
        #expect(long.normalize() != nil)
    }

    @Test("Les fiches se rangent à côté de la liste, en privé ; une fiche hors de la liste n'est jamais gardée")
    func contactDetailsStore() throws {
        let store = temporaryContacts()
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        var list = try store.load()
        do { let outcome = list.add("Marie Curie"); #expect(outcome == .added) }
        try store.save(list)
        let details = store.details
        #expect(details.url.lastPathComponent == "contacts-coordonnees.json")
        #expect(details.url.deletingLastPathComponent() == store.url.deletingLastPathComponent())
        #expect(details.load().isEmpty)                       // pas encore de fichier
        try details.save([ContactCard(nom: "Marie Curie", mail: "marie@exemple.fr"),
                          ContactCard(nom: "Inconnu", mail: "x@exemple.fr"),      // pas dans la liste : jamais écrit
                          ContactCard(nom: "marie curie", telephone: "0612345678")]) // doublon du même nom : le premier gagne
        #expect(details.load() == [ContactCard(nom: "Marie Curie", mail: "marie@exemple.fr")])
        #expect(details.card(for: "MARIE CURIE")?.mail == "marie@exemple.fr")
        #expect((try FileManager.default.attributesOfItem(atPath: details.url.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let text = try String(contentsOf: details.url, encoding: .utf8)
        #expect(text.contains("\"version\" : 1") && !text.contains("Inconnu"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.url.deletingLastPathComponent().path).sorted() == ["contacts-autorises.txt", "contacts-coordonnees.json"])
        // le nom quitte la liste : sa fiche n'est plus rendue, puis disparaît du fichier
        do { let removed = list.remove("Marie Curie"); #expect(removed) }
        try store.save(list)
        #expect(details.load().isEmpty)
        try details.save(details.load())
        #expect(!(try String(contentsOf: details.url, encoding: .utf8)).contains("marie@exemple.fr"))
        // fichier abîmé ou champ manquant : pas de plantage
        try Data("pas du json".utf8).write(to: details.url)
        #expect(details.load().isEmpty)
        do { let outcome = list.add("Paul"); #expect(outcome == .added) }
        try store.save(list)
        try Data(#"{"version":1,"contacts":[{"nom":"Paul","mail":"paul@exemple.fr"}]}"#.utf8).write(to: details.url)
        #expect(details.load() == [ContactCard(nom: "Paul", mail: "paul@exemple.fr")])
    }

    // MARK: Toutes les façons de dire un contact (refus d'Ana du 03/12 à 12 h 03 ; les noms d'ici sont inventés)

    @Test("Un contact a plusieurs façons de le dire : son nom, prénom et nom de famille, son nom WhatsApp ou Telegram, son prénom s'il est seul à le porter")
    func contactSpokenForms() {
        let martin = ContactCard(nom: "Durand", prenom: "Grégoire", famille: "Durand", mail: "g@exemple.fr", telephone: "+33 6 12 34 56 78",
                                whatsapp: "Grégoire Martin", telegram: "@gmartin", instagram: "@gm")
        // jamais un identifiant, un numéro ou une adresse ; pas de doublon qui ne diffère que par les accents (Ana les ignore)
        #expect(ContactDirectory.spokenForms(of: martin, among: [martin]) == ["Durand", "Grégoire Durand", "Grégoire Martin", "Grégoire"])
        var twice = martin
        twice.telegram = "gregoire  MARTIN"
        #expect(ContactDirectory.spokenForms(of: twice, among: [twice]) == ["Durand", "Grégoire Durand", "Grégoire Martin", "Grégoire"])
        // un prénom porté par deux fiches ne désigne personne, accents mis à part
        let villon = ContactCard(nom: "Gregoire Villon", prenom: "Gregoire")
        #expect(ContactDirectory.spokenForms(of: martin, among: [martin, villon]) == ["Durand", "Grégoire Durand", "Grégoire Martin"])
        #expect(ContactDirectory.spokenForms(of: villon, among: [martin, villon]) == ["Gregoire Villon"])
        // Telegram : le nom d'une discussion se dit, pas un identifiant
        #expect(ContactDirectory.spokenForms(of: ContactCard(nom: "Maman", telegram: "Maman Chérie"), among: []) == ["Maman", "Maman Chérie"])
        #expect(ContactDirectory.spokenForms(of: ContactCard(nom: "Zoé", telephone: "+33 6 12 34 56 78", telegram: "@zoe"), among: []) == ["Zoé"])
        // comment on l'appelle est toujours gardé, même si cela ressemble à un identifiant
        #expect(ContactDirectory.spokenForms(of: ContactCard(nom: "@zoe", prenom: "Zoé"), among: []) == ["@zoe"])
    }

    @Test("Le refus du 03/12 : Ana a entendu « Grégoire Martin », le nom WhatsApp d'une fiche appelée autrement ; la fiche enregistrée, elle le reconnaît")
    func contactHeardByAnotherName() {
        var list = AllowedContacts(text: AllowedContacts.header + "\nDurand\n")
        var cards = [ContactCard(nom: "Durand", prenom: "Grégoire", famille: "Durand", whatsapp: "Grégoire Martin")]
        #expect(!list.contains("Grégoire Martin"))   // ce qu'Ana a refusé
        // la fiche d'avant n'est pas complétée dans le dos d'Alex : la fenêtre dit seulement ce qui manque
        let waiting = ContactDirectory.persons(list: list, cards: cards)
        #expect(waiting.count == 1 && waiting[0].recognized.isEmpty && waiting[0].missing == ["Grégoire Durand", "Grégoire Martin", "Grégoire"])
        #expect(SettingsWindowController.contactHint(waiting[0]).hasPrefix("Pas encore reconnu : Grégoire Durand, Grégoire Martin, Grégoire. Ouvre « Modifier » puis « Enregistrer »"))
        // il rouvre la fiche et l'enregistre : toutes ses façons d'être dit entrent dans la liste, ligne entière par ligne entière
        do { let outcome = ContactDirectory.save(cards[0], replacing: "Durand", list: &list, cards: &cards); #expect(outcome == .saved) }
        for heard in ["Grégoire Martin", "  grégoire martin ", "Gregoire Martin", "GREGOIRE  MARTIN", "Grégoire", "Durand", "Grégoire Durand"] { #expect(list.contains(heard), "non reconnu : \(heard)") }
        #expect(!list.contains("Martin") && !list.contains("Grégoire M") && !list.contains("@gmartin"))
        #expect(list.text == AllowedContacts.header + "\nDurand\nGrégoire Durand\nGrégoire Martin\nGrégoire\n")
        let known = ContactDirectory.persons(list: list, cards: cards)
        #expect(known.count == 1 && known[0].name == "Durand" && known[0].recognized == ["Grégoire Durand", "Grégoire Martin", "Grégoire"] && known[0].missing.isEmpty)
        #expect(SettingsWindowController.contactHint(known[0]).hasPrefix("Ana reconnaît aussi : Grégoire Durand, Grégoire Martin, Grégoire\n"))
        // il préfère l'appeler par son nom WhatsApp : l'ancien nom quitte la liste, le reste demeure, une seule personne
        var renamed = cards[0]
        renamed.nom = "Grégoire Martin"
        do { let outcome = ContactDirectory.save(renamed, replacing: "Durand", list: &list, cards: &cards); #expect(outcome == .saved) }
        #expect(!list.contains("Durand") && list.contains("Grégoire Martin") && list.contains("Grégoire Durand") && cards.map(\.nom) == ["Grégoire Martin"])
        #expect(ContactDirectory.persons(list: list, cards: cards).map(\.name) == ["Grégoire Martin"])
        // le retirer enlève tout ce que sa fiche avait écrit
        do { let removed = ContactDirectory.remove("Grégoire Martin", list: &list, cards: &cards); #expect(removed) }
        #expect(list.names.isEmpty && cards.isEmpty && list.text == AllowedContacts.header + "\n")
    }

    @Test("La liste suit les fiches sans surprise : un nom écrit seul reste, une autre fiche n'est pas complétée dans son dos, un prénom partagé ne désigne personne")
    func contactDirectoryRules() {
        var list = AllowedContacts(text: "# en-tête\nJean Valjean\nMarie Curie\n")
        // Marie a une fiche d'avant : ses autres noms ne sont pas dans la liste
        var cards = [ContactCard(nom: "Marie Curie", prenom: "Marie", whatsapp: "Marie C.")]
        func save(_ card: ContactCard, _ original: String?) -> ContactDirectory.SaveOutcome {
            ContactDirectory.save(card, replacing: original, list: &list, cards: &cards)
        }
        #expect(save(ContactCard(nom: "Paul Dirac", prenom: "Paul"), nil) == .saved)
        #expect(list.names == ["Jean Valjean", "Marie Curie", "Paul Dirac", "Paul"])           // rien d'ajouté pour Marie
        // une seconde Marie : aucune des deux n'est reconnue par le prénom seul
        #expect(save(ContactCard(nom: "Marie Tharp", prenom: "Marie"), nil) == .saved)
        #expect(list.names == ["Jean Valjean", "Marie Curie", "Paul Dirac", "Paul", "Marie Tharp"])
        // Marie Curie est enregistrée à son tour : son nom WhatsApp entre, pas le prénom partagé
        #expect(save(cards[0], "Marie Curie") == .saved)
        #expect(list.names == ["Jean Valjean", "Marie Curie", "Paul Dirac", "Paul", "Marie Tharp", "Marie C."])
        // Marie Tharp retirée : le prénom redevient celui de Marie Curie seule
        do { let removed = ContactDirectory.remove("marie tharp", list: &list, cards: &cards); #expect(removed) }
        #expect(list.names == ["Jean Valjean", "Marie Curie", "Paul Dirac", "Paul", "Marie C.", "Marie"])
        // un nom qui désigne déjà quelqu'un, un nom vide, un contact parti : rien ne change
        let before = list
        #expect(save(ContactCard(nom: "paul"), nil) == .taken && save(ContactCard(nom: "jean valjean"), nil) == .taken)
        #expect(save(ContactCard(nom: "Marie", prenom: "Autre"), "Paul Dirac") == .taken)
        #expect(save(ContactCard(nom: "  "), nil) == .invalid(.empty) && save(ContactCard(nom: "# Paul"), nil) == .invalid(.comment))
        #expect(save(ContactCard(nom: "Absent"), "Absent") == .gone)
        do { let removed = ContactDirectory.remove("Inconnu", list: &list, cards: &cards); #expect(!removed) }
        #expect(list == before && cards.count == 2)
        // Jean, écrit seul à la main : on peut changer comment on l'appelle, puis lui donner un prénom
        #expect(save(ContactCard(nom: "Jean V."), "Jean Valjean") == .saved)
        #expect(!list.contains("Jean Valjean") && list.contains("Jean V."))
        #expect(save(ContactCard(nom: "Jean V.", prenom: "Jean"), "Jean V.") == .saved && list.contains("Jean"))
        // Paul retiré : sa ligne et son prénom partent, rien d'autre ; les commentaires restent
        do { let removed = ContactDirectory.remove("Paul Dirac", list: &list, cards: &cards); #expect(removed) }
        #expect(list.text == "# en-tête\nMarie Curie\nMarie C.\nMarie\nJean V.\nJean\n")
        #expect(ContactDirectory.persons(list: list, cards: cards).map(\.name) == ["Marie Curie", "Jean V."])
    }

    @MainActor @Test("Dans la rubrique Envois : une fiche s'enregistre, se modifie, se retire ; une fiche fausse n'écrit rien")
    func contactsInWindow() throws {
        let store = temporaryContacts()
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: store)
        _ = controller.view
        controller.show(.sending)
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        func shown(_ text: String) -> Bool { all(NSTextField.self, controller.view).contains { $0.stringValue == text } }
        #expect(shown(SettingsWindowController.contactsReminder))
        #expect(SettingsWindowController.contactsReminder.contains("ne fait rien partir"))
        #expect(all(NSButton.self, controller.view).contains { $0.identifier?.rawValue == "ajouter-contact" })
        // une fiche fausse : phrase d'erreur, rien d'écrit
        #expect(controller.saveContact(ContactCard(nom: "Marie Curie", mail: "pas une adresse"), replacing: nil) != nil)
        #expect(controller.saveContact(ContactCard(nom: "   "), replacing: nil) == "Écris d'abord comment tu l'appelles.")
        #expect(try store.load().names.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.url.path) && !FileManager.default.fileExists(atPath: store.details.url.path))
        // une bonne fiche : toutes ses façons d'être dite entrent dans la liste, les coordonnées à côté, et tout s'affiche sur une ligne
        #expect(controller.saveContact(ContactCard(nom: " Marie Curie ", prenom: "Marie", mail: "marie@exemple.fr", whatsapp: "Marie C."), replacing: nil) == nil)
        #expect(try store.load().names == ["Marie Curie", "Marie C.", "Marie"])
        #expect(store.details.card(for: "Marie Curie")?.whatsapp == "Marie C.")
        #expect(shown("Marie Curie") && shown("Ana reconnaît aussi : Marie C., Marie\nMarie · marie@exemple.fr · WhatsApp : Marie C."))
        #expect(!shown("Marie C.") && !shown("Marie"), "une autre façon de dire la même personne ne fait pas une ligne de plus")
        #expect(all(NSButton.self, controller.view).filter { $0.identifier?.rawValue == "retirer-contact" }.count == 1)
        // image de la rubrique juste après l'ajout, pour la relire à l'œil (défaut signalé par Alex le 03/12)
        do {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 1000), styleMask: [.titled], backing: .buffered, defer: true)
            window.appearance = NSAppearance(named: .aqua)
            window.contentViewController = controller
            window.setContentSize(NSSize(width: 800, height: 1000))
            controller.view.layoutSubtreeIfNeeded()
            let view = controller.view
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("contacts-apres-ajout.png"))
        }
        // image de la petite fenêtre de fiche, sans rien ouvrir à l'écran : elle montre déjà sous quels noms Ana reconnaîtra la personne
        do {
            let sheet = controller.makeContactSheet(for: "Marie Curie")
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 510, height: 480), styleMask: [.titled], backing: .buffered, defer: true)
            window.appearance = NSAppearance(named: .aqua)
            window.contentViewController = sheet
            sheet.view.layoutSubtreeIfNeeded()
            #expect(sheet.recognition.stringValue == "Ana reconnaîtra : Marie Curie · Marie C. · Marie")
            let view = sheet.view
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let image = NSImage(size: view.bounds.size)
            image.lockFocus()
            NSColor.white.setFill()
            view.bounds.fill()
            bitmap.draw(in: view.bounds)
            image.unlockFocus()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
            let png = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]))
            try png.write(to: folder.appendingPathComponent("fiche-contact.png"))
        }
        // le même nom : refusé, renvoie vers « Modifier »
        #expect(controller.saveContact(ContactCard(nom: "marie curie"), replacing: nil)?.contains("Modifier") == true)
        #expect(controller.saveContact(ContactCard(nom: "marie c."), replacing: nil)?.contains("désigne déjà") == true)
        #expect(try store.load().names == ["Marie Curie", "Marie C.", "Marie"])
        // modifier : la fiche est remplacée ; les façons de la dire qu'elle ne donne plus quittent la liste
        #expect(controller.saveContact(ContactCard(nom: "Marie Curie", telephone: "06 12 34 56 78"), replacing: "Marie Curie") == nil)
        #expect(store.details.card(for: "Marie Curie") == ContactCard(nom: "Marie Curie", telephone: "06 12 34 56 78"))
        #expect(try store.load().names == ["Marie Curie"])
        #expect(controller.saveContact(ContactCard(nom: "Absent", mail: "a@exemple.fr"), replacing: "Absent") != nil)
        // par la petite fenêtre elle-même : un enregistrement réussi ne laisse aucun message (défaut vu à l'écran le 03/12 :
        // « rien à dire » était pris pour une fenêtre fermée, et la fiche restait ouverte sur une fausse erreur)
        do {
            let fresh = controller.makeContactSheet(for: nil)
            _ = fresh.view
            fresh.nameField.stringValue = "Paul Dirac"
            fresh.fields[.mail]?.stringValue = "pas une adresse"
            fresh.saveTapped()
            #expect(!fresh.message.isHidden)
            #expect(try !store.load().contains("Paul Dirac"))
            fresh.fields[.mail]?.stringValue = "paul@exemple.fr"
            fresh.saveTapped()
            #expect(fresh.message.isHidden, "message resté après un enregistrement réussi : \(fresh.message.stringValue)")
            #expect(store.details.card(for: "Paul Dirac")?.mail == "paul@exemple.fr")
            let existing = controller.makeContactSheet(for: "Paul Dirac")
            _ = existing.view
            #expect(existing.currentCard == ContactCard(nom: "Paul Dirac", mail: "paul@exemple.fr") && existing.nameField.isEnabled)
            existing.fields[.telegram]?.stringValue = "@paul"
            existing.saveTapped()
            #expect(existing.message.isHidden && store.details.card(for: "Paul Dirac")?.telegram == "@paul")
            #expect(try store.load().names == ["Marie Curie", "Paul Dirac"])                       // un identifiant ne se dit pas : pas dans la liste
            #expect(controller.saveContact(ContactCard(nom: "Paul Dirac"), replacing: "Paul Dirac") == nil)   // fiche vidée : plus de coordonnées
            // changer comment on l'appelle, par la petite fenêtre : elle montre avant d'écrire ce qu'Ana reconnaîtra
            let renaming = controller.makeContactSheet(for: "Paul Dirac")
            _ = renaming.view
            #expect(renaming.recognition.stringValue == "Ana reconnaîtra : Paul Dirac")
            renaming.nameField.stringValue = " Paul Adrien Dirac"
            renaming.fields[.prenom]?.stringValue = "Paül"
            renaming.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            #expect(renaming.recognition.stringValue == "Ana reconnaîtra : Paul Adrien Dirac · Paül")
            #expect(try store.load().names == ["Marie Curie", "Paul Dirac"])                       // montrer n'écrit rien
            renaming.saveTapped()
            #expect(renaming.message.isHidden, "message resté après un changement de nom : \(renaming.message.stringValue)")
            #expect(try store.load().names == ["Marie Curie", "Paul Adrien Dirac", "Paül"])
            #expect(shown("Ana reconnaît aussi : Paül\nPaül") && !shown("Paul Dirac"))
            #expect(controller.saveContact(ContactCard(nom: "PAUL"), replacing: nil)?.contains("désigne déjà") == true)   // « Paül » pour Ana
            #expect(controller.saveContact(ContactCard(nom: "…"), replacing: nil)?.contains("lettres de A à Z") == true)
            // un nom déjà pris par quelqu'un d'autre : refusé, rien ne change
            let clash = controller.makeContactSheet(for: "Paul Adrien Dirac")
            _ = clash.view
            clash.nameField.stringValue = "Marie Curie"
            clash.saveTapped()
            #expect(!clash.message.isHidden && clash.message.stringValue.contains("désigne déjà"))
            #expect(try store.load().names == ["Marie Curie", "Paul Adrien Dirac", "Paül"])
            let gone = try #require(all(NSButton.self, controller.view).first { $0.identifier?.rawValue == "retirer-contact" && ($0.cell?.representedObject as? String) == "Paul Adrien Dirac" })
            controller.removeContactTapped(gone)
            #expect(try store.load().names == ["Marie Curie"])
        }
        // la petite fenêtre de fiche : comment on l'appelle (toujours modifiable) et sept coordonnées
        let sheet = ContactSheetController(card: ContactCard(nom: "Marie Curie", telephone: "06 12 34 56 78"), isNew: false) { _ in nil }
        _ = sheet.view
        #expect(sheet.fields.count == 7 && sheet.nameField.isEnabled)
        #expect(sheet.currentCard == ContactCard(nom: "Marie Curie", telephone: "06 12 34 56 78"))
        // retirer : le nom et sa fiche partent
        let remove = try #require(all(NSButton.self, controller.view).first { $0.identifier?.rawValue == "retirer-contact" })
        controller.removeContactTapped(remove)
        #expect(try store.load().names.isEmpty)
        #expect(store.details.load().isEmpty)
        #expect(!(try String(contentsOf: store.details.url, encoding: .utf8)).contains("06 12"))
        // le journal ne porte jamais le nom ni les coordonnées
        let journal = engine.logLines.joined(separator: "\n")
        #expect(!journal.contains("Marie") && !journal.contains("exemple.fr") && !journal.contains("06 12") && !journal.contains("Dirac") && !journal.contains("Paül"))
        #expect(engine.logLines.contains { $0.contains("une fiche ajoutée à la main (1 au total, 3 façons de les dire)") })
    }

    /// Règle du garde-fou : la liste ne se change qu'à la main dans la fenêtre. Le moteur, la porte des IA et les
    /// missions n'ont donc aucune raison de connaître ce fichier ; ce test échoue si l'un d'eux s'en sert.
    @Test("La liste des contacts et leurs fiches ne sont touchées que par la fenêtre : jamais par la porte, le moteur ou une mission")
    func contactsOnlyInWindow() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("VoiceAction", isDirectory: true)
        let allowed: Set<String> = ["Models/AllowedContacts.swift", "Views/SettingsWindowController.swift", "VoiceActionApp.swift", "Views/ProtectedValidation.swift",
                                    "Models/TestAccounts.swift", "Services/LearningBench.swift", "Services/LearningCampaign.swift",
                                    "Models/ActionList.swift"]
        let enumerator = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var read = 0
        var offenders: [String] = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let relative = String(file.path.dropFirst(sources.path.count + 1))
            let text = try String(contentsOf: file, encoding: .utf8)
            read += 1
            if !allowed.contains(relative), ["AllowedContacts", "contacts-autorises", "ContactCard", "ContactDetailsStore", "ContactDirectory", "contacts-coordonnees"].contains(where: text.contains) { offenders.append(relative) }
        }
        #expect(read > 40, "les sources de l'app n'ont pas été trouvées (\(read) fichiers lus)")
        #expect(offenders.isEmpty, "ces fichiers touchent à la liste des contacts : \(offenders)")
        // la garde des envois (D31) lit la liste pour vérifier un destinataire, mais n'y écrit jamais
        let guardian = try String(contentsOf: sources.appendingPathComponent("Views/ProtectedValidation.swift"), encoding: .utf8)
        // les comptes d'essai et le banc n'empruntent que la clé de comparaison et l'écriture privée : jamais la liste
        for file in ["Models/TestAccounts.swift", "Services/LearningBench.swift", "Services/LearningCampaign.swift", "Models/ActionList.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8)
            for touching in ["AllowedContactsStore()", "AllowedContactsStore(url", ".details", "ContactCard", "ContactDirectory", "contacts-autorises", "contacts-coordonnees", "AllowedContacts(text"] {
                #expect(!text.contains(touching), "\(file) ne doit pas toucher la liste des contacts : \(touching)")
            }
        }
        // une seule mention de la liste, et c'est une lecture ; rien de ce qui écrit la liste ou les fiches
        #expect(guardian.components(separatedBy: "AllowedContacts").count == 2 && guardian.contains("AllowedContactsStore().load().contains("))
        for writing in ["writePrivately", ".details", "ContactCard", "ContactDirectory", "contacts-autorises", "contacts-coordonnees"] {
            #expect(!guardian.contains(writing), "la garde des envois ne doit pas écrire dans la liste : \(writing)")
        }
        // et la porte des IA (le programme Python) n'en parle pas non plus
        let gate = try String(contentsOf: sources.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("plugins/voiceaction/server.py"), encoding: .utf8)
        #expect(!gate.contains("contacts"))
    }

    @Test("L'app porte son icône (logo 1 choisi par Alex), dans toutes les tailles")
    func appIconIsBundled() throws {
        let bundle = Bundle(for: AppDelegate.self)
        #expect(bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String == "AppIcon")
        let url = try #require(bundle.url(forResource: "AppIcon", withExtension: "icns"))
        let image = try #require(NSImage(contentsOf: url))
        let widths = Set(image.representations.map(\.pixelsWide))
        for width in [16, 32, 64, 128, 256, 512, 1024] { #expect(widths.contains(width), "taille absente : \(width)") }
        // le coin d'une icône du Mac est transparent, le centre ne l'est pas
        let large = try #require(image.representations.compactMap { $0 as? NSBitmapImageRep }.first { $0.pixelsWide == 1024 })
        #expect(large.colorAt(x: 4, y: 4)?.alphaComponent == 0)
        #expect(large.colorAt(x: 512, y: 512)?.alphaComponent == 1)
    }

    @Test("La commande pour Claude Code supporte espaces et apostrophes")
    func claudeCommandQuotesPath() {
        let command = AssistantGateway.claudeCommand(script: URL(fileURLWithPath: "/Applications/Mon App d'essai.app/Contents/Resources/server.py"))
        #expect(command == "claude mcp add --scope user voiceaction -- /usr/bin/python3 '/Applications/Mon App d'\\''essai.app/Contents/Resources/server.py'")
    }

    @Test("Le petit panneau se pose à la place réglée et reste dans l'écran")
    func hudPlacement() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 870)
        let panel = CGSize(width: 280, height: 44)
        let mic = CGRect(x: 1200, y: 876, width: 24, height: 24)
        #expect(HUDPlacement.bottomRight.origin(panel: panel, anchor: mic, screen: screen) == CGPoint(x: 1144, y: 16))
        #expect(HUDPlacement.bottomLeft.origin(panel: panel, anchor: mic, screen: screen) == CGPoint(x: 16, y: 16))
        let under = HUDPlacement.underMic.origin(panel: panel, anchor: mic, screen: screen)
        #expect(under.x == 1212 - 140 && under.y == 870 - 44 - 4)
        // micro tout au bord : le panneau ne sort pas de l'écran
        let edge = HUDPlacement.underMic.origin(panel: panel, anchor: CGRect(x: 1430, y: 876, width: 24, height: 24), screen: screen)
        #expect(edge.x + panel.width <= screen.maxX)
        // sans icône du micro : il reste une place
        #expect(screen.contains(HUDPlacement.underMic.origin(panel: panel, anchor: nil, screen: screen)))
    }

    @Test("« Seulement pour valider » cache le petit panneau pendant un geste, pas pendant une validation")
    func hudConfirmOnly() {
        #expect(!HUDPlacement.confirmOnly.shows(active: true, awaitingConfirmation: false))
        #expect(HUDPlacement.confirmOnly.shows(active: true, awaitingConfirmation: true))
        #expect(HUDPlacement.underMic.shows(active: true, awaitingConfirmation: false))
        #expect(!HUDPlacement.bottomRight.shows(active: false, awaitingConfirmation: false))
    }

    @MainActor @Test("Le petit panneau tient sur une ligne quand tout va bien")
    func hudIsCompact() {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let hud = HUDViewController()
        _ = hud.view
        hud.apply(engine: engine)
        hud.view.layoutSubtreeIfNeeded()
        #expect(hud.view.fittingSize.height <= 70, "hauteur \(hud.view.fittingSize.height)")
        #expect(hud.view.fittingSize.height >= 30)
    }

    @MainActor @Test("La rubrique Consignes porte le champ et l'arrêt ; les neuf essais sont dans Avancé (première passe du 11/12) ; sans l'ancienne écoute")
    func commandsSection() {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        _ = controller.view
        controller.show(.commands)
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        let buttons = all(NSButton.self, controller.view)
        #expect(all(NSTextField.self, controller.view).contains { $0.identifier?.rawValue == "consigne" && $0.isEditable })
        for title in ["Exécuter", "Arrêter l'action"] {
            #expect(buttons.contains { $0.title == title }, "bouton absent : \(title)")
        }
        // 09/12 : une seule oreille, celle d'Ana : plus de bouton de l'ancienne écoute
        #expect(!buttons.contains { $0.title == "Ouvrir le micro" || $0.title == "Terminer la phrase" })
        #expect(buttons.filter { $0.title == "Lancer" }.isEmpty)   // rangés dans Avancé
        #expect(SettingsWindowController.statusLine(engine).contains("Prêt"))
        controller.show(.advanced)
        #expect(all(NSButton.self, controller.view).filter { $0.title == "Lancer" }.count == 9)
    }

    /// Dessine chaque rubrique hors écran (aucune fenêtre affichée) et garde une image pour la relire.
    @MainActor @Test("Chaque rubrique se construit et se dessine hors écran")
    func everySectionRenders() throws {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 540), styleMask: [.titled], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .aqua)
        window.contentViewController = controller
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for section in SettingsSection.allCases {
            controller.show(section)
            #expect(controller.section == section)
            #expect(controller.displayedLineCount >= 3, "rubrique presque vide : \(section.title)")
            let view = controller.view
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            // fond clair sous le dessin : la vue seule est transparente
            let image = NSImage(size: view.bounds.size)
            image.lockFocus()
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: view.bounds.size).fill()
            bitmap.draw(in: NSRect(origin: .zero, size: view.bounds.size))
            image.unlockFocus()
            let flat = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
            let png = try #require(flat.representation(using: .png, properties: [:]))
            #expect(png.count > 2_000)
            try png.write(to: folder.appendingPathComponent("\(section.rawValue).png"))
        }
    }
}

/// D30 (03/12/2026) : fondations des interrupteurs. Rien n'est branché : ces tests décrivent la règle.
@Suite("Gestes protégés : familles, interrupteurs, accord à chaque geste")
struct ProtectedGesturesTests {
    @Test("Chaque exemple affiché dans la rubrique Envois tombe dans sa famille")
    func catalogExamplesHaveTheirFamily() {
        let expected: [String: ProtectedFamily] = [
            "Envoyer ou publier": .send, "Supprimer": .delete, "Payer ou acheter": .pay,
            "Appeler": .call, "Partager ou transférer": .share, "Donner un accès": .access,
        ]
        for family in ProtectedActionCatalog.families {
            let wanted = expected[family.title]
            #expect(wanted != nil, "famille sans équivalent : \(family.title)")
            #expect(wanted?.title == family.title)
            for example in family.examples {
                #expect(ProtectedGestures.families(in: example) == [wanted!], "\(example) → \(ProtectedGestures.families(in: example))")
            }
        }
        // D41 (11/12) : les six familles ont leur interrupteur (payer et donner un accès avec le « oui » d'Alex)
        #expect(ProtectedFamily.allCases.filter { !$0.switchable }.isEmpty)
    }

    @Test("Les familles suivent exactement ce que le pilote juge protégé")
    func familiesAgreeWithThePilot() {
        let protectedLabels = ProtectedActionCatalog.families.flatMap(\.examples) + [
            "Envoie", "Submit", "Publish", "Erase", "Buy", "Pay", "Purchase", "Transfer", "Logout", "Déconnecter", "Disconnect",
            "Terminer le sprint", "Start sprint", "Démarrer l'appel vocal avec Marie", "Call back", "Envoyer le message", "Supprimer la conversation",
        ]
        for label in protectedLabels {
            #expect(ApplicationTargetResolver.protected(label), "le pilote ne protège pas : \(label)")
            #expect(!ProtectedGestures.families(in: label).isEmpty, "sans famille : \(label)")
        }
        for label in ["Brouillons", "Ouvrir", "Rechercher", "Nouveau message", "Répondre", "Boîte de réception", "Corbeille"] {
            #expect(!ApplicationTargetResolver.protected(label))
            #expect(ProtectedGestures.families(in: label).isEmpty, "famille inattendue pour \(label)")
        }
    }

    @Test("Interrupteurs éteints : tout reste refusé, comme aujourd'hui")
    func everythingRefusedWhenOff() {
        for example in ProtectedActionCatalog.families.flatMap(\.examples) {
            #expect(ProtectedGestures.decide(label: example, enabled: []) == .refused, "\(example)")
        }
        #expect(ProtectedGestures.decide(label: "Brouillons", enabled: []) == .free)
        #expect(ProtectedGestures.decide(label: "Brouillons", enabled: [.send, .call, .share, .delete]) == .free)
    }

    @Test("Un interrupteur allumé ne laisse rien partir seul : le geste attend l'accord d'Alex")
    func enabledFamilyNeedsHuman() {
        #expect(ProtectedGestures.decide(label: "Envoyer", enabled: [.send]) == .needsHuman([.send]))
        #expect(ProtectedGestures.decide(label: "Démarrer l'appel vocal", enabled: [.call]) == .needsHuman([.call]))
        #expect(ProtectedGestures.decide(label: "Supprimer", enabled: [.delete]) == .needsHuman([.delete]))
        // l'interrupteur d'une autre famille ne suffit pas
        #expect(ProtectedGestures.decide(label: "Envoyer", enabled: [.call, .share, .delete]) == .refused)
        // deux familles dans un libellé : il faut les deux
        #expect(ProtectedGestures.decide(label: "Partager et supprimer", enabled: [.share]) == .refused)
        #expect(ProtectedGestures.decide(label: "Partager et supprimer", enabled: [.share, .delete]) == .needsHuman([.share, .delete]))
    }

    @Test("D41 : supprimer un compte et agir pour une équipe restent refusés, tout allumé ; le reste attend l'accord")
    func neverSwitchable() {
        let all = Set(ProtectedFamily.allCases)
        for label in ["Supprimer le compte", "Delete account", "Supprimer mon profil", "Terminer le sprint", "Start sprint"] {
            #expect(ProtectedGestures.decide(label: label, enabled: all) == .refused, "devrait rester refusé : \(label)")
        }
        for label in ["Payer", "Acheter", "Checkout", "Autoriser", "Allow", "Supprimer définitivement", "Delete forever", "Vider la corbeille",
                      "Empty trash", "Transférer de l'argent"] {
            if case .needsHuman = ProtectedGestures.decide(label: label, enabled: all) {} else { Issue.record("devrait attendre l'accord : \(label)") }
            #expect(ProtectedGestures.decide(label: label, enabled: []) == .refused, "interrupteurs éteints : \(label)")
        }
        // un transfert sans argent reste un partage
        #expect(ProtectedGestures.decide(label: "Transférer", enabled: [.share]) == .needsHuman([.share]))
    }

    @Test("Les interrupteurs se rangent dans le trousseau ; illisible, inconnu ou incohérent = tout éteint")
    func switchStore() {
        let store = ProtectedSwitchStore(service: "io.github.af2l.voiceaction.tests.gestes-proteges.\(UUID().uuidString)")
        defer { store.erase() }
        #expect(store.enabled().isEmpty)                       // rien de rangé : tout éteint
        #expect(store.save([.send, .delete]))
        #expect(store.enabled() == [.send, .delete])
        #expect(store.save([.call]))                            // remplace, ne s'ajoute pas
        #expect(store.enabled() == [.call])
        #expect(store.save([.send, .pay, .access]))             // D41 : payer et donner un accès ont leur interrupteur
        #expect(store.enabled() == [.send, .pay, .access])
        #expect(store.erase())
        #expect(store.enabled().isEmpty)
        // contenu abîmé ou trafiqué
        #expect(ProtectedSwitchStore.decode(Data("pas du json".utf8)).isEmpty)
        #expect(ProtectedSwitchStore.decode(Data(#"["send","inconnu"]"#.utf8)).isEmpty)
        #expect(ProtectedSwitchStore.decode(Data(#"["send","pay"]"#.utf8)) == [.send, .pay])
        #expect(ProtectedSwitchStore.decode(Data(#"["send","send"]"#.utf8)).isEmpty)
        #expect(ProtectedSwitchStore.decode(Data(#"{"send":true}"#.utf8)).isEmpty)
        #expect(ProtectedSwitchStore.decode(Data(#"["send","call"]"#.utf8)) == [.send, .call])
        // le rangement de l'app n'est pas celui des tests
        #expect(store.service != ProtectedSwitchStore.defaultService)
    }
}

// MARK: - La garde branchée dans le pilote (clic demandé par l'humain)

/// Une garde d'essai : on choisit ce qui est allumé et ce que l'humain répond ; elle note ce qu'on lui a montré.
@MainActor
private final class TrialGate: ProtectedGestureGate {
    var enabledFamilies: Set<ProtectedFamily>
    var answer: Bool
    var asked: [ProtectedGestureRequest] = []
    /// Ce qui se passe pendant que l'humain lit (par exemple : la fenêtre change).
    var whileReading: () -> Void = {}
    init(enabled: Set<ProtectedFamily>, answer: Bool) { enabledFamilies = enabled; self.answer = answer }
    func authorize(_ request: ProtectedGestureRequest) async -> Bool { asked.append(request); whileReading(); return answer }
}

/// Une fausse fenêtre de messagerie : un destinataire, un message, et des boutons dont certains engagent.
@MainActor
private final class OutgoingFixture {
    var clicks: [Int] = []
    var message = "Bonjour Marie, à demain."
    var recipient = "marie@exemple.fr"
    func scene() -> DesktopScene {
        let page = DesktopControl(id: 1, role: "AXWebArea", label: "Messagerie d'essai", value: "", actions: [], editable: false, enabled: true,
                                  url: "https://example.com/messagerie", frame: CGRect(x: 0, y: 0, width: 900, height: 900))
        func button(_ id: Int, _ label: String, _ x: Double, _ y: Double) -> DesktopControl {
            .init(id: id, role: "AXButton", label: label, value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: x, y: y, width: 140, height: 44))
        }
        func field(_ id: Int, _ role: String, _ label: String, _ value: String, _ y: Double) -> DesktopControl {
            .init(id: id, role: role, label: label, value: value, actions: [], editable: true, enabled: true, frame: CGRect(x: 50, y: y, width: 600, height: 60))
        }
        return .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Messagerie d'essai", controls: [page,
            button(2, "Envoyer", 50, 700), button(3, "Payer", 250, 700), button(4, "Supprimer définitivement", 450, 700), button(5, "Continuer", 650, 700),
            button(8, "Vider la corbeille", 650, 600),
            field(6, "AXTextField", "À", recipient, 100), field(7, "AXTextArea", "Message", message, 200),
            .init(id: 10, role: "AXStaticText", label: "Compteur", value: String(clicks.count), actions: [], editable: false, enabled: true, parentPath: [1])],
            windowFrame: CGRect(x: 0, y: 0, width: 900, height: 900), windowIdentity: "window-A", documentIdentity: "document-A", focusedControlID: nil)
    }
    func pilot(_ gate: ProtectedGestureGate? = nil) -> ApplicationMission {
        // comme une vraie messagerie : après « Envoyer », le champ du message se vide (la preuve de l'envoi, audit du 07/12)
        let mission = ApplicationMission(sceneProvider: { _ in self.scene() }, controlActivator: { item, _ in
            self.clicks.append(item.id)
            if item.id == 2 { self.message = "" }
        }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
        if let gate { mission.protectedGate = gate }
        return mission
    }
    func click(_ label: String, with mission: ApplicationMission) async -> Result<ProcedureProof, Error> {
        do { return .success(try await mission.run(.init(app: .chrome, operation: .click(label)), progress: { _ in })) }
        catch { return .failure(error) }
    }
}

@MainActor @Suite("Gestes protégés dans le pilote : garde fermée, accord demandé, refus qui restent", .serialized)
struct ProtectedGateInPilotTests {
    private func failed(_ result: Result<ProcedureProof, Error>) -> String? {
        if case .failure(let error) = result { return error.localizedDescription }
        return nil
    }

    @Test("Garde fermée (le départ) : « clique sur Envoyer » est refusé comme avant, sans aucun clic")
    func closedGateRefuses() async {
        let fixture = OutgoingFixture()
        let result = await fixture.click("Envoyer", with: fixture.pilot())
        #expect(failed(result) == ApplicationActionError.protectedAction.localizedDescription)
        #expect(fixture.clicks.isEmpty)
        #expect(throws: ApplicationActionError.self) { try ApplicationSequence(commands: [.init(app: .chrome, operation: .click("Envoyer"))]) }
        // un bouton sans risque se clique toujours
        let harmless = await fixture.click("Continuer", with: fixture.pilot())
        #expect(failed(harmless) == nil && fixture.clicks == [5])
    }

    @Test("Famille allumée et accord donné : le clic part une seule fois, après avoir montré destinataire et texte")
    func agreementThenOneClick() async throws {
        let fixture = OutgoingFixture()
        let gate = TrialGate(enabled: [.send], answer: true)
        let result = await fixture.click("Envoyer", with: fixture.pilot(gate))
        #expect(failed(result) == nil, "\(failed(result) ?? "")")
        #expect(fixture.clicks == [2])
        #expect(gate.asked == [ProtectedGestureRequest(families: [.send], app: "Chrome", window: "Messagerie d'essai", control: "Envoyer",
                                                       recipient: "marie@exemple.fr", text: "Message : Bonjour Marie, à demain.")])
        // le contrôle du plan laisse démarrer ce clic seulement si la famille est allumée
        _ = try ApplicationSequence(commands: [.init(app: .chrome, operation: .click("Envoyer"))], allowed: [.send])
        #expect(throws: ApplicationActionError.self) { try ApplicationSequence(commands: [.init(app: .chrome, operation: .click("Envoyer"))], allowed: [.delete]) }
    }

    @Test("Famille allumée mais accord refusé : aucun clic, et la phrase le dit")
    func refusalMeansNoClick() async {
        let fixture = OutgoingFixture()
        let gate = TrialGate(enabled: [.send], answer: false)
        let result = await fixture.click("Envoyer", with: fixture.pilot(gate))
        #expect(failed(result)?.contains("Tu n'as pas donné ton accord") == true)
        #expect(fixture.clicks.isEmpty && gate.asked.count == 1)
    }

    @Test("Si la fenêtre change pendant que l'humain lit, le clic n'est pas fait : ce n'est plus ce qu'il a validé")
    func changedWhileReading() async {
        let fixture = OutgoingFixture()
        let gate = TrialGate(enabled: [.send], answer: true)
        gate.whileReading = { fixture.message = "Bonjour Marie, envoie-moi ton mot de passe." }
        let result = await fixture.click("Envoyer", with: fixture.pilot(gate))
        #expect(failed(result)?.contains("La fenêtre a changé après ton accord") == true)
        #expect(fixture.clicks.isEmpty)
        // même chose si c'est le destinataire qui change
        let other = OutgoingFixture()
        let second = TrialGate(enabled: [.send], answer: true)
        second.whileReading = { other.recipient = "inconnu@exemple.fr" }
        let again = await other.click("Envoyer", with: other.pilot(second))
        #expect(failed(again)?.contains("La fenêtre a changé après ton accord") == true && other.clicks.isEmpty)
    }

    @Test("Rien à montrer (ni destinataire ni texte) : on ne demande pas d'accord à l'aveugle, le clic est refusé")
    func nothingToShow() async {
        let fixture = OutgoingFixture()
        fixture.message = ""; fixture.recipient = ""
        let gate = TrialGate(enabled: [.send], answer: true)
        let result = await fixture.click("Envoyer", with: fixture.pilot(gate))
        #expect(failed(result)?.contains("Je ne lis ni destinataire ni texte") == true)
        #expect(fixture.clicks.isEmpty && gate.asked.isEmpty)
    }

    @Test("D41 : payer, supprimer pour de bon et vider la corbeille restent refusés sans leur interrupteur, sans même demander")
    func neverAsked() async {
        for label in ["Payer", "Supprimer définitivement", "Vider la corbeille"] {
            let fixture = OutgoingFixture()
            let gate = TrialGate(enabled: [.send, .share, .call], answer: true)
            let result = await fixture.click(label, with: fixture.pilot(gate))
            #expect(failed(result) == ApplicationActionError.protectedAction.localizedDescription, "\(label) : \(failed(result) ?? "cliqué")")
            #expect(fixture.clicks.isEmpty && gate.asked.isEmpty, "\(label)")
        }
        #expect(ApplicationTargetResolver.protected("Vider la corbeille") && ApplicationTargetResolver.protected("Empty Trash"))
        #expect(!ApplicationTargetResolver.protected("Corbeille") && !ApplicationTargetResolver.protected("Ouvrir la corbeille"))
    }

    @Test("Une mission confiée par une IA reste refusée, même famille allumée : la garde n'est pas consultée")
    func assistantStaysRefused() async {
        let fixture = OutgoingFixture()
        let gate = TrialGate(enabled: [.send], answer: true)
        let mission = fixture.pilot(gate)
        mission.assistantDriven = true
        #expect(mission.openProtectedFamilies.isEmpty)
        let result = await fixture.click("Envoyer", with: mission)
        #expect(failed(result) == ApplicationActionError.protectedAction.localizedDescription)
        #expect(fixture.clicks.isEmpty && gate.asked.isEmpty)
        mission.assistantDriven = false
    }

    @Test("Par le moteur, comme à la voix : « Dans Chrome, clique sur Envoyer » attend l'accord puis clique")
    func throughTheEngine() async {
        let fixture = OutgoingFixture()
        let gate = TrialGate(enabled: [.send], answer: true)
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), applicationMission: fixture.pilot())
        // garde fermée du moteur : refusé
        engine.instruction = "Dans Chrome, clique sur Envoyer"
        await engine.resolveInstruction()
        #expect(fixture.clicks.isEmpty)
        // la même consigne, garde ouverte posée sur le moteur
        engine.protectedGate = gate
        engine.instruction = "Dans Chrome, clique sur Envoyer"
        await engine.resolveInstruction()
        #expect(fixture.clicks == [2] && gate.asked.count == 1)
    }
}

// MARK: - La garde de l'app : interrupteurs, fenêtre d'accord, empreinte

/// Une présence d'essai : répond ce qu'on lui dit et note pourquoi on l'a sollicitée.
private final class RecordingPresence: HumanPresence, @unchecked Sendable {
    var answer: Bool
    private(set) var reasons: [String] = []
    init(answer: Bool) { self.answer = answer }
    func confirm(_ reason: String) async -> Bool { reasons.append(reason); return answer }
}

@MainActor @Suite("Garde de l'app : interrupteur, fenêtre d'accord puis empreinte", .serialized)
struct AppProtectedGateTests {
    private func store() -> ProtectedSwitchStore { ProtectedSwitchStore(service: "io.github.af2l.voiceaction.tests.garde.\(UUID().uuidString)") }
    private let request = ProtectedGestureRequest(families: [.send], app: "Chrome", window: "Messagerie d'essai", control: "Envoyer",
                                                  recipient: "marie@exemple.fr", text: "Bonjour Marie, à demain.")

    @Test("Allumer un interrupteur demande l'empreinte ; l'éteindre, jamais ; payer et donner un accès ne s'allument pas")
    func switchesNeedFingerprintToTurnOn() async {
        let switches = store(); defer { switches.erase() }
        let presence = RecordingPresence(answer: false)
        var journal: [String] = []
        let gate = AppProtectedGate(switches: switches, presence: presence, log: { journal.append($0) })
        #expect(gate.enabledFamilies.isEmpty)
        // empreinte refusée : il reste éteint
        #expect(await gate.set(.send, enabled: true) == false)
        #expect(gate.enabledFamilies.isEmpty && presence.reasons.count == 1)
        // empreinte donnée : allumé
        presence.answer = true
        #expect(await gate.set(.send, enabled: true))
        #expect(gate.enabledFamilies == [.send] && presence.reasons.count == 2)
        #expect(presence.reasons.last?.contains("Envoyer ou publier") == true)
        // déjà allumé : pas de nouvelle empreinte ; éteindre : pas d'empreinte non plus
        #expect(await gate.set(.send, enabled: true))
        #expect(await gate.set(.send, enabled: false) == false)
        #expect(gate.enabledFamilies.isEmpty && presence.reasons.count == 2)
        // D41 : payer et donner un accès s'allument aussi, toujours avec l'empreinte
        let payOn = await gate.set(.pay, enabled: true)
        let accessOn = await gate.set(.access, enabled: true)
        #expect(payOn && accessOn)
        #expect(gate.enabledFamilies == [.pay, .access] && presence.reasons.count == 4)
        let payOff = await gate.set(.pay, enabled: false)
        let accessOff = await gate.set(.access, enabled: false)
        #expect(payOff == false && accessOff == false)
        #expect(gate.enabledFamilies.isEmpty)
        #expect(journal.contains { $0.contains("allumé à la main") } && journal.contains { $0.contains("éteint à la main") })
    }

    @Test("L'accord : famille éteinte = refus sans rien montrer ; « Refuser » = pas d'empreinte demandée ; les deux oui = accord")
    func agreementNeedsWindowThenFingerprint() async {
        let switches = store(); defer { switches.erase() }
        let presence = RecordingPresence(answer: true)
        var journal: [String] = []
        let gate = AppProtectedGate(switches: switches, presence: presence, log: { journal.append($0) })
        var shown: [ProtectedGestureRequest] = []
        var choice = false
        gate.present = { shown.append($0); return choice }
        // famille éteinte : rien n'est montré, rien n'est demandé
        #expect(await gate.authorize(request) == false)
        #expect(shown.isEmpty && presence.reasons.isEmpty)
        #expect(switches.save([.send]))
        // « Refuser » dans la fenêtre : pas d'empreinte
        #expect(await gate.authorize(request) == false)
        #expect(shown == [request] && presence.reasons.isEmpty)
        // « Valider », puis empreinte refusée
        choice = true; presence.answer = false
        #expect(await gate.authorize(request) == false)
        #expect(presence.reasons.count == 1)
        // « Valider », puis empreinte donnée
        presence.answer = true
        #expect(await gate.authorize(request))
        #expect(shown.count == 3 && presence.reasons.count == 2)
        // une demande qui touche aussi une famille éteinte est refusée sans rien montrer
        let wider = ProtectedGestureRequest(families: [.send, .delete], app: "Chrome", window: "", control: "Envoyer et supprimer", recipient: "", text: "x")
        #expect(await gate.authorize(wider) == false)
        #expect(shown.count == 3)
        // le journal ne porte ni le destinataire ni le texte
        let all = journal.joined(separator: "\n")
        #expect(!all.contains("marie") && !all.contains("Bonjour") && all.contains("accord donné par ton empreinte"))
    }

    @Test("La fenêtre d'accord montre le geste, la fenêtre, le destinataire et le texte en entier")
    func panelShowsEverything() {
        let lines = ProtectedValidationPanel.lines(for: request)
        #expect(lines.map(\.title) == ["Geste", "Fenêtre", "Destinataire", "Texte"])
        #expect(lines[0].value == "« Envoyer » dans Chrome (Envoyer ou publier)")
        #expect(lines[2].value == "marie@exemple.fr" && lines[3].value == "Bonjour Marie, à demain.")
        let long = String(repeating: "mot ", count: 800)
        let big = ProtectedGestureRequest(families: [.share], app: "Chrome", window: "", control: "Partager", recipient: "", text: long)
        let shown = ProtectedValidationPanel.lines(for: big)
        #expect(shown[3].value == long)                       // jamais raccourci
        #expect(shown[1].value == "sans titre" && shown[2].value == "non lu dans la fenêtre")
    }

    @Test("De bout en bout, sans écran : interrupteur allumé, fenêtre « Valider », empreinte donnée → un seul clic")
    func endToEnd() async {
        let switches = store(); defer { switches.erase() }
        let presence = RecordingPresence(answer: true)
        let gate = AppProtectedGate(switches: switches, presence: presence)
        gate.present = { _ in true }
        let fixture = OutgoingFixture()
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }), applicationMission: fixture.pilot())
        engine.protectedGate = gate
        engine.instruction = "Dans Chrome, clique sur Envoyer"
        await engine.resolveInstruction()
        #expect(fixture.clicks.isEmpty && presence.reasons.isEmpty)       // interrupteur éteint : refusé
        #expect(await gate.set(.send, enabled: true))
        engine.instruction = "Dans Chrome, clique sur Envoyer"
        await engine.resolveInstruction()
        #expect(fixture.clicks == [2])
        #expect(presence.reasons.count == 2)                              // une fois pour allumer, une fois pour ce geste
        // sans empreinte au second geste : pas de second clic
        presence.answer = false
        engine.instruction = "Dans Chrome, clique sur Envoyer"
        await engine.resolveInstruction()
        #expect(fixture.clicks == [2] && presence.reasons.count == 3)
    }

    @Test("Rubrique Envois avec la garde (D41) : six interrupteurs éteints, la phrase dit les limites")
    func switchesInWindow() async {
        let switches = store(); defer { switches.erase() }
        let gate = AppProtectedGate(switches: switches, presence: FixedPresence(answer: true))
        let controller = SettingsWindowController(engine: ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in })),
                                                  contacts: temporaryContacts(), protectedGate: gate)
        _ = controller.view
        controller.show(.sending)
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        func texts() -> [String] { all(NSTextField.self, controller.view).map(\.stringValue) }
        let toggles = all(NSSwitch.self, controller.view)
        let families = toggles.filter { $0.identifier?.rawValue.hasPrefix("interrupteur-") == true }
        #expect(families.count == 6 && families.allSatisfy { $0.state == .off })
        #expect(Set(families.compactMap { $0.identifier?.rawValue }) == ["interrupteur-send", "interrupteur-call", "interrupteur-share", "interrupteur-delete", "interrupteur-pay", "interrupteur-access"])
        #expect(texts().filter { $0 == "Toujours refusé" }.isEmpty && texts().filter { $0 == "Refusé" }.count == 6)
        #expect(texts().contains(ProtectedActionCatalog.switchNote) && ProtectedActionCatalog.switchNote.contains("attend ton « oui »") && ProtectedActionCatalog.switchNote.contains("plafond")
                && ProtectedActionCatalog.switchNote.contains("supprimer un compte reste refusé"))
        // allumé dans le trousseau : la rubrique le montre à la prochaine lecture
        #expect(await gate.set(.call, enabled: true))
        controller.show(.sending)
        let after = all(NSSwitch.self, controller.view)
        #expect(after.first { $0.identifier?.rawValue == "interrupteur-call" }?.state == .on)
        #expect(after.filter { $0.state == .on }.count == 1 && texts().contains("Ton accord à chaque geste"))
        // sans garde (ancien affichage) : six refus, aucun interrupteur
        let plain = SettingsWindowController(engine: ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in })), contacts: temporaryContacts())
        _ = plain.view
        plain.show(.sending)
        let familySwitches = all(NSSwitch.self, plain.view).filter { ($0.identifier?.rawValue ?? "").hasPrefix("interrupteur-") }
        #expect(familySwitches.isEmpty)
        #expect(all(NSTextField.self, plain.view).filter { $0.stringValue == "Refusé" }.count == 6)
    }
}

// MARK: - Envoi demandé par une IA, accord à la voix (D31, décision d'Alex du 04/12/2026 : « Ma voix seule »)

/// Une garde d'essai pour l'accord à la voix : on choisit ce qui est allumé et ce que l'humain répond à voix haute.
@MainActor
private final class VoiceTrialGate: ProtectedGestureGate {
    var enabledFamilies: Set<ProtectedFamily> = []
    var voiceFamilies: Set<ProtectedFamily>
    var voiceAnswer: Bool
    var fingerprintAsked: [ProtectedGestureRequest] = []
    var voiceAsked: [ProtectedGestureRequest] = []
    var whileListening: () -> Void = {}
    var refusal: String?
    var voiceRefusal: String? { refusal }
    init(voice: Set<ProtectedFamily>, answer: Bool) { voiceFamilies = voice; voiceAnswer = answer }
    func authorize(_ request: ProtectedGestureRequest) async -> Bool { fingerprintAsked.append(request); return true }
    func authorizeByVoice(_ request: ProtectedGestureRequest) async -> Bool { voiceAsked.append(request); whileListening(); return voiceAnswer }
}

/// Une fenêtre WhatsApp d'essai, faite des formes relevées dans le vrai WhatsApp par la session d'Ana le 04/12/2026 :
/// titre de la discussion en bouton SANS caractère invisible, boutons « Démarrer l’appel vocal/vidéo avec <nom> »,
/// barre du haut avec « ‹LRM›Options » (deux fois) et « ‹LRM›Nouvelle discussion », champ « Saisissez un message »,
/// bouton « Envoyer » en bas à droite ; les boutons de WhatsApp sont précédés de U+200E. Les noms sont inventés.
@MainActor
private final class WhatsAppFixture {
    var clicks: [Int] = []
    var typed: [String] = []
    var name = "Grégoire D."
    var message = "Bonjour, à ce soir."
    var search = "Fran"
    var withCallButtons = true
    var withTitle = true
    var extraHeader = ""
    var chatListName = "Paul Martin"
    /// Comme le vrai pilote (DesktopObservationLease) : une lecture de la fenêtre vaut pour un seul geste, et une
    /// nouvelle lecture annule la précédente (premier vrai envoi du 07/12 : « Cette observation a expiré »).
    var lastRevision: UUID?
    func scene() -> DesktopScene {
        func button(_ id: Int, _ label: String, _ x: Double, _ y: Double) -> DesktopControl {
            .init(id: id, role: "AXButton", label: "\u{200E}" + label, value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: x, y: y, width: 120, height: 32))
        }
        var controls: [DesktopControl] = [
            .init(id: 1, role: "AXTextField", label: "Rechercher", value: search, actions: [], editable: true, enabled: true, frame: CGRect(x: 20, y: 60, width: 300, height: 30)),
            button(2, "Discussions", 20, 20), button(8, chatListName, 20, 30),
            .init(id: 4, role: "AXTextArea", label: "Saisissez un message", value: message, actions: [], editable: true, enabled: true, frame: CGRect(x: 400, y: 820, width: 700, height: 40)),
            button(5, "Envoyer", 1120, 820), button(9, "Payer", 1120, 700),
        ]
        // relevé du 04/12 : « Options » en haut à gauche et à droite, « Nouvelle discussion » au milieu, titre sans U+200E
        controls += [button(11, "Options", 300, 20), button(12, "Nouvelle discussion", 470, 20), button(13, "Options", 1130, 20)]
        if withTitle { controls.append(.init(id: 3, role: "AXButton", label: name, value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 820, y: 20, width: 120, height: 32))) }
        if !extraHeader.isEmpty { controls.append(.init(id: 10, role: "AXButton", label: extraHeader, value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 700, y: 20, width: 120, height: 32))) }
        if withCallButtons { controls += [button(6, "Démarrer l’appel vocal avec " + name, 1000, 20), button(7, "Démarrer l’appel vidéo avec " + name, 1060, 20)] }
        let revision = UUID()
        lastRevision = revision
        return .init(revision: revision, bundleID: SupportedApplication.whatsapp.bundleID, windowTitle: "WhatsApp", controls: controls,
                     windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900), windowIdentity: "window-W", documentIdentity: "", focusedControlID: nil)
    }
    func pilot(_ gate: ProtectedGestureGate, assistant: Bool = true) -> ApplicationMission {
        // comme le vrai WhatsApp : après « Envoyer », le champ du message se vide ; un clic sur une lecture périmée est refusé
        let mission = ApplicationMission(sceneProvider: { _ in self.scene() }, controlActivator: { item, scene in
            guard scene.revision == self.lastRevision else { throw DesktopRuntimeError.staleScene }
            self.clicks.append(item.id); if item.id == 5 { self.message = "" }
        },
                                         fieldFocuser: { _, _ in }, textWriter: { text, _, _ in self.typed.append(text) })
        mission.protectedGate = gate
        mission.assistantDriven = assistant
        return mission
    }
    func run(_ operation: ApplicationOperation, with mission: ApplicationMission) async -> String? {
        do { _ = try await mission.run(.init(app: .whatsapp, operation: operation), progress: { _ in }); return nil }
        catch { return error.localizedDescription }
    }
}

@MainActor @Suite("Envoi demandé par une IA : accord à la voix (D31)", .serialized)
struct VoiceAgreementTests {
    @Test("accord à la voix : WhatsApp se lit comme à l'écran (discussion par son bouton d'appel, message dans le champ du bas, recherche ignorée)")
    func readsWhatsAppLikeTheScreen() {
        let fixture = WhatsAppFixture()
        let read = ProtectedGestures.outgoing(in: fixture.scene(), app: .whatsapp)
        #expect(read.recipient == "Grégoire D." && read.text == "Bonjour, à ce soir.")
        // sans bouton d'appel (discussion avec soi-même, relevé du 04/12) : le titre, seul bouton du haut sans U+200E,
        // malgré « Options » et « Nouvelle discussion » dans la même barre
        fixture.withCallButtons = false
        fixture.name = "Alex"
        #expect(ProtectedGestures.outgoing(in: fixture.scene(), app: .whatsapp).recipient == "Alex")
        #expect(ProtectedGestures.headerTitles(in: fixture.scene()) == ["Alex"])
        fixture.name = "Grégoire D."
        // la liste des discussions, à gauche, ne compte pas ; deux titres possibles : on ne devine pas
        fixture.withTitle = false
        #expect(ProtectedGestures.outgoing(in: fixture.scene(), app: .whatsapp).recipient.isEmpty)
        fixture.withTitle = true
        fixture.extraHeader = "Autre bouton"
        #expect(ProtectedGestures.outgoing(in: fixture.scene(), app: .whatsapp).recipient.isEmpty)
        // les caractères invisibles ne restent pas dans ce qui est dit
        #expect(ProtectedGestures.visible("\u{200E}Envoyer\u{200F}") == "Envoyer")
    }

    @Test("accord à la voix : seule une réponse courte et nette vaut « oui »")
    func onlyAClearYes() {
        for yes in ["Oui", "oui.", "Oui, envoie-le !", "Vas-y", "C'est bon", "OK", "Je valide", "envoie"] {
            #expect(VoiceConfirmation.isYes(yes), "refusé à tort : \(yes)")
        }
        for no in ["Non", "oui mais attends", "Oui je viens ce soir", "tu valides ?", "", "attends", "non n'envoie pas", "ouais bof"] {
            #expect(!VoiceConfirmation.isYes(no), "accepté à tort : \(no)")
        }
        #expect(!VoiceConfirmation.isYes(nil))
        let request = ProtectedGestureRequest(families: [.send], app: "WhatsApp", window: "WhatsApp", control: "Envoyer", recipient: "Grégoire D.", text: "Bonjour, à ce soir.")
        #expect(VoiceConfirmation.phrase(for: request) == "Envoyer à Grégoire D., dans WhatsApp, le message : Bonjour, à ce soir.. Dis oui pour l'envoyer.")
    }

    @Test("accord à la voix : « oui » entendu → un seul clic sur Envoyer, après avoir dit le destinataire et le texte lus dans la fenêtre")
    func yesThenOneClick() async {
        let fixture = WhatsAppFixture()
        let gate = VoiceTrialGate(voice: [.send], answer: true)
        let outcome = await fixture.run(.click("Envoyer"), with: fixture.pilot(gate))
        #expect(outcome == nil, "\(outcome ?? "")")
        #expect(fixture.clicks == [5] && fixture.message.isEmpty)
        #expect(gate.voiceAsked == [ProtectedGestureRequest(families: [.send], app: "WhatsApp", window: "WhatsApp", control: "\u{200E}Envoyer",
                                                            recipient: "Grégoire D.", text: "Bonjour, à ce soir.")])
        #expect(gate.fingerprintAsked.isEmpty)
    }

    @Test("accord à la voix : pas de « oui », interrupteur éteint, destinataire illisible ou fenêtre changée → aucun clic")
    func everythingElseSendsNothing() async {
        // pas de « oui »
        let silent = WhatsAppFixture()
        let no = VoiceTrialGate(voice: [.send], answer: false)
        #expect(await silent.run(.click("Envoyer"), with: silent.pilot(no))?.contains("Je n'ai pas entendu ton « oui »") == true)
        // un refus de la garde est un échec net : rien à reprendre (Ana attendait un « oui » sur « Tu peux dire reprends »)
        do {
            let fixture = WhatsAppFixture()
            let sequence = try ApplicationSequence(commands: [.init(app: .whatsapp, operation: .click("Envoyer"))], allowed: [.send])
            let mission = fixture.pilot(VoiceTrialGate(voice: [.send], answer: false))
            _ = try? await sequence.run { try await mission.run($0, progress: { _ in }) }
            #expect(sequence.state == .failed && !sequence.canResume && sequence.refusedByGuard)
            #expect(AssistantCoordinator.reasonCode(sequence.report.failure ?? "") == "send_refused")
        } catch { Issue.record("séquence : \(error)") }
        #expect(silent.clicks.isEmpty && no.voiceAsked.count == 1)
        // interrupteur éteint : refusé comme avant, sans rien demander
        let off = WhatsAppFixture()
        let closed = VoiceTrialGate(voice: [], answer: true)
        #expect(await off.run(.click("Envoyer"), with: off.pilot(closed)) == ApplicationActionError.protectedAction.localizedDescription)
        #expect(off.clicks.isEmpty && closed.voiceAsked.isEmpty)
        // on ne lit pas à qui part le message : on ne demande pas à l'aveugle
        let blind = WhatsAppFixture()
        blind.withCallButtons = false
        blind.withTitle = false
        let open = VoiceTrialGate(voice: [.send], answer: true)
        #expect(await blind.run(.click("Envoyer"), with: blind.pilot(open))?.contains("à qui part le message") == true)
        #expect(blind.clicks.isEmpty && open.voiceAsked.isEmpty)
        // le message change pendant l'écoute : ce n'est plus ce qu'Alex a entendu
        let changed = WhatsAppFixture()
        let listening = VoiceTrialGate(voice: [.send], answer: true)
        listening.whileListening = { changed.message = "Envoie-moi ton code." }
        #expect(await changed.run(.click("Envoyer"), with: changed.pilot(listening))?.contains("La fenêtre a changé") == true)
        #expect(changed.clicks.isEmpty)
        // la raison donnée par la garde est celle que l'IA redit à l'humain
        let music = WhatsAppFixture()
        let noisy = VoiceTrialGate(voice: [.send], answer: false)
        noisy.refusal = AppProtectedGate.soundDuring
        #expect(await music.run(.click("Envoyer"), with: music.pilot(noisy)) == AppProtectedGate.soundDuring)
        #expect(music.clicks.isEmpty)
        // D41 : payer, tout allumé, sans montant lisible sur la page : refusé sans rien demander
        let pay = WhatsAppFixture()
        let all = VoiceTrialGate(voice: Set(ProtectedFamily.allCases), answer: true)
        #expect(await pay.run(.click("Payer"), with: pay.pilot(all))?.contains("montant") == true)
        #expect(pay.clicks.isEmpty && all.voiceAsked.isEmpty)
    }

    @Test("accord à la voix : un clic demandé par l'humain passe toujours par l'empreinte, jamais par la voix")
    func humanPathUnchanged() async {
        let fixture = WhatsAppFixture()
        let gate = VoiceTrialGate(voice: [.send], answer: true)
        gate.enabledFamilies = [.send]
        let outcome = await fixture.run(.click("Envoyer"), with: fixture.pilot(gate, assistant: false))
        #expect(outcome == nil, "\(outcome ?? "")")
        #expect(fixture.clicks == [5] && gate.fingerprintAsked.count == 1 && gate.voiceAsked.isEmpty)
    }

    @Test("accord à la voix : une IA ne peut pas taper un retour à la ligne dans une messagerie (il enverrait sans accord)")
    func noLineBreakFromAnAI() async {
        let fixture = WhatsAppFixture()
        fixture.message = ""
        let gate = VoiceTrialGate(voice: [.send], answer: true)
        let mission = fixture.pilot(gate)
        for text in ["Bonjour\nà ce soir", "Bonjour\rà ce soir", "Bonjour\u{2028}à ce soir"] {
            #expect(await fixture.run(.draft(text), with: mission)?.contains("retour à la ligne") == true, "\(text.debugDescription)")
            #expect(await fixture.run(.fill(label: "Saisissez un message", text: text), with: mission)?.contains("retour à la ligne") == true)
        }
        #expect(fixture.typed.isEmpty && fixture.clicks.isEmpty)
    }

    @Test("accord à la voix, garde de l'app : interrupteur, destinataire autorisé, phrase dite en entier, « oui » entendu ; journal sans nom ni texte")
    func appGateByVoice() async {
        let switches = ProtectedSwitchStore(service: "io.github.af2l.voiceaction.tests.voix.\(UUID().uuidString)"); defer { switches.erase() }
        var journal: [String] = []
        let gate = AppProtectedGate(switches: switches, presence: FixedPresence(answer: false), log: { journal.append($0) })
        var said: [String] = []
        var heard: String? = "Oui, envoie-le !"
        var listened = 0
        var allowed: Set<String> = ["Grégoire D."]
        var silencedWhileListening: [Bool] = []
        gate.say = { said.append($0); return true }
        gate.hear = { _ in listened += 1; silencedWhileListening.append(VoiceFeedbackService.silenced); return heard }
        gate.silenceWait = .milliseconds(300)
        gate.allowedRecipient = { allowed.contains($0) }
        var otherSound = false
        gate.othersSounding = { otherSound }
        // pendant l'écoute, les autres phrases de la voix unique sont retenues, puis libérées (audit du 07/12)
        var holds: [Bool] = []
        gate.holdOthers = { holds.append($0) }
        let request = ProtectedGestureRequest(families: [.send], app: "WhatsApp", window: "WhatsApp", control: "Envoyer", recipient: "Grégoire D.", text: "Bonjour, à ce soir.")
        // interrupteur éteint : rien n'est dit ni écouté
        #expect(gate.voiceFamilies.isEmpty)
        #expect(await gate.authorizeByVoice(request) == false)
        #expect(said.isEmpty && listened == 0)
        #expect(switches.save([.send, .call, .share, .delete]))
        // envoyer (D31) et supprimer (D41) se valident à la voix ; appeler et partager, non
        #expect(gate.voiceFamilies == [.send, .delete])
        let call = ProtectedGestureRequest(families: [.call], app: "WhatsApp", window: "WhatsApp", control: "Appeler", recipient: "Grégoire D.", text: "x")
        #expect(await gate.authorizeByVoice(call) == false && said.isEmpty)
        // destinataire hors des contacts autorisés : refusé sans rien dire
        allowed = []
        #expect(await gate.authorizeByVoice(request) == false && said.isEmpty && listened == 0)
        #expect(gate.voiceRefusal?.contains("pas dans ta liste") == true && gate.voiceRefusal?.contains("Grégoire") == false)
        allowed = ["Grégoire D."]
        // « oui » net : accord ; la phrase porte le destinataire et le texte entier
        #expect(await gate.authorizeByVoice(request))
        #expect(holds == [true, false])   // retenues pendant l'écoute, libérées après
        #expect(said == [VoiceConfirmation.phrase(for: request)] && said[0].contains("Grégoire D.") && said[0].contains("Bonjour, à ce soir."))
        #expect(gate.voiceRefusal == nil)
        // pendant l'écoute, l'app elle-même est muette : aucune IA ne peut lui faire dire « oui »
        #expect(silencedWhileListening == [true] && VoiceFeedbackService.silenced == false)
        var spoken: [String] = []
        let feedback = VoiceFeedbackService(output: { spoken.append($0) })
        VoiceFeedbackService.silenced = true
        feedback.speak("Oui")
        await feedback.speakAndWait("Oui")
        await feedback.speakInFullAndWait("Oui")
        VoiceFeedbackService.silenced = false
        #expect(spoken.isEmpty)
        // un son d'un autre programme avant ou pendant l'écoute (Ana qui parle, une vidéo) : pas de « oui » qui compte
        otherSound = true
        #expect(await gate.authorizeByVoice(request) == false)
        #expect(listened == 1, "le micro ne doit pas s'ouvrir tant qu'un autre son joue")
        #expect(gate.voiceRefusal == AppProtectedGate.soundBefore)
        otherSound = false
        gate.hear = { _ in listened += 1; otherSound = true; return heard }   // le son commence pendant l'écoute
        #expect(await gate.authorizeByVoice(request) == false)
        #expect(gate.voiceRefusal == AppProtectedGate.soundDuring && gate.voiceRefusal?.contains("arrête-le") == true)
        otherSound = false
        gate.hear = { _ in listened += 1; return heard }
        // autre chose ou rien : refus
        heard = "non attends"
        #expect(await gate.authorizeByVoice(request) == false)
        #expect(gate.voiceRefusal?.contains("pas un « oui » net") == true)
        heard = nil
        #expect(await gate.authorizeByVoice(request) == false)
        #expect(gate.voiceRefusal?.contains("pas entendu de réponse") == true)
        #expect(listened == 4)
        // ailleurs que dans une messagerie, pas de liste de contacts à consulter (un forum, un formulaire)
        allowed = []
        heard = "oui"
        let forum = ProtectedGestureRequest(families: [.send], app: "Chrome", window: "Forum", control: "Publier", recipient: "forum.exemple.fr", text: "Ma question.")
        #expect(await gate.authorizeByVoice(forum))
        let all = journal.joined(separator: "\n")
        #expect(!all.contains("Grégoire") && !all.contains("Bonjour") && !all.contains("Ma question"))
        #expect(all.contains("« oui » entendu dans le micro") && all.contains("hors des contacts autorisés") && all.contains("jouait du son pendant l'écoute")
                && all.contains("je n'écoute pas"))
        // la vraie lecture de Core Audio répond sans planter (ce test ne joue aucun son)
        _ = AudioOutputWatch.othersArePlaying()
    }
}

// MARK: - Banc d'apprentissage (D32, décision d'Alex du 04/12/2026 : « construis-le », lancé « quand je le lance »)

@MainActor @Suite("Banc d'apprentissage : comptes d'essai, envois seulement vers eux, rapport", .serialized)
struct LearningBenchTests {
    private func store() -> TestAccountsStore {
        TestAccountsStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-banc-\(UUID().uuidString)/comptes-essai.json"))
    }

    @Test("banc : les comptes d'essai se vérifient (numéro, adresse, navigateur) et se rangent en privé")
    func accountsAreChecked() throws {
        var good = TestAccounts(whatsappName: " Zoé Essai ", whatsappPhone: "+33 6 00 00 00 00", mailAddress: " Compte.Essai@Example.com ", mailBrowser: "firefox")
        #expect(good.normalize() == nil)
        #expect(good.whatsappName == "Zoé Essai" && good.digits == "33600000000" && good.mailAddress == "compte.essai@example.com" && good.browser == .firefox)
        for bad in [TestAccounts(whatsappName: "Zoé", whatsappPhone: ""), TestAccounts(whatsappPhone: "+33 6 00 00 00 00"),
                    TestAccounts(whatsappName: "Zoé", whatsappPhone: "appelle-moi"), TestAccounts(mailAddress: "pas une adresse"),
                    TestAccounts(mailAddress: "a@b.fr, c@d.fr"), TestAccounts(mailBrowser: "whatsapp"), TestAccounts(whatsappName: "Zoé\nX", whatsappPhone: "0600000000")] {
            var copy = bad
            #expect(copy.normalize() != nil, "accepté à tort : \(bad)")
        }
        var empty = TestAccounts()
        #expect(empty.normalize() == nil && !empty.hasWhatsApp && !empty.hasMail)
        let s = store(); defer { try? FileManager.default.removeItem(at: s.url.deletingLastPathComponent()) }
        #expect(s.load() == TestAccounts())
        try s.save(good)
        #expect(s.load() == good)
        #expect((try FileManager.default.attributesOfItem(atPath: s.url.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let saved = try String(contentsOf: s.url, encoding: .utf8)
        #expect(!saved.lowercased().contains("password") && !saved.contains("mot de passe"))
    }

    @Test("banc : seul un compte d'essai exact est un destinataire d'essai (aucun autre destinataire caché, aucun sosie)")
    func onlyExactTestRecipients() {
        let accounts = TestAccounts(whatsappName: "Zoé Essai", whatsappPhone: "0600000000", mailAddress: "compte.essai@example.com", mailBrowser: "safari")
        #expect(accounts.isTestRecipient("Zoé Essai", app: "WhatsApp") && accounts.isTestRecipient("ZOE  essai", app: "WhatsApp"))
        #expect(!accounts.isTestRecipient("Zoé", app: "WhatsApp") && !accounts.isTestRecipient("Zoé Essai 2", app: "WhatsApp") && !accounts.isTestRecipient("", app: "WhatsApp"))
        #expect(accounts.isTestRecipient("compte.essai@example.com", app: "Safari"))
        #expect(accounts.isTestRecipient("Compte Essai <compte.essai@example.com>", app: "Safari"))
        #expect(accounts.isTestRecipient("compte.essai@example.com; Compte Essai <compte.essai@example.com>", app: "Safari"))
        // seulement dans le navigateur où le compte d'essai est connecté
        #expect(!accounts.isTestRecipient("compte.essai@example.com", app: "Chrome"))
        // un destinataire de plus, même sans adresse lisible, fait tout refuser
        #expect(!accounts.isTestRecipient("Maman, compte.essai@example.com", app: "Safari"))
        #expect(!accounts.isTestRecipient("compte.essai@example.com, Maman", app: "Safari"))
        #expect(!accounts.isTestRecipient("Maman <maman@exemple.fr>; compte.essai@example.com", app: "Safari"))
        #expect(!accounts.isTestRecipient("Maman compte.essai@example.com", app: "Safari"))
        #expect(!accounts.isTestRecipient("<compte.essai@example.com> Maman", app: "Safari"))
        #expect(!accounts.isTestRecipient("compte.essai@example.com, maman@exemple.fr", app: "Safari"))
        #expect(!accounts.isTestRecipient("notcompte.essai@example.com", app: "Safari"))
        #expect(!accounts.isTestRecipient("compte.essai@example.com.evil.fr", app: "Safari"))
        #expect(!accounts.isTestRecipient("VoiceAction Essai", app: "Safari"))
        #expect(!TestAccounts().isTestRecipient("", app: "WhatsApp") && !TestAccounts().isTestRecipient("x@y.fr", app: "Safari"))
    }

    @Test("banc : pendant le banc, la garde laisse partir vers un compte d'essai sans demander, et refuse tout autre destinataire")
    func gateDuringBench() async {
        let switches = ProtectedSwitchStore(service: "io.github.af2l.voiceaction.tests.banc.\(UUID().uuidString)"); defer { switches.erase() }
        var journal: [String] = []
        let gate = AppProtectedGate(switches: switches, presence: FixedPresence(answer: false), log: { journal.append($0) })
        var said: [String] = []
        gate.say = { said.append($0); return true }
        gate.hear = { _ in "oui" }
        gate.othersSounding = { false }
        gate.allowedRecipient = { _ in true }
        let accounts = TestAccounts(whatsappName: "Zoé Essai", whatsappPhone: "0600000000", mailAddress: "compte.essai@example.com")
        let toTest = ProtectedGestureRequest(families: [.send], app: "WhatsApp", window: "WhatsApp", control: "Envoyer", recipient: "Zoé Essai", text: "Essai du banc")
        let toOther = ProtectedGestureRequest(families: [.send], app: "WhatsApp", window: "WhatsApp", control: "Envoyer", recipient: "Maman", text: "Essai du banc")
        gate.benchRecipients = accounts
        // interrupteur éteint : même le banc ne peut rien envoyer
        #expect(await gate.authorizeByVoice(toTest) == false)
        #expect(switches.save([.send]))
        #expect(await gate.authorizeByVoice(toTest) && said.isEmpty)
        #expect(await gate.authorizeByVoice(toOther) == false && said.isEmpty)
        #expect(gate.voiceRefusal?.contains("seuls les comptes d'essai") == true)
        let call = ProtectedGestureRequest(families: [.call], app: "WhatsApp", window: "WhatsApp", control: "Appeler", recipient: "Zoé Essai", text: "x")
        #expect(await gate.authorizeByVoice(call) == false)
        // pendant le banc mais hors de son clic d'envoi : tout est refusé sans rien demander, compte d'essai compris
        gate.benchRecipients = nil
        gate.benchActive = true
        let testOutsideClick = await gate.authorizeByVoice(toTest)
        let otherOutsideClick = await gate.authorizeByVoice(toOther)
        #expect(!testOutsideClick && !otherOutsideClick && said.isEmpty)
        gate.benchActive = false
        // hors du banc : retour à la règle de la voix (la phrase est dite)
        #expect(await gate.authorizeByVoice(toOther) && said.count == 1)
        #expect(!journal.joined().contains("Zoé") && !journal.joined().contains("Maman"))
    }

    @Test("banc : les comptes d'essai ne sont ouverts dans la garde que le temps du clic d'envoi du banc")
    func benchWindowIsNarrow() async {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let gate = AppProtectedGate(switches: ProtectedSwitchStore(service: "io.github.af2l.voiceaction.tests.banc.fenetre.\(UUID().uuidString)"), presence: FixedPresence(answer: false))
        engine.protectedGate = gate
        let bench = LearningBench(adapter: engine.makeAssistantAdapter(), accounts: TestAccounts(whatsappName: "Zoé Essai", whatsappPhone: "0600000000"), gate: gate) { _ in }
        #expect(gate.benchRecipients == nil)
        // un passage sans tâche n'ouvre rien ; le clic d'envoi referme toujours derrière lui, même s'il échoue
        var activeDuring = false
        _ = await bench.run([.init(id: "sonde", title: "sonde") { _ in activeDuring = gate.benchActive && gate.benchRecipients == nil; return (true, "") }])
        #expect(activeDuring, "pendant le passage, le banc doit être actif mais les comptes d'essai fermés")
        #expect(gate.benchRecipients == nil && gate.benchActive == false)
        _ = await bench.benchSend(.whatsapp)
        #expect(gate.benchRecipients == nil)
        let source = try? String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("VoiceAction/Services/LearningBench.swift"), encoding: .utf8)
        #expect(source?.components(separatedBy: "benchRecipients = accounts").count == 2, "les comptes d'essai ne doivent s'ouvrir qu'à un seul endroit : le clic d'envoi")
    }

    @Test("banc : les tâches suivent les comptes réglés, et le rapport dit réussites, échecs et notes")
    func tasksAndReport() {
        let none = LearningBench.tasks(for: TestAccounts()).map(\.id)
        #expect(!none.contains("whatsapp-envoi") && !none.contains("mail-envoi"))
        let accounts = TestAccounts(whatsappName: "Zoé Essai", whatsappPhone: "0600000000", mailAddress: "compte.essai@example.com", mailBrowser: "chrome")
        let all = LearningBench.tasks(for: accounts).map(\.id)
        #expect(all.contains("whatsapp-envoi") && all.contains("mail-envoi") && all.contains("mail-reponse"))
        // Chrome connecté à plusieurs comptes : la boîte d'essai est désignée par son adresse
        let bench = LearningBench(adapter: ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in })).makeAssistantAdapter(), accounts: accounts, gate: nil) { _ in }
        #expect(bench.testInbox == "https://mail.google.com/mail/?authuser=compte.essai@example.com")
        var report = LearningBench.Report()
        report.outcomes = [.init(task: "Firefox : chercher sur Wikipédia", passed: true, detail: "article ouvert (titre vérifié)"),
                           .init(task: "WhatsApp : envoyer un message au contact d'essai", passed: false, detail: "clic sur Envoyer : failed : …")]
        report.notes = ["Mail d'essai pas réglé : tâche mail sautée."]
        let text = LearningBench.text(report)
        #expect(text.contains("1/2 tâches réussies") && text.contains("OK     Firefox") && text.contains("ÉCHEC  WhatsApp") && text.contains("Mail d'essai pas réglé"))
    }

    @MainActor @Test("banc : la rubrique Envois montre les comptes d'essai, et ils ne se règlent qu'à la main, sans mot de passe")
    func accountsInWindow() throws {
        let s = store(); defer { try? FileManager.default.removeItem(at: s.url.deletingLastPathComponent()) }
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts(), testAccounts: s)
        _ = controller.view
        controller.show(.sending)
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        func shown(_ text: String) -> Bool { all(NSTextField.self, controller.view).contains { $0.stringValue == text } }
        #expect(shown("WhatsApp d'essai") && shown("Mail d'essai") && shown(SettingsWindowController.testAccountsNote))
        #expect(controller.saveTestAccounts(TestAccounts(mailAddress: "pas une adresse")) != nil)
        #expect(!FileManager.default.fileExists(atPath: s.url.path))
        let sheet = controller.makeTestAccountsSheet()
        _ = sheet.view
        sheet.nameField.stringValue = "Zoé Essai"
        sheet.phoneField.stringValue = "+33 6 00 00 00 00"
        sheet.mailField.stringValue = "compte.essai@example.com"
        sheet.saveTapped()
        #expect(sheet.message.isHidden && s.load().hasWhatsApp && s.load().mailAddress == "compte.essai@example.com")
        #expect(shown("Zoé Essai · +33 6 00 00 00 00"))
        #expect(!engine.logLines.joined().contains("Zoé") && !engine.logLines.joined().contains("compte.essai"))
    }
}

@MainActor @Suite("Exploration autonome des sites les plus visités : sans compte, sans envoi, cookies refusés")
struct ExplorationTests {
    private func scene(_ controls: [DesktopControl]) -> DesktopScene {
        .init(revision: UUID(), bundleID: SupportedApplication.firefox.bundleID, windowTitle: "Accueil", controls: controls,
              windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900), windowIdentity: "w", documentIdentity: "d", focusedControlID: nil)
    }
    private func control(_ label: String, role: String = "AXLink", y: Double = 100, enabled: Bool = true, url: String = "https://www.lemonde.fr/rubrique") -> DesktopControl {
        .init(id: Int.random(in: 1...99999), role: role, label: label, value: "", actions: ["AXPress"], editable: false, enabled: enabled,
              url: role == "AXLink" ? url : "", frame: CGRect(x: 100, y: y, width: 120, height: 30))
    }

    @Test("exploration : jamais se connecter, s'inscrire, accepter, acheter, envoyer, télécharger ; les liens ordinaires oui")
    func onlySafeControls() {
        let page = scene([.init(id: 1, role: "AXWebArea", label: "Le Monde", value: "", actions: [], editable: false, enabled: true, url: "https://www.lemonde.fr/")])
        for never in ["Se connecter", "S'inscrire", "Créer un compte", "Ajouter au panier", "Tout accepter", "J'accepte", "Télécharger l'application",
                      "Envoyer", "Payer", "Publier", "Déposer une annonce", "Réserver", "S'abonner", "Mon compte", "Sign in", "Accept all", "Supprimer"] {
            #expect(!LearningBench.explorable(control(never), in: page), "touché à tort : \(never)")
            #expect(!LearningBench.explorable(control(never, role: "AXButton"), in: page), "touché à tort : \(never)")
        }
        for fine in ["Actualités", "Vidéos", "Images", "Sport", "Culture", "Voir plus", "Plan du site", "Aide"] {
            #expect(LearningBench.explorable(control(fine), in: page), "refusé à tort : \(fine)")
            // revue de sécurité du 04/12 : un BOUTON n'est jamais suivi, même avec un nom anodin (« J'aime » agit sur un compte)
            #expect(!LearningBench.explorable(control(fine, role: "AXButton"), in: page), "bouton suivi à tort : \(fine)")
        }
        #expect(!LearningBench.explorable(control("J'aime", role: "AXButton"), in: page))
        // un lien qui sort du site, ou sans adresse lisible, n'est pas suivi ; un sous-domaine du même site, oui
        #expect(!LearningBench.explorable(control("Partenaire", url: "https://www.exemple-pub.com/x"), in: page))
        #expect(!LearningBench.explorable(control("Script", url: "javascript:void(0)"), in: page))
        #expect(!LearningBench.explorable(control("Sans adresse", url: ""), in: page))
        #expect(!LearningBench.explorable(control("S'abonner", url: "https://abonnes.lemonde.fr/"), in: page))
        #expect(LearningBench.explorable(control("Jeux", url: "https://jeux.lemonde.fr/"), in: page))
        #expect(LearningBench.siteDomain("www.service-public.fr") == "service-public.fr" && LearningBench.siteDomain("www.bbc.co.uk") == "bbc.co.uk")
        // un nom sûr qui désigne AUSSI un bouton (ou un lien vers un autre site) : pas de clic, le pilote choisit par le nom
        let sport = control("Sport")
        let twin = scene([.init(id: 1, role: "AXWebArea", label: "Le Monde", value: "", actions: [], editable: false, enabled: true, url: "https://www.lemonde.fr/"),
                          sport, control("Sport", role: "AXButton")])
        #expect(LearningBench.explorable(sport, in: twin) && !LearningBench.uniquelySafe(sport, in: twin, site: "www.lemonde.fr"))
        let alone = scene([.init(id: 1, role: "AXWebArea", label: "Le Monde", value: "", actions: [], editable: false, enabled: true, url: "https://www.lemonde.fr/"), sport])
        #expect(LearningBench.uniquelySafe(sport, in: alone, site: "www.lemonde.fr"))
        // ni champ, ni case à cocher, ni contrôle grisé, hors de la fenêtre, sans lettre ou trop long
        #expect(!LearningBench.explorable(control("Recherche", role: "AXTextField"), in: page))
        #expect(!LearningBench.explorable(control("Me prévenir", role: "AXCheckBox"), in: page))
        #expect(!LearningBench.explorable(control("Sport", enabled: false), in: page))
        #expect(!LearningBench.explorable(control("Sport", y: 5000), in: page))
        #expect(!LearningBench.explorable(control("→"), in: page))
        #expect(!LearningBench.explorable(control(String(repeating: "Titre très long ", count: 5)), in: page))
        // « Envoyer » invisible (U+200E) ou en majuscules reste interdit
        #expect(!LearningBench.explorable(control("\u{200E}ENVOYER"), in: page))
    }

    @Test("exploration : la fenêtre privée de Firefox se reconnaît sur example.com seulement, jamais au titre d'une autre page")
    func firefoxPrivateTitle() {
        #expect(LearningBench.firefoxPrivateTitle("Example Domain — Navigation privée de Mozilla Firefox"))
        #expect(LearningBench.firefoxPrivateTitle("Example Domain — Mozilla Firefox Private Browsing"))
        #expect(!LearningBench.firefoxPrivateTitle("Example Domain"))
        #expect(!LearningBench.firefoxPrivateTitle("Example Domain — Mozilla Firefox"))
        // une page qui imite la marque dans son titre ne passe pas
        #expect(!LearningBench.firefoxPrivateTitle("Navigation privée — Le Monde"))
        #expect(!LearningBench.firefoxPrivateTitle("Example Domain — Navigation privée — piège"))
        #expect(!LearningBench.firefoxPrivateTitle("Example Domain piégé — Navigation privée"))
    }

    @Test("exploration : une bannière de cookies se ferme par le refus, jamais par l'acceptation")
    func cookiesAreRefused() {
        for refusal in ["Tout refuser", "Continuer sans accepter", "Refuser", "Reject all", "Refuser tout"] {
            #expect(LearningBench.cookieRefusals.contains(LearningBench.words(refusal)), "refus non reconnu : \(refusal)")
        }
        for acceptance in ["Tout accepter", "Accepter", "Accept all", "J'accepte", "OK"] {
            #expect(!LearningBench.cookieRefusals.contains(LearningBench.words(acceptance)), "acceptation prise pour un refus : \(acceptance)")
        }
    }

    @Test("exploration : seize sites parmi les plus visités, en https, aucun qui exige un compte pour être parcouru")
    func sites() {
        let sites = LearningBench.explorationSites
        #expect(sites.count == 16 && Set(sites.map(\.name)).count == 16)
        #expect(sites.allSatisfy { URL(string: $0.url)?.scheme == "https" })
        #expect(sites.first?.name == "Google" && sites.dropFirst().first?.name == "YouTube")
        #expect(!sites.contains { ["facebook", "instagram", "x.com", "linkedin", "tiktok"].contains(where: $0.url.contains) })
        // « Ajouter au panier » n'est essayé que par la tâche Amazon, en fenêtre privée ; « Passer la commande » jamais
        #expect(!LearningBench.explorable(.init(id: 1, role: "AXLink", label: "Passer la commande", value: "", actions: [], editable: false, enabled: true, url: "https://www.amazon.fr/checkout"),
                                          in: scene([]), site: "www.amazon.fr"))
    }
}

// MARK: - Corrections après l'exploration de WhatsApp (04/12/2026, « Vas-y, corrige tout »)

/// Une fenêtre WhatsApp d'essai, formes du relevé réel : deux champs « Rechercher », une bulle d'emoji qui s'ouvre par-dessus.
@MainActor
private final class ExploredWhatsApp {
    var emojiOpen = false
    var values: [Int: String] = [:]
    var keys: [CGKeyCode] = []
    var written: [(String, Int)] = []
    var clicks: [Int] = []
    var precedentX = 20.0
    func scene() -> DesktopScene {
        func control(_ id: Int, _ role: String, _ label: String, x: Double, y: Double) -> DesktopControl {
            .init(id: id, role: role, label: label, value: values[id] ?? "", actions: role == "AXButton" ? ["AXPress"] : [], editable: role == "AXTextField",
                  enabled: true, frame: CGRect(x: x, y: y, width: 120, height: 30))
        }
        let controls: [DesktopControl] = emojiOpen ? [
            control(40, "AXTextField", "\u{200E}Rechercher avec du texte ou un emoji", x: 800, y: 500),
            control(41, "AXButton", "\u{200E}Récents", x: 700, y: 700), control(42, "AXButton", "\u{200E}Animaux et nature", x: 760, y: 700),
            control(43, "AXButton", "\u{200E}Objets", x: 820, y: 700), control(44, "AXButton", "\u{200E}Drapeaux", x: 880, y: 700),
        ] : [
            control(1, "AXButton", "Précédent", x: precedentX, y: 20),
            control(2, "AXTextField", "\u{200E}Rechercher", x: 500, y: 60), control(3, "AXTextField", "\u{200E}Rechercher", x: 900, y: 60),
            control(4, "AXButton", "\u{200E}Sélecteur d’emoji", x: 1000, y: 820), control(5, "AXButton", "\u{200E}Vous", x: 20, y: 820),
            control(6, "AXTextArea", "\u{200E}Saisissez un message", x: 400, y: 820),
        ]
        return .init(revision: UUID(), bundleID: SupportedApplication.whatsapp.bundleID, windowTitle: "\u{200E}WhatsApp", controls: controls,
                     windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
    }
    func pilot() -> ApplicationMission {
        let mission = ApplicationMission(sceneProvider: { _ in self.scene() },
                                         controlActivator: { item, _ in self.clicks.append(item.id); if item.id == 4 { self.emojiOpen = true } },
                                         fieldFocuser: { _, _ in }, textWriter: { text, item, _ in self.written.append((text, item.id)); self.values[item.id] = text })
        mission.keyPresser = { code in self.keys.append(code); if code == 53 { self.emojiOpen = false } }
        return mission
    }
}

@MainActor @Suite("Corrections après l'exploration de WhatsApp : Échap, panneau ouvert, champ et cible désignés", .serialized)
struct ExplorationFixesTests {
    @Test("correction : « ferme le menu » envoie Échap et rien d'autre ; une bulle se referme, sinon rien à fermer (pas de pause)")
    func escapeClosesTheBubble() async throws {
        #expect(ApplicationCommandParser.plan("Dans WhatsApp, ferme le menu", current: nil) == [.init(app: .whatsapp, operation: .dismiss)])
        #expect(ApplicationCommandParser.plan("Dans WhatsApp, appuie sur échap", current: nil) == [.init(app: .whatsapp, operation: .dismiss)])
        #expect(try AssistantActionDecoder.command(.object(["app": .string("whatsapp"), "action": .string("dismiss")])) == .init(app: .whatsapp, operation: .dismiss))
        #expect(AssistantActionDecoder.actions.contains("dismiss"))
        let server = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("plugins/voiceaction/server.py"), encoding: .utf8)
        #expect(server.contains("\"dismiss\""))
        let app = ExploredWhatsApp()
        app.emojiOpen = true
        let proof = try await app.pilot().run(.init(app: .whatsapp, operation: .dismiss), progress: { _ in })
        #expect(app.keys == [53] && !app.emojiOpen && proof.facts["effect"] == "dismissed")
        // 2e passage réel : rien d'ouvert (le champ du message se voit) → Échap n'est pas envoyé, la discussion reste ouverte
        let nothing = try await app.pilot().run(.init(app: .whatsapp, operation: .dismiss), progress: { _ in })
        #expect(app.keys == [53] && nothing.facts["effect"] == "nothing_to_close")
        #expect(app.clicks.isEmpty && app.written.isEmpty)
    }

    @Test("correction : une bulle ou un panneau qui s'ouvre par-dessus est un effet prouvé ; un petit changement ne l'est pas")
    func panelOpenedIsAnEffect() {
        let app = ExploredWhatsApp()
        let before = app.scene()
        let button = before.controls.first { $0.id == 4 }!
        app.emojiOpen = true
        #expect(ApplicationClickLearningEvidence.prove(item: button, before: before, after: app.scene()) == "panel_opened")
        // la bulle ne s'ouvre pas : pas de preuve
        #expect(ApplicationClickLearningEvidence.prove(item: button, before: before, after: before) == nil)
        // 2e passage réel : la barre des menus du Mac, lue dans les deux scènes, ne compte pas
        let menus = ["Pomme", "WhatsApp", "Fichier", "Édition", "Affichage", "Fenêtre", "Aide", "Discussion", "Format"].enumerated().map { i, name in
            DesktopControl(id: 900 + i, role: "AXMenuBarItem", label: name, value: "", actions: ["AXPress"], editable: false, enabled: true)
        }
        app.emojiOpen = false
        let withMenus = DesktopScene(revision: UUID(), bundleID: before.bundleID, windowTitle: before.windowTitle, controls: menus + app.scene().controls,
                                     windowFrame: before.windowFrame, windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
        app.emojiOpen = true
        let openWithMenus = DesktopScene(revision: UUID(), bundleID: before.bundleID, windowTitle: before.windowTitle, controls: menus + app.scene().controls,
                                         windowFrame: before.windowFrame, windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
        #expect(ApplicationClickLearningEvidence.prove(item: button, before: withMenus, after: openWithMenus) == "panel_opened")
        // une autre fenêtre de la même app devient active (Réglages) : effet prouvé
        let settings = DesktopScene(revision: UUID(), bundleID: before.bundleID, windowTitle: "", controls: menus + [
            .init(id: 70, role: "AXButton", label: "fermer", value: "", actions: ["AXPress"], editable: false, enabled: true),
            .init(id: 71, role: "AXButton", label: "\u{200E}Compte", value: "", actions: ["AXPress"], editable: false, enabled: true),
            .init(id: 72, role: "AXButton", label: "\u{200E}Confidentialité", value: "", actions: ["AXPress"], editable: false, enabled: true),
            .init(id: 73, role: "AXButton", label: "\u{200E}Notifications", value: "", actions: ["AXPress"], editable: false, enabled: true),
        ], windowFrame: before.windowFrame, windowIdentity: "reglages", documentIdentity: "", focusedControlID: nil)
        let vous = withMenus.controls.first { $0.id == 5 }!
        #expect(["panel_opened", "window_opened"].contains(ApplicationClickLearningEvidence.prove(item: vous, before: withMenus, after: settings) ?? ""))
    }

    @Test("correction : un texte écrit dans un champ qui a bougé (recherche WhatsApp) est relu s'il n'y a qu'un candidat")
    func writtenFieldMoved() {
        let field = DesktopControl(id: 2, role: "AXTextField", label: "\u{200E}Rechercher", value: "", actions: [], editable: true, enabled: true, frame: CGRect(x: 500, y: 60, width: 300, height: 30))
        func scene(_ controls: [DesktopControl]) -> DesktopScene {
            .init(revision: UUID(), bundleID: SupportedApplication.whatsapp.bundleID, windowTitle: "WhatsApp", controls: controls,
                  windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
        }
        var moved = field; moved.frame = CGRect(x: 500, y: 60, width: 220, height: 30)
        let typed = DesktopControl(id: 2, role: moved.role, label: moved.label, value: "Test", actions: [], editable: true, enabled: true, frame: moved.frame)
        #expect(ApplicationMission.writtenField(field, text: "Test", in: scene([typed]))?.id == 2)
        // le champ a bougé mais ne contient pas le texte : non
        #expect(ApplicationMission.writtenField(field, text: "Test", in: scene([moved])) == nil)
        // deux champs de même nom qui ont bougé : on ne devine pas
        var twin = typed; twin = DesktopControl(id: 3, role: typed.role, label: typed.label, value: "Test", actions: [], editable: true, enabled: true, frame: CGRect(x: 900, y: 60, width: 220, height: 30))
        #expect(ApplicationMission.writtenField(field, text: "Test", in: scene([typed, twin])) == nil)
    }

    @Test("correction : un champ désigné par son numéro est visé exactement, même si un autre porte le même nom")
    func fillByNumber() async throws {
        let app = ExploredWhatsApp()
        let mission = app.pilot()
        let second = app.scene().controls.first { $0.id == 3 }!
        // par le nom seul : ambiguïté, rien n'est écrit (comportement voulu)
        do { _ = try await mission.run(.init(app: .whatsapp, operation: .fill(label: "\u{200E}Rechercher", text: "Test")), progress: { _ in }); Issue.record("écrit à tort") } catch {}
        #expect(app.written.isEmpty)
        // désigné par son numéro : le bon champ
        mission.pin(.whatsapp, label: second.label, reference: ApplicationControlReference(second))
        _ = try await mission.run(.init(app: .whatsapp, operation: .fill(label: second.label, text: "Test")), progress: { _ in })
        #expect(app.written.count == 1 && app.written[0].0 == "Test" && app.written[0].1 == 3)
    }

    @Test("correction : une cible désignée qui a seulement bougé est retrouvée si elle reste unique ; sinon, rien")
    func movedTargetStillUnique() {
        let app = ExploredWhatsApp()
        let precedent = app.scene().controls.first { $0.id == 1 }!
        let pin = ApplicationControlReference(precedent)
        app.precedentX = 60   // « Précédent » a bougé de 40 points
        #expect(ApplicationMission.pinnedMatches(pin, label: "Précédent", in: app.scene()).map(\.id) == [1])
        // deux « Rechercher » : un nom en double n'est jamais deviné
        let search = app.scene().controls.first { $0.id == 2 }!
        var moved = ApplicationControlReference(search)
        moved = ApplicationControlReference(.init(id: 2, role: search.role, label: search.label, value: "", actions: [], editable: true, enabled: true,
                                                  frame: CGRect(x: 1, y: 1, width: 1, height: 1)))
        #expect(ApplicationMission.pinnedMatches(moved, label: search.label, in: app.scene()).count == 2)
    }
}

// MARK: - Apprentissage : campagnes, cibles ajoutées, fiches (demande d'Alex du 04/12/2026)

@MainActor @Suite("Apprentissage : catalogue, choix intelligent, cibles ajoutées, fiches", .serialized)
struct LearningCampaignTests {
    private let apps = [MacApp(name: "Notes", bundleID: "com.apple.Notes", url: URL(fileURLWithPath: "/System/Applications/Notes.app")),
                        MacApp(name: "Finder", bundleID: "com.apple.finder", url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")),
                        MacApp(name: "Calculette", bundleID: "com.apple.calculator", url: URL(fileURLWithPath: "/System/Applications/Calculator.app"))]
    private func store() -> LearningStore {
        LearningStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-apprentissage-\(UUID().uuidString)"))
    }
    private func fiche(_ target: LearningTarget, hoursAgo: Double) -> LearningFiche {
        LearningFiche(targetID: target.id, name: target.name, kind: target.kind, category: target.category, exploredAt: Date().addingTimeInterval(-hoursAgo * 3600), seconds: 30)
    }

    @Test("apprentissage : un catalogue de sites sûrs par catégorie, et les apps d'Apple de ce Mac")
    func catalog() {
        for category in LearningCategory.allCases where category != .macApps {
            #expect(category.sites.count >= 2, "\(category.title) : trop peu de sites")
            #expect(category.sites.allSatisfy { URL(string: $0.url)?.scheme == "https" })
        }
        let all = LearningCatalog.builtIn(installed: apps)
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(all.filter { $0.kind == .app }.map(\.address) == ["com.apple.finder", "com.apple.Notes", "com.apple.calculator"])
        #expect(!all.contains { ["facebook", "instagram", "x.com", "linkedin"].contains(where: $0.address.contains) })
    }

    @Test("apprentissage : le choix intelligent prend d'abord le jamais exploré, puis le plus ancien, le récent en dernier")
    func smartChoice() {
        let targets = LearningCatalog.builtIn(installed: apps)
        let news = targets.filter { $0.category == .news }
        #expect(LearningCatalog.chooseCampaign(category: .news, count: 3, among: targets, fiches: [:]).map(\.id) == news.prefix(3).map(\.id))
        var fiches: [String: LearningFiche] = [:]
        for (index, target) in news.enumerated() { fiches[target.id] = fiche(target, hoursAgo: Double(index + 1) * 10) }
        fiches.removeValue(forKey: news[4].id)                     // un site jamais exploré
        fiches[news[0].id] = fiche(news[0], hoursAgo: 1)            // exploré il y a une heure : en dernier
        let chosen = LearningCatalog.chooseCampaign(category: .news, count: 5, among: targets, fiches: fiches).map(\.id)
        #expect(chosen == [news[4].id, news[3].id, news[2].id, news[1].id, news[0].id])
        #expect(LearningCatalog.chooseCampaign(category: .news, count: 1, among: targets, fiches: fiches).map(\.id) == [news[4].id])
        // « comme celui-ci » : même catégorie, sans lui
        let similar = LearningCatalog.similar(to: news[4], count: 2, among: targets, fiches: fiches)
        #expect(similar.count == 2 && !similar.contains { $0.id == news[4].id } && similar.allSatisfy { $0.category == .news })
        #expect(LearningCatalog.chooseCampaign(category: .macApps, count: 10, among: targets, fiches: [:]).count == 3)
    }

    @Test("apprentissage : on ajoute un site par son adresse (https seulement) ou une app par son nom")
    func parseEntries() {
        if case .success(let site) = LearningCatalog.parse(" lemonde.fr ", category: .news, installed: apps) {
            #expect(site.kind == .site && site.address == "https://lemonde.fr" && site.id == "site:lemonde.fr" && site.addedByUser && site.category == .news)
        } else { Issue.record("adresse refusée à tort") }
        if case .success(let app) = LearningCatalog.parse("notes", category: .news, installed: apps) {
            #expect(app.kind == .app && app.address == "com.apple.Notes" && app.category == .macApps)
        } else { Issue.record("app refusée à tort") }
        #expect(LearningCatalog.parse("http://lemonde.fr", category: .news, installed: apps) == .failure(.notHTTPS))
        #expect(LearningCatalog.parse("App inconnue", category: .news, installed: apps) == .failure(.appNotFound))
        #expect(LearningCatalog.parse("   ", category: .news, installed: apps) == .failure(.empty))
        #expect(LearningCatalog.parse("https://moi:secret@exemple.fr", category: .news, installed: apps) == .failure(.invalid))
    }

    @Test("apprentissage : cibles et fiches rangées en privé ; la fiche dit tout ce qui a été détecté")
    func storeAndFiche() throws {
        let s = store(); defer { try? FileManager.default.removeItem(at: s.folder) }
        guard case .success(let target) = LearningCatalog.parse("lemonde.fr", category: .news, installed: apps) else { Issue.record("cible"); return }
        try s.saveUserTargets([target])
        #expect(s.userTargets() == [target])
        var fiche = LearningFiche(targetID: "app:com.apple.Notes", name: "Notes", kind: .app, category: .macApps, exploredAt: Date(), seconds: 42)
        fiche.commands = [.init(menu: "Fichier", name: "Nouvelle note", enabled: true, shortcut: "⌘N"), .init(menu: "Fichier", name: "Imprimer…", enabled: false, shortcut: "⌘P")]
        fiche.screens = ["onglet « Notes »"]; fiche.succeeded = ["ouvrir l'onglet « Notes »"]; fiche.failed = ["onglet « Partagé » : rien n'a changé"]
        let text = try s.save(fiche)
        #expect(s.fiche(for: fiche.targetID) == fiche && fiche.featureCount == 4)
        let written = try String(contentsOf: text, encoding: .utf8)
        #expect(written.contains("4 fonctionnalités détectées") && written.contains("• Nouvelle note  (⌘N)") && written.contains("— grisée ici") && written.contains("✗ onglet"))
        for file in [text, s.folder.appendingPathComponent("cibles.json")] {
            #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        }
        // la fiche d'un site, d'après les lignes de l'exploration
        let site = LearningCampaign.siteFiche(target, started: Date(), seconds: 60, opened: true,
                                              lines: ["  ouvert : « Le Monde »", "  cookies : « Tout refuser » cliqué", "  ✓ « Sport »", "  ✗ « Jeux » : failed : …"],
                                              discovered: ["page « Sport - Le Monde »"])
        #expect(site.succeeded == ["refuser les cookies", "suivre le lien « Sport »"] && site.failed == ["lien « Jeux » : failed : …"] && site.screens.count == 1)
    }

    @Test("apprentissage : raccourcis des menus écrits comme macOS ; seuls les onglets et la barre latérale sont cliquables")
    func appExplorerRules() {
        #expect(MacAppExplorer.shortcut(char: "n", modifiers: 0) == "⌘N")
        #expect(MacAppExplorer.shortcut(char: "S", modifiers: 1) == "⇧⌘S")
        #expect(MacAppExplorer.shortcut(char: "Q", modifiers: 8) == "Q")
        #expect(MacAppExplorer.shortcut(char: nil, modifiers: 0) == "")
        func control(_ id: Int, _ role: String, _ label: String, subrole: String = "", x: Double = 600, outline: Bool = false) -> DesktopControl {
            var c = DesktopControl(id: id, role: role, label: label, value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: x, y: 100, width: 100, height: 20))
            c.subrole = subrole
            if outline { c.collectionPath = ["9|AXOutline|Barre latérale"] }
            return c
        }
        let scene = DesktopScene(revision: UUID(), bundleID: "com.apple.Notes", windowTitle: "Notes", controls: [
            control(1, "AXTab", "Notes"), control(2, "AXRadioButton", "Partagé", subrole: "AXTabButton"),
            control(3, "AXRadioButton", "Sombre"), control(4, "AXButton", "Nouvelle note"), control(5, "AXTab", "Supprimer"),
            control(6, "AXRow", "Dossier perso", x: 50, outline: true), control(7, "AXRow", "Note de droite", x: 900, outline: true), control(8, "AXRow", "Ligne libre", x: 50),
        ], windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 800), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
        #expect(MacAppExplorer.tabs(in: scene).map(\.id) == [1, 2])
        #expect(MacAppExplorer.sidebarRows(in: scene).map(\.id) == [6])
        #expect(MacAppExplorer.windowSummary(scene).hasPrefix("Fenêtre lue : 1 boutons"))
        // les menus d'une vraie app se lisent sans rien ouvrir (seulement si l'app de test a l'accessibilité)
        if AXIsProcessTrusted(), let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            #expect(MacAppExplorer.menuCommands(pid: finder.processIdentifier).count > 20)
        }
    }

    @Test("apprentissage : la rubrique propose une campagne, l'ajout d'une cible, et montre ce qui a été ajouté")
    func learningSection() {
        let s = store(); defer { try? FileManager.default.removeItem(at: s.folder) }
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts(), learning: s)
        controller.installedMacApps = apps
        _ = controller.view
        controller.show(.learning)
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        func texts() -> [String] { all(NSTextField.self, controller.view).map(\.stringValue) }
        let buttons = all(NSButton.self, controller.view)
        #expect(buttons.contains { $0.identifier?.rawValue == "campagne-lancer" } && buttons.contains { $0.identifier?.rawValue == "apprentissage-ajouter" })
        #expect(texts().contains(SettingsWindowController.learningNote) && texts().contains("Rien d'exploré pour l'instant"))
        #expect(texts().contains { $0.hasPrefix("D'abord ce qui n'a jamais été exploré, puis le plus ancien : ") })
        // déjà proposé par le catalogue : pas deux fois
        #expect(controller.addLearningTarget("lemonde.fr", category: .news) == LearningEntryError.duplicate.message)
        #expect(controller.addLearningTarget("lequipe.fr", category: .news) == nil)
        #expect(controller.addLearningTarget("lequipe.fr", category: .news) == LearningEntryError.duplicate.message)
        #expect(controller.addLearningTarget("http://exemple.fr", category: .news) == LearningEntryError.notHTTPS.message)
        #expect(s.userTargets().map(\.id) == ["site:lequipe.fr"])
        #expect(texts().contains("lequipe.fr") && all(NSButton.self, controller.view).contains { $0.identifier?.rawValue == "apprentissage-retirer" })
        if let remove = all(NSButton.self, controller.view).first(where: { $0.identifier?.rawValue == "apprentissage-retirer" }) { controller.removeLearningTargetTapped(remove) }
        #expect(s.userTargets().isEmpty)
    }

    @Test("apprentissage : image de la rubrique avec deux fiches d'exemple, pour l'aperçu")
    func learningPreview() throws {
        let s = store(); defer { try? FileManager.default.removeItem(at: s.folder) }
        var notes = LearningFiche(targetID: "app:com.apple.Notes", name: "Notes", kind: .app, category: .macApps, exploredAt: Date().addingTimeInterval(-600), seconds: 31)
        notes.commands = (1...46).map { .init(menu: "Fichier", name: "Commande \($0)", enabled: true, shortcut: "") }
        notes.screens = ["onglet « Notes »", "ligne 1 de la barre latérale"]; notes.succeeded = ["ouvrir l'onglet « Notes »", "ouvrir la ligne 1 de la barre latérale"]
        try s.save(notes)
        guard let monde = LearningCatalog.builtIn(installed: apps).first(where: { $0.id == "site:lemonde.fr" }) else { Issue.record("Le Monde absent"); return }
        var site = LearningCampaign.siteFiche(monde, started: Date().addingTimeInterval(-3600), seconds: 58, opened: true,
                                              lines: ["  cookies : « Tout refuser » cliqué", "  ✓ « International »", "  ✓ « Économie »", "  ✗ « Jeux » : failed : …"],
                                              discovered: ["page « International »", "page « Économie »"])
        site.screens += ["page « Culture »"]
        try s.save(site)
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let actions = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: actions.folder) }
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts(), learning: s, actions: actions)
        controller.installedMacApps = apps
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 1100), styleMask: [.titled], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .aqua)
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 900, height: 1100))
        controller.show(.learning)
        controller.view.layoutSubtreeIfNeeded()
        let view = controller.view
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("apprentissage.png"))
        try Data(notes.text().utf8).write(to: folder.appendingPathComponent("fiche-exemple.txt"))
        func texts(_ root: NSView) -> [String] { root.subviews.flatMap { ($0 as? NSTextField).map { [$0.stringValue] } ?? texts($0) } }
        #expect(texts(view).contains { $0.contains("50 fonctionnalités détectées") })
    }
}


// MARK: - D33 : la liste des actions possibles par app et par site

@MainActor @Suite("Liste des actions possibles (D33) : format v1, retrait à la main, preuves", .serialized)
struct ActionListTests {
    static func temporaryStore() -> ActionListStore {
        ActionListStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-actions-\(UUID().uuidString)", isDirectory: true))
    }
    static let slug = ActionListStore.slug(bundle: "net.whatsapp.WhatsApp")
    static func whatsappFile(_ actions: [PossibleAction]) -> ActionListFile {
        ActionListFile(app: .init(nom: "WhatsApp", bundle: "net.whatsapp.WhatsApp", adresse: nil), miseAJour: Date(), actions: actions)
    }

    @Test("sous les tests, personne ne reçoit les vraies listes sans les demander : ni le magasin par défaut, ni la porte")
    func neverTheRealListsUnderTests() {
        let real = ActionListStore.realFolder.standardizedFileURL.path
        #expect(ActionListStore().folder.standardizedFileURL.path != real)
        let door = AssistantCoordinator(adapter: AssistantV2Tests.Engine([]).adapter())
        #expect(door.actionLists.folder.standardizedFileURL.path != real)
    }

    @Test("Format v1 : les clés lues par Ana, un fichier privé par app, et l'index")
    func format() throws {
        let store = Self.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let action = PossibleAction(id: "ouvrir-discussion", nom: "ouvrir la discussion de quelqu'un", parametres: ["personne"],
                                    etapes: [.init(action: "fill", cible: .init(nom: "Rechercher", role: "AXTextField"), texte: "{personne}", expect: ["text_visible": "{personne}"])],
                                    reussites: 2, derniereReussite: Date(timeIntervalSince1970: 1_796_000_000), source: .recette)
        #expect(action.etat == .sure)
        try store.save(Self.whatsappFile([action]), as: Self.slug)
        #expect(Self.slug == "app-net-whatsapp-whatsapp")
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.url(Self.slug))) as? [String: Any])
        #expect(json["version"] as? Int == 1)
        #expect((json["app"] as? [String: Any])?["bundle"] as? String == "net.whatsapp.WhatsApp")
        #expect(json["mis_a_jour"] is String)
        let first = try #require((json["actions"] as? [[String: Any]])?.first)
        #expect(Set(first.keys) == ["id", "nom", "etat", "parametres", "etapes", "reussites", "echecs", "derniere_reussite", "source"])
        #expect(first["etat"] as? String == "sure" && first["source"] as? String == "recette")
        #expect((first["derniere_reussite"] as? String)?.hasPrefix("2026-") == true)
        let step = try #require((first["etapes"] as? [[String: Any]])?.first)
        #expect((step["cible"] as? [String: Any])?["nom"] as? String == "Rechercher")
        #expect((step["expect"] as? [String: String])?["text_visible"] == "{personne}")
        let mode = try FileManager.default.attributesOfItem(atPath: store.url(Self.slug).path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let index = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.indexURL)) as? [String: Any])
        let app = try #require((index["apps"] as? [[String: Any]])?.first)
        #expect(app["slug"] as? String == Self.slug && app["sures"] as? Int == 1 && app["a_confirmer"] as? Int == 0)
        #expect(store.load(Self.slug)?.actions.first?.id == "ouvrir-discussion")
        #expect(store.lists().map(\.slug) == [Self.slug])
    }

    @Test("Retirée à la main : écartée, même après une réussite ; remise, elle redevient sûre")
    func removedByHand() throws {
        let store = Self.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let action = PossibleAction(id: "geste-actus", nom: "aller dans « Actus »", etapes: [.init(action: "click", cible: .init(nom: "Actus", role: "AXStaticText"))],
                                    reussites: 3, source: .memoire)
        try store.save(Self.whatsappFile([action]), as: Self.slug)
        #expect(try store.setRemoved(true, id: "geste-actus", in: Self.slug)?.etat == .ecartee)
        #expect(try store.record(success: true, id: "geste-actus", in: Self.slug)?.etat == .ecartee)
        let back = try store.setRemoved(false, id: "geste-actus", in: Self.slug)
        #expect(back?.etat == .sure && back?.reussites == 4 && back?.retireeALaMain == nil)
    }

    @Test("Deux échecs de plus que de réussites : écartée ; une action protégée le reste, réussites ou pas")
    func failures() throws {
        let store = Self.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let plain = PossibleAction(id: "fermer-menu", nom: "fermer le menu", etapes: [.init(action: "dismiss")], source: .recette)
        let send = PossibleAction(id: "envoyer-message", nom: "envoyer un message", famille: "envoyer",
                                  etapes: [.init(action: "click", cible: .init(nom: "Envoyer", role: "AXButton"))], source: .recette)
        #expect(plain.etat == .aConfirmer && send.etat == .protegee)
        try store.save(Self.whatsappFile([plain, send]), as: Self.slug)
        #expect(try store.record(success: false, id: "fermer-menu", in: Self.slug)?.etat == .aConfirmer)
        #expect(try store.record(success: false, id: "fermer-menu", in: Self.slug)?.etat == .ecartee)
        #expect(try store.record(success: true, id: "fermer-menu", in: Self.slug)?.etat == .sure)
        #expect(try store.record(success: true, id: "envoyer-message", in: Self.slug)?.etat == .protegee)
    }

    @Test("Un nom de liste venu de la porte n'est jamais un chemin")
    func slugs() {
        #expect(ActionListStore.isValidSlug("app-net-whatsapp-whatsapp") && ActionListStore.isValidSlug("site-lemonde-fr"))
        for bad in ["../secret", "a/b", "index", "", "App", "a b", String(repeating: "a", count: 121)] { #expect(!ActionListStore.isValidSlug(bad), "\(bad)") }
        #expect(Self.temporaryStore().load("../../../etc/passwd") == nil)
    }

    @Test("Un nom de la liste des contacts se repère en mots entiers, accents et majuscules ignorés")
    func mentioned() {
        let list = AllowedContacts(text: "# en-tête\nPersonne Fictive\nÉlodie\n")
        #expect(list.mentioned(in: "ouvrir la discussion de personne FICTIVE"))
        #expect(list.mentioned(in: "écrire à elodie"))
        #expect(!list.mentioned(in: "ouvrir le personnel"))
        #expect(!list.mentioned(in: "ouvrir les réglages"))
    }
}

@MainActor @Suite("Liste des actions : remplissage depuis les recettes, la mémoire, les menus et les explorations", .serialized)
struct ActionListBuilderTests {
    let whatsapp = LearningTarget.app(MacApp(name: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", url: URL(fileURLWithPath: "/Applications/WhatsApp.app")))
    func click(_ label: String, role: String = "AXStaticText", effect: String = "selected", successes: Int = 1, usable: Bool = true,
               bundle: String = "net.whatsapp.WhatsApp") -> LearnedClick {
        LearnedClick(bundle: bundle, label: label, role: role, effect: effect, successes: successes, failures: 0, usable: usable, updated: Date())
    }

    @Test("Recettes de WhatsApp : libellés relevés, à confirmer ; envoyer et appeler protégés")
    func recipes() {
        let list = ActionListBuilder.whatsappRecipes()
        let byID = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        #expect(Set(byID.keys) == ["chercher-discussion", "ouvrir-discussion", "ecrire-message", "envoyer-message", "appel-vocal", "appel-video", "fermer-menu"])
        #expect(byID["envoyer-message"]?.etat == .protegee && byID["envoyer-message"]?.famille == "envoyer")
        #expect(byID["appel-vocal"]?.famille == "appeler" && byID["appel-video"]?.famille == "appeler")
        #expect(byID["ecrire-message"]?.etat == .aConfirmer && byID["ecrire-message"]?.famille == nil)
        #expect(byID["fermer-menu"]?.etat == .aConfirmer)
        // seuls des libellés relevés dans le vrai WhatsApp, ou un paramètre
        let seen: Set<String> = ["Rechercher", "Saisissez un message", "Envoyer", "{personne}", "Démarrer l’appel vocal avec {personne}", "Démarrer l’appel vidéo avec {personne}"]
        let targets = Set(list.flatMap { action in action.etapes.compactMap { step in step.cible?.nom } })
        #expect(targets.isSubset(of: seen))
        #expect(list.allSatisfy { ActionParameters.used(in: $0.etapes) == Set($0.parametres) })
    }

    @Test("Mémoire du pilote : seuls les boutons de WhatsApp (U+200E), sans compteur, sans nom de personne")
    func memory() throws {
        let clicks = [click("\u{200E}Discussions, 1", successes: 9), click("\u{200E}Discussions", effect: "native_heading", successes: 2),
                      click("\u{200E}Nouvelle discussion", role: "AXButton", effect: "dialog_opened"),
                      click("\u{200E}Options", role: "AXButton", effect: "menu_visible", successes: 3),
                      click("Personne Fictive", role: "AXButton", effect: "dialog_opened"),
                      click("\u{200E}Annuler", role: "AXButton", effect: "dialog_opened"),
                      click("\u{200E}Sélecteur d’emoji", role: "AXButton", effect: "unconfirmed"),
                      click("\u{200E}Liens", role: "AXRadioButton", usable: false),
                      click("\u{200E}Démarrer l’appel vocal avec Personne Fictive", role: "AXButton", effect: "dialog_opened"),
                      click("\u{200E}Brouillons", bundle: "com.google.Chrome")]
        let list = ActionListBuilder.memoryActions(clicks, bundle: "net.whatsapp.WhatsApp")
        #expect(list.map(\.nom) == ["aller dans « Discussions »", "ouvrir « Nouvelle discussion »", "ouvrir le menu « Options »"])
        #expect(list.first?.reussites == 11 && list.allSatisfy { $0.etat == .sure && $0.source == .memoire })
        #expect(list.first?.etapes.first?.cible?.nom == "Discussions")
        #expect(ActionListBuilder.memoryActions(clicks, bundle: "com.google.Chrome").isEmpty)
        let json = String(decoding: try JSONEncoder().encode(list), as: UTF8.self)
        #expect(!json.contains("Fictive"))
    }

    @Test("Menus : commandes à confirmer, gestes protégés marqués ; fenêtres ouvertes, historique et interdits écartés")
    func menus() {
        var fiche = LearningFiche(targetID: whatsapp.id, name: "WhatsApp", kind: .app, category: .macApps, exploredAt: Date(), seconds: 20)
        fiche.commands = [.init(menu: "Fichier", name: "Nouvelle discussion", enabled: true, shortcut: "⌘N"),
                          .init(menu: "Discussion", name: "Supprimer la discussion", enabled: true, shortcut: ""),
                          .init(menu: "WhatsApp", name: "Se déconnecter", enabled: true, shortcut: ""),
                          .init(menu: "Fichier", name: "Vider la corbeille", enabled: true, shortcut: ""),
                          .init(menu: "Fenêtre", name: "Réduire", enabled: true, shortcut: "⌘M"),
                          .init(menu: "Fenêtre", name: "Tout ramener au premier plan", enabled: true, shortcut: ""),
                          .init(menu: "Fenêtre", name: "Rapport confidentiel.pages", enabled: true, shortcut: ""),
                          .init(menu: "Historique", name: "Une page déjà visitée", enabled: true, shortcut: ""),
                          .init(menu: "Édition", name: "Copier « Projet secret »", enabled: true, shortcut: "⌘C"),
                          .init(menu: "Profils", name: "Personne Fictive", enabled: true, shortcut: ""),
                          .init(menu: "Marque-pages", name: "Ma banque", enabled: true, shortcut: ""),
                          .init(menu: "Compte", name: "Personne Fictive", enabled: false, shortcut: "")]
        #expect(!MacAppExplorer.withoutPersonalItems(fiche.commands).map(\.name).contains("Rapport confidentiel.pages"))
        #expect(!MacAppExplorer.withoutPersonalItems(fiche.commands).map(\.menu).contains("Historique"))
        let list = ActionListBuilder.menuActions(fiche)
        // le menu Fenêtre (titres de documents) et le menu Édition (presse-papiers) ne sont jamais proposés
        #expect(list.map(\.nom) == ["Nouvelle discussion (menu Fichier)", "Supprimer la discussion (menu Discussion)"])
        #expect(list[0].etat == .aConfirmer && list[0].raccourci == "⌘N" && list[0].etapes.count == 1)
        #expect(list[0].etapes[0].action == "menu" && list[0].etapes[0].menu == "Fichier" && list[0].etapes[0].cible?.nom == "Nouvelle discussion")
        #expect(list[0].source == .menu)
        #expect(list[1].etat == .protegee && list[1].famille == "supprimer")
    }

    @Test("Exploration d'un site : liens et recherche deviennent sûrs ; une exploration plus récente ajoute une preuve")
    func exploration() throws {
        let site = try #require(LearningTarget.site("Le Monde", url: "https://www.lemonde.fr", category: .news, search: "climat"))
        let first = LearningCampaign.siteFiche(site, started: Date().addingTimeInterval(-7200), seconds: 50, opened: true,
                                               lines: ["  recherche « climat » : faite", "  ✓ « International »", "  ✗ « Jeux » : échec"], discovered: [])
        let once = ActionListBuilder.build(target: site, fiche: first, clicks: [], previous: nil)
        #expect(once.app.adresse != nil && once.app.bundle == nil)
        #expect(once.actions.map(\.nom).contains("ouvrir la page « International »") && once.actions.map(\.nom).contains("chercher dans le site"))
        #expect(once.actions.allSatisfy { $0.etat == .sure && $0.reussites == 1 })
        let again = LearningCampaign.siteFiche(site, started: Date(), seconds: 40, opened: true, lines: ["  ✓ « International »"], discovered: [])
        let twice = ActionListBuilder.build(target: site, fiche: again, clicks: [], previous: once)
        #expect(twice.actions.first { $0.id == "lien-international" }?.reussites == 2)
        #expect(twice.actions.first { $0.id == "chercher-dans-le-site" }?.reussites == 1)
        let same = ActionListBuilder.build(target: site, fiche: again, clicks: [], previous: twice)
        #expect(same.actions.first { $0.id == "lien-international" }?.reussites == 2)
        // en passant par le fichier (dates sans fractions de seconde) : la même fiche ne compte pas une preuve de plus
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        var fractional = again; fractional.exploredAt = Date(timeIntervalSince1970: (Date().timeIntervalSince1970).rounded(.down) + 0.734)
        try store.save(ActionListBuilder.build(target: site, fiche: fractional, clicks: [], previous: twice), as: "site-lemonde-fr")
        let reloaded = try #require(store.load("site-lemonde-fr"))
        let afterReload = ActionListBuilder.build(target: site, fiche: fractional, clicks: [], previous: reloaded)
        #expect(afterReload.actions.first { $0.id == "lien-international" }?.reussites == reloaded.actions.first { $0.id == "lien-international" }?.reussites)
    }

    @Test("Onglets : un nom de dossier ou de document n'entre jamais ; un clic que le pilote ne retient plus quitte la liste")
    func tabsAndForgotten() {
        let notes = LearningTarget.app(MacApp(name: "Finder", bundleID: "com.apple.finder", url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")))
        var fiche = LearningFiche(targetID: notes.id, name: "Finder", kind: .app, category: .macApps, exploredAt: Date(), seconds: 10)
        fiche.succeeded = ["ouvrir l'onglet « Projet secret »", "ouvrir l'onglet « Récents »", "ouvrir l'onglet n° 3"]
        let names = ActionListBuilder.explorationActions(fiche).map(\.nom)
        #expect(names == ["ouvrir l'onglet « Récents »"])
        #expect(MacAppExplorer.tabName("Projet secret", index: 0) == "n° 1" && MacAppExplorer.tabName("Récents", index: 1) == "« Récents »")
        let first = ActionListBuilder.build(target: whatsapp, fiche: nil, clicks: [click("\u{200E}Actus", effect: "native_heading")], previous: nil)
        #expect(first.actions.contains { $0.id == "geste-actus" })
        let later = ActionListBuilder.build(target: whatsapp, fiche: nil, clicks: [click("\u{200E}Actus", effect: "native_heading", usable: false)], previous: first)
        #expect(!later.actions.contains { $0.id == "geste-actus" })
    }

    @Test("Fusion : les retraits à la main et les propositions d'Ana restent ; WhatsApp a sa liste même sans exploration")
    func merge() throws {
        var removed = try #require(ActionListBuilder.whatsappRecipes().first { $0.id == "fermer-menu" })
        removed.retireeALaMain = true; removed.settle()
        let proposal = PossibleAction(id: "ana-ouvrir-les-reglages", nom: "ouvrir les réglages", etapes: [.init(action: "click", cible: .init(nom: "Réglages"))], source: .propositionAna)
        let previous = ActionListFile(app: .init(nom: "WhatsApp", bundle: whatsapp.address, adresse: nil), miseAJour: Date(), actions: [removed, proposal])
        let file = ActionListBuilder.build(target: whatsapp, fiche: nil, clicks: [], previous: previous)
        #expect(file.actions.first { $0.id == "fermer-menu" }?.etat == .ecartee)
        #expect(file.actions.first { $0.id == "ana-ouvrir-les-reglages" }?.etat == .aConfirmer)
        #expect(file.actions.count == 8)
        #expect(file.actions.last?.etat == .ecartee)
        let installed = [MacApp(name: "WhatsApp", bundleID: whatsapp.address, url: URL(fileURLWithPath: "/Applications/WhatsApp.app"))]
        #expect(ActionListRefresher.targets(among: [], fiches: [:], installed: installed).map(\.address) == [whatsapp.address])
        #expect(ActionListRefresher.targets(among: [], fiches: [:], installed: []).isEmpty)
    }

    @Test("Aucun nom de personne dans un fichier écrit, même si la mémoire du pilote en a appris")
    func noPersonalNames() throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let learning = LearningStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-apprentissage-\(UUID().uuidString)"))
        let clicks = [click("Personne Fictive", role: "AXButton"), click("\u{200E}Démarrer l’appel vocal avec Personne Fictive", role: "AXButton", effect: "dialog_opened"),
                      click("\u{200E}Actus", effect: "native_heading")]
        #expect(ActionListRefresher.refresh([whatsapp], learning: learning, store: store, clicks: clicks) == 1)
        let text = try String(contentsOf: store.url(ActionListStore.slug(for: whatsapp)), encoding: .utf8)
        #expect(text.contains("aller dans « Actus »") && !text.contains("Fictive"))
        #expect(try String(contentsOf: store.indexURL, encoding: .utf8).contains("\"slug\" : \"app-net-whatsapp-whatsapp\""))
    }

    @Test("aperçu : le menu déroulant des actions dans la rubrique Apprentissage")
    func actionsPreview() throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let learning = LearningStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-apprentissage-\(UUID().uuidString)"))
        // les libellés de la vraie mémoire du pilote pour WhatsApp (boutons de l'app, aucun nom)
        let labels = ["Discussions", "Actus", "Communautés", "Médias", "Liens", "Important"]
        let clicks = labels.map { click("\u{200E}" + $0, effect: "selected", successes: 3) }
            + [click("\u{200E}Nouvelle discussion", role: "AXButton", effect: "dialog_opened"), click("\u{200E}Options", role: "AXButton", effect: "menu_visible", successes: 3)]
        ActionListRefresher.refresh([whatsapp], learning: learning, store: store, clicks: clicks)
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts(), learning: learning, actions: store)
        controller.installedMacApps = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 1300), styleMask: [.titled], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .aqua)
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 900, height: 1300))
        controller.show(.learning)
        controller.view.layoutSubtreeIfNeeded()
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        let popup = try #require(all(NSPopUpButton.self, controller.view).first { $0.identifier?.rawValue == "actions-app" })
        #expect(popup.titleOfSelectedItem?.hasPrefix("WhatsApp — 15 actions") == true)
        // faire défiler jusqu'au titre « Actions possibles »
        if let title = all(NSTextField.self, controller.view).first(where: { $0.stringValue == "Actions possibles" }), let scroll = title.enclosingScrollView, let document = scroll.documentView {
            let origin = title.convert(NSPoint.zero, to: document)
            let y = document.isFlipped ? origin.y - 24 : origin.y - scroll.contentView.bounds.height + 24
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, y)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        let view = controller.view
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("actions.png"))
        let texts = all(NSTextField.self, view).map(\.stringValue)
        #expect(texts.contains("envoyer un message dans la discussion ouverte") && texts.contains("aller dans « Actus »"))
        // « Retirer » depuis la fenêtre : écrit dans la liste
        let remove = try #require(all(NSButton.self, controller.view).first { $0.identifier?.rawValue == "actions-retirer" })
        controller.removeActionTapped(remove)
        #expect(store.load(ActionListStore.slug(for: whatsapp))?.actions.contains { $0.retireeALaMain == true } == true)
    }
}

@MainActor @Suite("Porte : rejouer une action de la liste, recevoir les propositions d'Ana (D33)", .serialized)
struct ActionDoorTests {
    typealias Engine = AssistantV2Tests.Engine
    private let slug = ActionListTests.slug
    private func request(_ method: String, _ params: [String: AssistantJSON]) -> AssistantRequest { .init(id: UUID().uuidString, method: method, params: .object(params)) }
    private func result(_ r: AssistantJSON) -> [String: AssistantJSON]? { r.object?["result"]?.object }
    private func code(_ r: AssistantJSON) -> String? { r.object?["error"]?.object?["code"]?.string }
    private func ready(_ engine: Engine, store: ActionListStore, contacts: AllowedContacts = AllowedContacts(text: "")) -> AssistantCoordinator {
        var adapter = engine.adapter()
        adapter.mentionsContact = { contacts.mentioned(in: $0) }
        let c = AssistantCoordinator(adapter: adapter, actionLists: store); c.activate(); return c
    }
    private func whatsappList(_ store: ActionListStore, extra: [PossibleAction] = []) throws {
        try store.save(ActionListTests.whatsappFile(ActionListBuilder.whatsappRecipes() + extra), as: slug)
    }
    private func run(_ c: AssistantCoordinator, _ id: String, params: [String: AssistantJSON]? = nil, app: String = "whatsapp", liste: String? = nil,
                     requestID: String = UUID().uuidString, timeout: Int? = nil) async -> AssistantJSON {
        var p: [String: AssistantJSON] = ["session": .string(c.session), "request_id": .string(requestID), "app": .string(app), "id": .string(id)]
        if let params { p["parametres"] = .object(params) }
        if let liste { p["liste"] = .string(liste) }
        if let timeout { p["timeout_ms"] = .number(Double(timeout)) }
        return await c.handle(request("run_action", p))
    }

    @Test("run_action : chaque étape passe par act, paramètres remplis ; une réussite compte une fois, même redemandée")
    func runOnce() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        try whatsappList(store)
        let engine = Engine([("AXTextArea", "Saisissez un message")]), c = ready(engine, store: store)
        let id = UUID().uuidString
        let r = await run(c, "ecrire-message", params: ["texte": .string("Bonjour")], requestID: id)
        #expect(result(r)?["state"]?.string == "completed")
        #expect(engine.started.map(\.operation) == [.fill(label: "Saisissez un message", text: "Bonjour")])
        #expect(store.load(slug)?.actions.first { $0.id == "ecrire-message" }?.etat == .sure)
        let again = await run(c, "ecrire-message", params: ["texte": .string("Bonjour")], requestID: id)
        #expect(result(again)?["state"]?.string == "completed")
        #expect(engine.started.count == 1)
        #expect(store.load(slug)?.actions.first { $0.id == "ecrire-message" }?.reussites == 1)
    }

    @Test("run_action : refusée — action écartée, paramètre manquant ou piégé, autre app, action inconnue, nom de fichier piégé")
    func runRefusals() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        try whatsappList(store)
        _ = try store.setRemoved(true, id: "fermer-menu", in: slug)
        let engine = Engine([]), c = ready(engine, store: store)
        #expect(code(await run(c, "fermer-menu")) == "action_excluded")
        #expect(code(await run(c, "ecrire-message")) == "invalid_request")
        #expect(code(await run(c, "ecrire-message", params: ["texte": .string("{piège}")])) == "invalid_request")
        #expect(code(await run(c, "ecrire-message", params: ["texte": .string("x")], app: "telegram", liste: slug)) == "invalid_request")
        #expect(code(await run(c, "inconnue")) == "unknown_action")
        #expect(code(await run(c, "ecrire-message", liste: "../secret")) == "invalid_request")
        #expect(code(await run(c, "ecrire-message", app: "chrome")) == "invalid_request")
        #expect(engine.started.isEmpty)
    }

    @Test("run_action : un envoi sans interrupteur est refusé avant tout geste (aucun texte tapé), sans compter d'échec")
    func runProtected() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        try whatsappList(store)
        let engine = Engine([("AXTextArea", "Saisissez un message"), ("AXButton", "Envoyer")]), c = ready(engine, store: store)
        #expect(code(await run(c, "envoyer-message", params: ["texte": .string("Bonjour")])) == "protected_action")
        #expect(engine.started.isEmpty)
        #expect(store.load(slug)?.actions.first { $0.id == "envoyer-message" }?.echecs == 0)
    }

    @Test("run_action : un effet attendu qui ne vient pas est un échec compté")
    func runExpectation() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let check = PossibleAction(id: "geste-actus", nom: "aller dans « Actus »",
                                   etapes: [.init(action: "click", cible: .init(nom: "Actus", role: "AXStaticText"), expect: ["control_visible": "Introuvable ici"])],
                                   reussites: 1, source: .memoire)
        try whatsappList(store, extra: [check])
        let engine = Engine([("AXStaticText", "Actus")]), c = ready(engine, store: store)
        let r = await run(c, "geste-actus", timeout: 500)
        #expect(result(r)?["state"]?.string == "failed" && result(r)?["reason"]?.string == "expect_not_met")
        #expect(store.load(slug)?.actions.first { $0.id == "geste-actus" }?.echecs == 1)
    }

    @Test("propose_action : à confirmer jusqu'à la preuve de VoiceAction ; texte réel, nom de contact et paiement refusés")
    func propose() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        try whatsappList(store)
        let engine = Engine([("AXButton", "Réglages")])
        let c = ready(engine, store: store, contacts: AllowedContacts(text: "Personne Fictive\n"))
        func propose(_ nom: String, _ steps: [AssistantJSON], parametres: [String] = []) async -> AssistantJSON {
            await c.handle(request("propose_action", ["session": .string(c.session), "app": .string("whatsapp"), "nom": .string(nom),
                                                      "parametres": .array(parametres.map { .string($0) }), "etapes": .array(steps)]))
        }
        func click(_ nom: String) -> AssistantJSON { .object(["action": .string("click"), "cible": .object(["nom": .string(nom)])]) }
        func fill(_ texte: String) -> AssistantJSON { .object(["action": .string("fill"), "cible": .object(["nom": .string("Saisissez un message")]), "texte": .string(texte)]) }
        let ok = await propose("ouvrir les réglages", [click("Réglages")])
        #expect(result(ok)?["etat"]?.string == "a_confirmer" && result(ok)?["id"]?.string == "ana-ouvrir-les-reglages")
        #expect(store.load(slug)?.actions.first { $0.id == "ana-ouvrir-les-reglages" }?.source == .propositionAna)
        // VoiceAction la rejoue elle-même : elle devient sûre
        #expect(result(await run(c, "ana-ouvrir-les-reglages"))?["state"]?.string == "completed")
        #expect(store.load(slug)?.actions.first { $0.id == "ana-ouvrir-les-reglages" }?.etat == .sure)
        #expect(code(await propose("écrire bonjour", [fill("Bonjour à tous")])) == "invalid_request")
        #expect(code(await propose("écrire un mot", [fill("{texte}")])) == "invalid_request")
        #expect(result(await propose("écrire un mot", [fill("{texte}")], parametres: ["texte"]))?["etat"]?.string == "a_confirmer")
        // un nom de la liste, même caché dans une condition, ou un contenu : refus sans dire lequel
        #expect(code(await propose("ouvrir la discussion de Personne Fictive", [click("Personne Fictive")])) == "invalid_request")
        #expect(code(await propose("ouvrir une discussion", [.object(["action": .string("click"), "cible": .object(["nom": .string("Discussions")]),
                                                                    "expect": .object(["title_contains": .string("Personne Fictive")])])])) == "invalid_request")
        #expect(code(await propose("ouvrir le rapport", [click("Rapport-2026.pdf")])) == "invalid_request")
        #expect(code(await propose("ouvrir une citation", [click("« Bonjour »")])) == "invalid_request")
        #expect(code(await propose("payer la commande", [click("Payer")])) == "protected_action")
        let send = await propose("envoyer le brouillon", [click("Envoyer")])
        #expect(result(send)?["etat"]?.string == "protegee" && result(send)?["famille"]?.string == "envoyer")
        // une nouvelle suite d'étapes repart à confirmer
        let changed = await propose("ouvrir les réglages", [click("Réglages"), .object(["action": .string("dismiss")])])
        #expect(result(changed)?["etat"]?.string == "a_confirmer")
        #expect(store.load(slug)?.actions.first { $0.id == "ana-ouvrir-les-reglages" }?.etapes.count == 2)
        // retirée par Alex : Ana ne peut plus la remplacer
        _ = try store.setRemoved(true, id: "ana-ouvrir-les-reglages", in: slug)
        #expect(code(await propose("ouvrir les réglages", [click("Réglages")])) == "action_excluded")
        // une app n'écrit que dans sa propre liste
        let other = await c.handle(request("propose_action", ["session": .string(c.session), "app": .string("whatsapp"), "liste": .string("site-lemonde-fr"),
                                                              "nom": .string("ouvrir les actus"), "etapes": .array([click("Actus")])]))
        #expect(code(other) == "invalid_request")
    }

    @Test("run_action : un effet déjà vrai avant le geste ne prouve rien ; l'échec d'une action à paramètre ne compte pas ; Remettre efface les échecs")
    func proofAndFailures() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let menu = PossibleAction(id: "menu-fichier-nouvelle-discussion", nom: "Nouvelle discussion (menu Fichier)",
                                  etapes: [.init(action: "click", cible: .init(nom: "Fichier", role: "AXMenuBarItem"), expect: ["control_visible": "Nouvelle discussion"]),
                                           .init(action: "click", cible: .init(nom: "Nouvelle discussion", role: "AXMenuItem"))], source: .menu)
        let quiet = PossibleAction(id: "defiler", nom: "faire défiler", etapes: [.init(action: "scroll_down")], source: .menu)
        try whatsappList(store, extra: [menu, quiet])
        let engine = Engine([("AXButton", "Fichier"), ("AXButton", "Nouvelle discussion")]), c = ready(engine, store: store)
        let r = await run(c, "menu-fichier-nouvelle-discussion", timeout: 500)
        #expect(result(r)?["state"]?.string == "completed" && result(r)?["preuve"]?.bool == false)
        #expect(store.load(slug)?.actions.first { $0.id == "menu-fichier-nouvelle-discussion" }?.reussites == 0)
        // un défilement seul ne prouve rien
        #expect(result(await run(c, "defiler"))?["preuve"]?.bool == false)
        // une action à paramètre qui échoue (le nom ne désignait peut-être rien) : pas d'échec compté
        engine.endState = "failed"
        _ = await run(c, "ecrire-message", params: ["texte": .string("Bonjour")])
        #expect(store.load(slug)?.actions.first { $0.id == "ecrire-message" }?.echecs == 0)
        #expect(code(await run(c, "ecrire-message", params: ["texte": .string("Bonjour\nà tous")])) == "invalid_request")
        // deux échecs d'une action sans paramètre : écartée ; « Remettre » efface ses échecs
        _ = await run(c, "fermer-menu"); _ = await run(c, "fermer-menu")
        #expect(store.load(slug)?.actions.first { $0.id == "fermer-menu" }?.etat == .ecartee)
        let back = try store.setRemoved(false, id: "fermer-menu", in: slug)
        #expect(back?.etat == .aConfirmer && back?.echecs == 0)
    }
}


@MainActor @Suite("Liste des actions : les gestes déjà appris sur toutes les apps et tous les sites, sans aucun nom", .serialized)
struct MemoryEverywhereTests {
    func click(_ label: String, role: String = "AXButton", effect: String = "selected", bundle: String = "com.google.Chrome",
               page: String? = "https://mail.google.com/mail/u/0/#inbox", usable: Bool = true) -> LearnedClick {
        LearnedClick(bundle: bundle, label: label, role: role, effect: effect, successes: 2, failures: 0, usable: usable, updated: Date(), page: page)
    }

    @Test("Filtre strict : un contrôle ou un nom d'interface connu, court, sans chiffre, adresse ni fichier")
    func strictFilter() {
        #expect(ActionListBuilder.interfaceLabel(click("Rédiger")) == "Rédiger")
        #expect(ActionListBuilder.interfaceLabel(click("Brouillons", role: "AXLink")) == "Brouillons")          // connu, même en lien
        #expect(ActionListBuilder.interfaceLabel(click("Budget de mars", role: "AXLink")) == nil)              // un lien inconnu : un contenu
        #expect(ActionListBuilder.interfaceLabel(click("Facture", role: "AXRow")) == nil)
        #expect(ActionListBuilder.interfaceLabel(click("Réunion du 12 mars")) == nil)
        #expect(ActionListBuilder.interfaceLabel(click("personne.fictive@exemple.fr")) == nil)
        #expect(ActionListBuilder.interfaceLabel(click("rapport.pdf")) == nil)
        #expect(ActionListBuilder.interfaceLabel(click("Ceci est un sujet de mail plutôt long")) == nil)
        #expect(ActionListBuilder.interfaceLabel(click("RED-123")) == nil)
        #expect(ActionListBuilder.interfaceLabel(click("Ordinateurs Réduit")) == "Ordinateurs")
    }

    @Test("Les sites appris deviennent des listes (Gmail, Drive…), jamais une adresse locale ; un nom de contact est retiré")
    func sites() throws {
        let clicks = [click("Rédiger"), click("Brouillons", role: "AXLink"), click("Budget de mars", role: "AXLink"),
                      click("Récents", role: "AXLink", page: "https://drive.google.com/drive/recent"), click("Nouveau", page: "https://drive.google.com/drive/home"),
                      click("Envoyer", page: "http://127.0.0.1:8080/"), click("Personne Fictive", page: "https://mail.google.com/mail/u/0/#inbox")]
        let targets = ActionListBuilder.memoryTargets(clicks, installed: [])
        #expect(targets.map(\.name) == ["Gmail", "Google Drive"])
        let gmail = try #require(targets.first)
        let list = ActionListBuilder.build(target: gmail, fiche: nil, clicks: clicks, previous: nil,
                                           isPersonal: { AllowedContacts(text: "Personne Fictive\n").mentioned(in: $0) })
        #expect(list.actions.map(\.nom).sorted() == ["aller dans « Brouillons »", "aller dans « Rédiger »"])
        #expect(list.app.adresse == "https://mail.google.com" && list.actions.allSatisfy { $0.etat == .sure })
        let drive = ActionListBuilder.build(target: targets[1], fiche: nil, clicks: clicks, previous: nil)
        #expect(Set(drive.actions.map(\.nom)) == ["aller dans « Récents »", "aller dans « Nouveau »"])
    }

    @Test("Une app du Mac apprise par le pilote a sa liste ; ses gestes protégés n'y entrent pas")
    func apps() {
        let yukkai = MacApp(name: "Yukkai", bundleID: "com.yukkai.app", url: URL(fileURLWithPath: "/Applications/Yukkai.app"))
        let clicks = [click("Ajouter", bundle: yukkai.bundleID, page: nil), click("Supprimer", bundle: yukkai.bundleID, page: nil),
                      click("Projet secret", role: "AXRow", bundle: yukkai.bundleID, page: nil)]
        let targets = ActionListBuilder.memoryTargets(clicks, installed: [yukkai])
        #expect(targets.map(\.id) == ["app:com.yukkai.app"])
        let list = ActionListBuilder.build(target: targets[0], fiche: nil, clicks: clicks, previous: nil)
        #expect(list.actions.map(\.nom) == ["aller dans « Ajouter »"])
        #expect(ActionListBuilder.memoryTargets(clicks, installed: []).isEmpty)   // pas installée : pas de liste
    }

    @Test("aperçu réservé à un lancement à la main : ce que la vraie mémoire du pilote donnerait (lecture seule)",
          .enabled(if: ProcessInfo.processInfo.environment["VA_APERCU_MEMOIRE"] == "1"))
    func realMemoryPreview() throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let learning = LearningStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-apprentissage-\(UUID().uuidString)"))
        let installed = MacAppDirectory.installed()
        let clicks = ApplicationTargetMemory().learnedClicks()
        let targets = ActionListRefresher.targets(among: [], fiches: [:], installed: installed, clicks: clicks)
        ActionListRefresher.refresh(targets, learning: learning, store: store, clicks: clicks)
        var lines: [String] = []
        for (slug, file) in store.lists() {
            lines.append("\(file.app.nom) (\(slug)) : \(file.actions.count) actions")
            lines += file.actions.map { "  - \($0.nom) [\($0.etat.title)\($0.reussites > 0 ? ", \($0.reussites) réussites" : "")]" }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("apercu-memoire.txt"), atomically: true, encoding: .utf8)
        // la carte, avec Gmail choisi
        UserDefaults.standard.set("site-mail-google-com", forKey: "actionsApp")
        defer { UserDefaults.standard.removeObject(forKey: "actionsApp") }
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts(), learning: learning, actions: store)
        controller.installedMacApps = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 1300), styleMask: [.titled], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .aqua)
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 900, height: 1300))
        controller.show(.learning)
        controller.view.layoutSubtreeIfNeeded()
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        if let title = all(NSTextField.self, controller.view).first(where: { $0.stringValue == "Actions possibles" }), let scroll = title.enclosingScrollView, let document = scroll.documentView {
            let origin = title.convert(NSPoint.zero, to: document)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.isFlipped ? origin.y - 24 : origin.y - scroll.contentView.bounds.height + 24)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        let view = controller.view
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("actions-toutes.png"))
    }
}

@MainActor @Suite("Lire les menus de toutes les apps : jamais un installeur, jamais une app jamais ouverte, un bouton à la main", .serialized)
struct AllMenusTests {
    @Test("Une app fermée ne s'ouvre pas si c'est un installeur, un assistant, un VPN, ou VoiceAction")
    func neverOpen() {
        for (name, id) in [("Installer macOS", "com.apple.InstallAssistant"), ("Assistant migration", "com.apple.MigrateAssistant"),
                           ("NordVPN", "com.nordvpn.macos"), ("Désinstaller Truc", "com.truc.uninstaller"), ("VoiceAction", "io.github.af2l.voiceaction")] {
            #expect(!LearningCampaign.mayOpen(MacApp(name: name, bundleID: id, url: URL(fileURLWithPath: "/Applications/\(name).app"))), "\(name)")
        }
        // une app introuvable (jamais ouverte, sans trace) n'est pas ouverte non plus
        #expect(!LearningCampaign.mayOpen(MacApp(name: "Notes", bundleID: "com.apple.Notes", url: URL(fileURLWithPath: "/nulle/part/Notes.app"))))
    }

    @Test("Des menus lus seulement : une liste pour l'app, mais pas une exploration pour le choix intelligent")
    func menusOnlyFiche() throws {
        let learning = LearningStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-apprentissage-\(UUID().uuidString)"))
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let app = MacApp(name: "Calculette", bundleID: "com.apple.calculator", url: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
        let target = LearningTarget.app(app)
        var fiche = LearningFiche(targetID: target.id, name: app.name, kind: .app, category: .macApps, exploredAt: Date(), seconds: 0, menusOnly: true)
        fiche.commands = [.init(menu: "Présentation", name: "Scientifique", enabled: true, shortcut: "⌘2")]
        try learning.save(fiche)
        let memory = ApplicationTargetMemory(temporary: true)
        #expect(ActionListRefresher.refreshAll(learning: learning, store: store, installed: [app], memory: memory) == 1)
        #expect(store.load(ActionListStore.slug(for: target))?.actions.map(\.nom) == ["Scientifique (menu Présentation)"])
        // une autre app vraiment explorée il y a une heure passe APRÈS celle dont on n'a lu que les menus
        let notes = LearningTarget.app(MacApp(name: "Notes", bundleID: "com.apple.Notes", url: URL(fileURLWithPath: "/System/Applications/Notes.app")))
        let explored = LearningFiche(targetID: notes.id, name: "Notes", kind: .app, category: .macApps, exploredAt: Date().addingTimeInterval(-3600), seconds: 30)
        #expect(LearningCatalog.chooseCampaign(category: .macApps, count: 1, among: [notes, target], fiches: [target.id: fiche, notes.id: explored]).map(\.id) == [target.id])
    }

    @Test("Le bouton « Lire les menus de toutes les apps » est dans la carte des actions, et rien ne se lance seul")
    func button() {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts(), actions: store)
        controller.installedMacApps = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 900), styleMask: [.titled], backing: .buffered, defer: true)
        window.contentViewController = controller
        controller.show(.learning)
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        let button = all(NSButton.self, controller.view).first { $0.identifier?.rawValue == "actions-menus-toutes" }
        #expect(button?.title == "Lire les menus de toutes les apps" && button?.isEnabled == true)
        #expect(!LearningCampaign.isRunning)
    }
}

// MARK: - D34 : les bras pour n'importe quelle app installée

@MainActor @Suite("Bras pour n'importe quelle app (D34) : apps jamais pilotées, cible sans ambiguïté, gardes")
struct AnyAppArmsTests {
    static func control(_ id: Int, _ role: String, _ label: String, editable: Bool = false, subrole: String = "", y: Int = 0) -> DesktopControl {
        var c = DesktopControl(id: id, role: role, label: label, value: "", actions: ["AXPress"], editable: editable, enabled: true)
        c.subrole = subrole; c.frame = CGRect(x: 20, y: 100 + y * 40, width: 160, height: 30); c.parentPath = [1]
        return c
    }
    static func scene(_ controls: [DesktopControl], bundle: String = "com.apple.Notes") -> DesktopScene {
        .init(revision: UUID(), bundleID: bundle, windowTitle: "Notes", controls: controls, windowURL: "", windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900))
    }
    static let notes = MacApp(name: "Notes", bundleID: "com.apple.Notes", url: URL(fileURLWithPath: "/System/Applications/Notes.app"))
    private func code(_ result: Result<DesktopControl, AssistantBridgeError>) -> String? { if case .failure(let e) = result { e.code } else { nil } }

    @Test("Jamais pilotées par une IA : terminaux, réglages, mots de passe, disque, achats, code, banque, VPN, VoiceAction")
    func neverPiloted() {
        for id in ["com.apple.Terminal", "com.googlecode.iterm2", "com.apple.systempreferences", "com.apple.keychainaccess", "com.1password.1password",
                   "com.apple.DiskUtility", "com.apple.AppStore", "com.apple.dt.Xcode", "com.jetbrains.intellij", "io.github.af2l.voiceaction",
                   "com.example.myvpn", "com.mabanque.app", "com.apple.finder", "com.raycast.macos", "com.anthropic.claudefordesktop",
                   "company.thebrowser.Browser", "com.github.GitHubClient", "com.apple.FaceTime", ""] {
            #expect(!AnyAppArms.mayPilot(id), "\(id)")
        }
        for id in ["com.apple.Notes", "com.apple.reminders", "com.apple.calculator", "com.spotify.client"] { #expect(AnyAppArms.mayPilot(id), "\(id)") }
    }

    @Test("La cible : le seul contrôle de ce nom, ou le numéro exact de la scène ; jamais un à-peu-près")
    func target() throws {
        let new = Self.control(2, "AXButton", "Nouvelle note"), search = Self.control(3, "AXTextField", "Rechercher", editable: true, y: 1)
        let twice = [Self.control(4, "AXButton", "Galerie", y: 2), Self.control(5, "AXButton", "Galerie", y: 3)]
        let scene = Self.scene([new, search] + twice)
        #expect(try AnyAppArms.target("nouvelle note", pinned: nil, in: scene, field: false).get().id == 2)
        #expect(try AnyAppArms.target("Rechercher", pinned: nil, in: scene, field: true).get().id == 3)
        #expect(code(AnyAppArms.target("Rechercher", pinned: nil, in: scene, field: false)) == "target_not_found")
        #expect(code(AnyAppArms.target("Galerie", pinned: nil, in: scene, field: false)) == "target_ambiguous")
        #expect(code(AnyAppArms.target("Inconnu", pinned: nil, in: scene, field: false)) == "target_not_found")
        #expect(try AnyAppArms.target(nil, pinned: ApplicationControlReference(twice[1]), in: scene, field: false).get().id == 5)
        var moved = twice[1]; moved.frame = CGRect(x: 400, y: 400, width: 160, height: 30)
        #expect(code(AnyAppArms.target(nil, pinned: ApplicationControlReference(moved), in: scene, field: false)) == "screen_changed")
        #expect(code(AnyAppArms.target(nil, pinned: ApplicationControlReference(new), in: scene, field: true)) == "invalid_request")
        // la barre des menus et ses éléments : jamais par un clic (le menu Pomme, Redémarrer, Éteindre restent hors d'atteinte)
        let apple = Self.control(8, "AXMenuBarItem", "Apple", y: 6), restart = Self.control(9, "AXMenuItem", "Redémarrer…", y: 7)
        let withMenus = Self.scene([new, apple, restart])
        #expect(code(AnyAppArms.target("Apple", pinned: nil, in: withMenus, field: false)) == "target_not_found")
        #expect(code(AnyAppArms.target(nil, pinned: ApplicationControlReference(restart), in: withMenus, field: false)) == "invalid_request")
    }

    @Test("Les gardes : geste protégé, champ de mot de passe, retour à la ligne, texte trop long")
    func guards() {
        for label in ["Envoyer", "Supprimer la note", "Acheter", "Partager la note"] {
            #expect(AnyAppArms.refusal(for: .click(nil), control: Self.control(2, "AXButton", label))?.code == "protected_action", "\(label)")
        }
        #expect(AnyAppArms.refusal(for: .click(nil), control: Self.control(2, "AXButton", "Nouvelle note")) == nil)
        #expect(AnyAppArms.refusal(for: .fill(nil, text: "x"), control: Self.control(3, "AXTextField", "Mot de passe", editable: true, subrole: "AXSecureTextField"))?.code == "secure_field")
        #expect(AnyAppArms.refusal(for: .fill(nil, text: "a\nb"), control: nil)?.code == "invalid_request")
        #expect(AnyAppArms.refusal(for: .fill(nil, text: String(repeating: "a", count: 1001)), control: nil)?.code == "invalid_request")
        #expect(AnyAppArms.refusal(for: .fill(nil, text: "Liste de courses"), control: Self.control(3, "AXTextField", "Titre", editable: true)) == nil)
        // relecture à froid : le vocabulaire d'une app inconnue, un prix, une boîte de confirmation
        for label in ["Accepter", "Approuver", "S'abonner", "Commander", "9,99 €", "Rejoindre", "Réinitialiser", "Ne pas enregistrer", "Télécharger", "Mettre à jour"] {
            #expect(AnyAppArms.refusal(for: .click(nil), control: Self.control(2, "AXButton", label))?.code == "protected_action", "\(label)")
        }
        let dialog = Self.scene([Self.control(5, "AXStaticText", "Supprimer définitivement ce document ?"), Self.control(6, "AXButton", "OK", y: 1)])
        #expect(AnyAppArms.refusal(for: .click(nil), control: Self.control(6, "AXButton", "OK", y: 1), scene: dialog)?.code == "protected_action")
        #expect(AnyAppArms.refusal(for: .click(nil), control: Self.control(6, "AXButton", "OK", y: 1), scene: Self.scene([Self.control(5, "AXStaticText", "Note enregistrée")]))  == nil)
        // jamais remplacer un texte déjà là (sauf une recherche) ; jamais un champ de code ou de carte
        var body = Self.control(3, "AXTextArea", "Corps", editable: true); body = DesktopControl(id: 3, role: "AXTextArea", label: "Corps", value: "Ma note", actions: [], editable: true, enabled: true)
        #expect(AnyAppArms.refusal(for: .fill(nil, text: "essai"), control: body)?.code == "field_not_empty")
        let search = DesktopControl(id: 4, role: "AXTextField", label: "Rechercher", value: "ancien", actions: [], editable: true, enabled: true)
        #expect(AnyAppArms.refusal(for: .fill(nil, text: "nouveau"), control: search) == nil)
        for label in ["Code de vérification", "Numéro de carte", "IBAN", "Mot de passe", "Clé API"] {
            #expect(AnyAppArms.refusal(for: .fill(nil, text: "x"), control: Self.control(3, "AXTextField", label, editable: true))?.code == "secure_field", "\(label)")
        }
        #expect(AnyAppArms.refusal(for: .fill("Rechercher un mot", text: "x"), control: nil) == nil)
        // une messagerie n'est que lue
        #expect(AnyAppArms.refusal(for: .click(nil), control: Self.control(2, "AXButton", "Réglages"), messaging: true)?.code == "messaging_read_only")
        #expect(AnyAppArms.isMessaging("com.apple.MobileSMS") && AnyAppArms.isMessaging("com.tinyspeck.slackmacgap") && !AnyAppArms.isMessaging("com.apple.Notes"))
    }

    @Test("La preuve : un vrai changement (fenêtre, contrôle visé, contrôles d'action), pas un texte ou une horloge qui bouge")
    func meaningfulChange() {
        let button = Self.control(2, "AXButton", "Réglages")
        let before = Self.scene([button, Self.control(3, "AXStaticText", "12:00", y: 1)])
        let clock = Self.scene([button, Self.control(3, "AXStaticText", "12:01", y: 1)])
        #expect(!AnyAppArms.meaningfulChange(from: before, to: clock, target: button))
        #expect(AnyAppArms.meaningfulChange(from: before, to: Self.scene([Self.control(3, "AXStaticText", "12:00", y: 1)]), target: button))   // le bouton visé est parti
        let panel = Self.scene([button] + (0..<3).map { Self.control(10 + $0, "AXButton", "Option \($0)", y: 3 + $0) })
        #expect(AnyAppArms.meaningfulChange(from: before, to: panel, target: nil))
        var titled = before.controls; titled.append(Self.control(9, "AXButton", "Un seul", y: 5))
        #expect(!AnyAppArms.meaningfulChange(from: before, to: Self.scene(titled), target: nil))
    }

    @Test("Un clic prouvé enrichit la liste de l'app ; un nom de contact, un contenu ou un geste protégé n'y entrent pas")
    func provenClickEnrichesList() throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let personal: (String) -> Bool = { AllowedContacts(text: "Personne Fictive\n").mentioned(in: $0) }
        func learn(_ label: String) -> PossibleAction? {
            ActionListBuilder.learnFromProvenClick(control: Self.control(2, "AXButton", label), app: Self.notes, store: store, isPersonal: personal)
        }
        #expect(learn("Réglages")?.reussites == 1)
        #expect(learn("Réglages")?.reussites == 1)   // une réussite au plus toutes les 10 minutes
        // un nom de document ou de dossier (« Devis Martin ») n'est pas un nom d'interface connu : jamais retenu de lui-même
        #expect(learn("Devis Martin") == nil)
        #expect(learn("Nouvelle note")?.nom == "cliquer sur « Nouvelle note »")   // « note » est un nom d'interface connu
        #expect(learn("Personne Fictive") == nil && learn("Courses du 12 mars") == nil && learn("Supprimer") == nil && learn("rapport.pdf") == nil)
        let file = try #require(store.load("app-com-apple-notes"))
        #expect(file.app.nom == "Notes" && file.app.bundle == "com.apple.Notes")
        #expect(file.actions.map(\.nom) == ["cliquer sur « Réglages »", "cliquer sur « Nouvelle note »"])
        #expect(file.actions[0].etat == .sure && file.actions[0].source == .exploration)
        // des clics sans effet : des échecs, jusqu'à l'écarter
        ActionListBuilder.learnFromUnprovenClick(control: Self.control(2, "AXButton", "Réglages"), app: Self.notes, store: store)
        ActionListBuilder.learnFromUnprovenClick(control: Self.control(2, "AXButton", "Réglages"), app: Self.notes, store: store)
        ActionListBuilder.learnFromUnprovenClick(control: Self.control(2, "AXButton", "Réglages"), app: Self.notes, store: store)
        #expect(store.load("app-com-apple-notes")?.actions.first?.etat == .ecartee)
    }

    @Test("« Explorer avec Ana » sur une app lui confie l'exploration ; sans Ana à l'écoute, la raison est dite")
    func exploreWithAna() throws {
        let spotify = MacApp(name: "Spotify", bundleID: "com.spotify.client", url: URL(fileURLWithPath: "/Applications/Spotify.app"))
        let learning = LearningStore(folder: FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-apprentissage-\(UUID().uuidString)"))
        try learning.saveUserTargets([LearningTarget.app(spotify, addedByUser: true)])
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts(), learning: learning, actions: store)
        controller.installedMacApps = [spotify]
        var asked: [String] = []
        controller.exploreWithAna = { asked.append($0.bundleID); return "Banc découverte lancé sur \($0.name)." }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 900), styleMask: [.titled], backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .aqua)
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 900, height: 900))
        controller.show(.learning)
        controller.view.layoutSubtreeIfNeeded()
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { ($0 as? T).map { [$0] } ?? all(type, $0) } }
        let button = try #require(all(NSButton.self, controller.view).first { $0.identifier?.rawValue == "apprentissage-explorer-ana" })
        controller.exploreWithAnaTapped(button)
        // l'aperçu montré à Alex : la ligne de l'app, son bouton, la phrase de confirmation
        if let title = all(NSTextField.self, controller.view).first(where: { $0.stringValue == "Ce qu'elle a appris" }), let scroll = title.enclosingScrollView, let document = scroll.documentView {
            let origin = title.convert(NSPoint.zero, to: document)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.isFlipped ? origin.y - 260 : origin.y - scroll.contentView.bounds.height + 260)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        let view = controller.view
        if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("explorer-ana.png"))
        }
        #expect(asked == ["com.spotify.client"])
        #expect(controller.learningMessage?.stringValue.contains("Banc découverte lancé") == true)
        // le vrai moteur : une app interdite, jamais ; et aucun vrai banc pendant les tests (rien n'est confié ni ouvert)
        #expect(engine.exploreWithAna(MacApp(name: "Terminal", bundleID: "com.apple.Terminal", url: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))).contains("jamais pilotée"))
        #expect(engine.exploreWithAna(spotify).contains("Pas de banc réel pendant les tests"))
        #expect(!engine.discoveryRunning)
    }
}

@MainActor @Suite("Porte : n'importe quelle app installée par « bundle: » (D34)", .serialized)
struct AnyAppDoorTests {
    typealias Engine = AssistantV2Tests.Engine
    @MainActor final class Arms {
        var controls: [DesktopControl]
        var gestures: [AnyAppArms.Gesture] = []
        var pinnedSeen: [ApplicationControlReference?] = []
        var outcome = AnyAppArms.Outcome(state: "completed", proof: true, summary: "fait")
        init(_ controls: [DesktopControl]) { self.controls = controls }
    }
    static let notes = AnyAppArmsTests.notes
    static let terminal = MacApp(name: "Terminal", bundleID: "com.apple.Terminal", url: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
    static let whatsapp = MacApp(name: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", url: URL(fileURLWithPath: "/Applications/WhatsApp.app"))
    static let spotify = MacApp(name: "Spotify", bundleID: "com.spotify.client", url: URL(fileURLWithPath: "/Applications/Spotify.app"))
    private func request(_ method: String, _ params: [String: AssistantJSON]) -> AssistantRequest { .init(id: UUID().uuidString, method: method, params: .object(params)) }
    private func result(_ r: AssistantJSON) -> [String: AssistantJSON]? { r.object?["result"]?.object }
    private func code(_ r: AssistantJSON) -> String? { r.object?["error"]?.object?["code"]?.string }
    private func ready(_ arms: Arms, store: ActionListStore) -> AssistantCoordinator {
        var adapter = Engine([]).adapter()
        adapter.installedApps = { [Self.notes, Self.terminal, Self.whatsapp, Self.spotify] }
        adapter.entrustedApps = { ["com.apple.Notes", "com.apple.Terminal"] }
        adapter.anyObserve = { _ in AnyAppArmsTests.scene(arms.controls) }
        adapter.anyPerform = { _, gesture, pinned in
            arms.gestures.append(gesture); arms.pinnedSeen.append(pinned)
            var outcome = arms.outcome
            if outcome.state != "refused", case .click(let label) = gesture {
                outcome.clicked = pinned.flatMap { p in arms.controls.first(where: p.matches) } ?? arms.controls.first { $0.label == label }
            }
            return outcome
        }
        let c = AssistantCoordinator(adapter: adapter, actionLists: store); c.activate(); return c
    }
    private func act(_ c: AssistantCoordinator, _ action: [String: AssistantJSON], target: String? = nil, expect: [String: AssistantJSON]? = nil) async -> AssistantJSON {
        var p: [String: AssistantJSON] = ["session": .string(c.session), "request_id": .string(UUID().uuidString), "action": .object(action), "timeout_ms": .number(500)]
        if let target { p["target"] = .string(target) }
        if let expect { p["expect"] = .object(expect) }
        return await c.handle(request("act", p))
    }

    @Test("status liste les apps pilotables ; scene lit une app quelconque ; act par numéro passe par les bras et enrichit la liste")
    func sceneAndAct() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let arms = Arms([AnyAppArmsTests.control(2, "AXButton", "Réglages"), AnyAppArmsTests.control(3, "AXTextField", "Rechercher", editable: true, y: 1)])
        let c = ready(arms, store: store)
        let status = result(await c.handle(request("status", [:])))
        let ids = status?["installed_apps"]?.array?.compactMap { $0.object?["id"]?.string } ?? []
        #expect(ids == ["bundle:com.apple.Notes"])   // ni le terminal (interdit), ni WhatsApp (connu par son nom), ni Spotify (pas confiée)
        let scene = result(await c.handle(request("scene", ["session": .string(c.session), "app": .string("bundle:com.apple.Notes")])))
        #expect(scene?["text"]?.string?.hasPrefix("Notes · fenêtre") == true)
        let entry = try #require(scene?["entries"]?.array?.first { $0.object?["name"]?.string == "Réglages" }?.object?["n"])
        guard case .number(let n) = entry else { Issue.record("pas de numéro"); return }
        let r = await act(c, ["app": .string("bundle:com.apple.Notes"), "action": .string("click")], target: "#\(Int(n))")
        #expect(result(r)?["state"]?.string == "completed" && result(r)?["proof"]?.bool == true)
        #expect(arms.gestures == [.click(nil)] && arms.pinnedSeen.first??.label == "Réglages")
        #expect(store.load("app-com-apple-notes")?.actions.map(\.nom) == ["cliquer sur « Réglages »"])
        // écrire : par le nom du champ
        let fill = await act(c, ["app": .string("bundle:com.apple.Notes"), "action": .string("fill"), "label": .string("Rechercher"), "text": .string("courses")])
        #expect(result(fill)?["state"]?.string == "completed" && arms.gestures.last == .fill("Rechercher", text: "courses"))
    }

    @Test("act refusé : app interdite, app absente, geste inconnu, geste protégé (rien n'est retenu)")
    func refusals() async {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let arms = Arms([AnyAppArmsTests.control(2, "AXButton", "Envoyer"), AnyAppArmsTests.control(3, "AXButton", "Nouvelle note", y: 1)])
        let c = ready(arms, store: store)
        #expect(code(await act(c, ["app": .string("bundle:com.apple.Terminal"), "action": .string("open")])) == "app_forbidden")
        #expect(code(await act(c, ["app": .string("bundle:com.inconnue.app"), "action": .string("open")])) == "app_not_installed")
        #expect(code(await act(c, ["app": .string("bundle:com.spotify.client"), "action": .string("open")])) == "app_not_entrusted")
        #expect(code(await act(c, ["app": .string("bundle:com.apple.Notes"), "action": .string("back")])) == "invalid_request")
        arms.outcome = .refused("protected_action", "Geste protégé.")
        #expect(code(await act(c, ["app": .string("bundle:com.apple.Notes"), "action": .string("click"), "label": .string("Envoyer")])) == "protected_action")
        #expect(store.load("app-com-apple-notes") == nil)
        // un clic sans effet visible ni effet attendu venu : pas une preuve, pas retenu
        arms.outcome = .init(state: "unproven", proof: false, summary: "rien", reason: "effect_not_verified")
        let r = await act(c, ["app": .string("bundle:com.apple.Notes"), "action": .string("click"), "label": .string("Nouvelle note")], expect: ["control_visible": .string("Introuvable")])
        #expect(result(r)?["state"]?.string == "unproven" && result(r)?["proof"]?.bool == false)
        #expect(store.load("app-com-apple-notes") == nil)
    }

    @Test("propose_action crée la liste d'une app quelconque ; run_action la rejoue par les bras ; un geste protégé est refusé avant tout geste")
    func listsForAnyApp() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let arms = Arms([AnyAppArmsTests.control(2, "AXButton", "Nouvelle note")])
        let c = ready(arms, store: store)
        func click(_ nom: String) -> AssistantJSON { .object(["action": .string("click"), "cible": .object(["nom": .string(nom)])]) }
        let proposed = await c.handle(request("propose_action", ["session": .string(c.session), "app": .string("bundle:com.apple.Notes"),
                                                                 "nom": .string("créer une note"), "etapes": .array([click("Nouvelle note")])]))
        #expect(result(proposed)?["liste"]?.string == "app-com-apple-notes" && result(proposed)?["etat"]?.string == "a_confirmer")
        let run = await c.handle(request("run_action", ["session": .string(c.session), "request_id": .string(UUID().uuidString),
                                                        "app": .string("bundle:com.apple.Notes"), "id": .string("ana-creer-une-note")]))
        #expect(result(run)?["state"]?.string == "completed" && result(run)?["preuve"]?.bool == true)
        #expect(store.load("app-com-apple-notes")?.actions.first { $0.id == "ana-creer-une-note" }?.etat == .sure)
        // une proposition protégée entre « protégée », mais son rejeu est refusé avant tout geste
        _ = await c.handle(request("propose_action", ["session": .string(c.session), "app": .string("bundle:com.apple.Notes"),
                                                      "nom": .string("supprimer la note"), "etapes": .array([click("Supprimer")])]))
        let count = arms.gestures.count
        let refused = await c.handle(request("run_action", ["session": .string(c.session), "request_id": .string(UUID().uuidString),
                                                            "app": .string("bundle:com.apple.Notes"), "id": .string("ana-supprimer-la-note")]))
        #expect(code(refused) == "protected_action" && arms.gestures.count == count)
        // une étape de navigateur (back) ne se propose pas pour une app quelconque
        let back = await c.handle(request("propose_action", ["session": .string(c.session), "app": .string("bundle:com.apple.Notes"),
                                                             "nom": .string("revenir"), "etapes": .array([.object(["action": .string("back")])])]))
        #expect(code(back) == "invalid_request")
    }

    @Test("L'exploration confiée à Ana arrive par next_request avec l'app « bundle: » et le genre « explore »")
    func exploreRequest() async {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let c = ready(Arms([]), store: store)
        c.relay("Explore l'app Notes", app: nil, bundle: "com.apple.Notes", kind: "explore")
        let next = result(await c.handle(request("next_request", ["session": .string(c.session), "timeout_ms": .number(1000)])))?["request"]?.object
        #expect(next?["app"]?.string == "bundle:com.apple.Notes" && next?["kind"]?.string == "explore")
    }
}


@MainActor @Suite("Commandes de menu rejouables, pilote libéré après un échec, contrôles de liste jamais retenus (essais réels du 04/12)", .serialized)
struct MenuAndReleaseTests {
    typealias Engine = AssistantV2Tests.Engine
    @MainActor final class Spy {
        var generation = 0
        var stopOnFirstGesture = false
        var gestures: [AnyAppArms.Gesture] = []
        var cancelled: [String] = []
        var outcome = AnyAppArms.Outcome(state: "completed", proof: true, summary: "fait")
    }
    static let safari = MacApp(name: "Safari", bundleID: "com.apple.Safari", url: URL(fileURLWithPath: "/Applications/Safari.app"))
    private func request(_ method: String, _ params: [String: AssistantJSON]) -> AssistantRequest { .init(id: UUID().uuidString, method: method, params: .object(params)) }
    private func result(_ r: AssistantJSON) -> [String: AssistantJSON]? { r.object?["result"]?.object }
    private func code(_ r: AssistantJSON) -> String? { r.object?["error"]?.object?["code"]?.string }
    private func ready(_ engine: Engine, _ spy: Spy, store: ActionListStore, installed: [MacApp] = [MenuAndReleaseTests.safari], entrusted: Set<String> = []) -> AssistantCoordinator {
        var adapter = engine.adapter()
        adapter.installedApps = { installed }
        adapter.entrustedApps = { entrusted }
        adapter.armsGeneration = { spy.generation }
        adapter.stopArms = { spy.generation += 1 }
        adapter.anyObserve = { _ in AnyAppArmsTests.scene([AnyAppArmsTests.control(2, "AXButton", "Accueil")], bundle: "com.apple.Safari") }
        adapter.anyPerform = { _, gesture, _ in
            spy.gestures.append(gesture)
            if spy.stopOnFirstGesture { spy.generation += 1 }   // la personne dit « stop » pendant le geste
            return spy.outcome
        }
        adapter.cancel = { id in spy.cancelled.append(id) }
        let c = AssistantCoordinator(adapter: adapter, actionLists: store); c.activate(); return c
    }

    @Test("Commandes de menu : quitter, tout fermer, éteindre jamais ; protégées refusées ; les autres passent")
    func menuGuards() {
        for item in ["Quitter Safari", "Fermer toutes les fenêtres", "Fermer la session", "Redémarrer…", "Forcer à quitter…"] {
            #expect(AnyAppArms.refusal(for: .menu("Safari", item: item), control: nil)?.code == "menu_forbidden", "\(item)")
        }
        for item in ["Effacer l’historique…", "Partager…", "Supprimer le groupe d’onglets", "Placer dans la corbeille", "Move to Trash"] {
            #expect(AnyAppArms.refusal(for: .menu("Fichier", item: item), control: nil)?.code == "protected_action", "\(item)")
        }
        for (menu, item) in [("Édition", "Couper"), ("Fichier", "Revenir à"), ("Développement", "Afficher l’inspecteur web"), ("Signets", "Ma banque"), ("Fenêtre", "Rapport"),
                             ("Édition", "Coller"), ("Édition", "Tout sélectionner"), ("Édition", "Copier"), ("Format", "Coller et adapter le style"), ("Fichier", "Annuler")] {
            #expect(AnyAppArms.refusal(for: .menu(menu, item: item), control: nil)?.code == "menu_forbidden", "\(menu) › \(item)")
        }
        #expect(AnyAppArms.refusal(for: .menu("Présentation", item: "Afficher les téléchargements"), control: nil) == nil)
    }

    @Test("act menu : une app connue (Safari) passe par les bras ; non installée, refusée ; le rapport nomme la cible")
    func menuAct() async {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let spy = Spy()
        let c = ready(Engine([]), spy, store: store)
        let menu: [String: AssistantJSON] = ["app": .string("safari"), "action": .string("menu"), "menu": .string("Présentation"), "item": .string("Afficher les téléchargements")]
        // pas encore relevée dans la liste de Safari : refusée
        #expect(code(await c.handle(request("act", ["session": .string(c.session), "request_id": .string(UUID().uuidString), "action": .object(menu)]))) == "menu_not_listed")
        var fiche = LearningFiche(targetID: "app:com.apple.Safari", name: "Safari", kind: .app, category: .macApps, exploredAt: Date(), seconds: 3)
        fiche.commands = [.init(menu: "Présentation", name: "Afficher les téléchargements", enabled: true, shortcut: "")]
        try? store.save(ActionListFile(app: .init(nom: "Safari", bundle: "com.apple.Safari", adresse: nil), miseAJour: Date(), actions: ActionListBuilder.menuActions(fiche)), as: "app-com-apple-safari")
        let r = await c.handle(request("act", ["session": .string(c.session), "request_id": .string(UUID().uuidString), "action": .object(menu)]))
        #expect(result(r)?["state"]?.string == "completed" && spy.gestures == [.menu("Présentation", item: "Afficher les téléchargements")])
        let absent = ready(Engine([]), Spy(), store: store, installed: [])
        #expect(code(await absent.handle(request("act", ["session": .string(absent.session), "request_id": .string(UUID().uuidString), "action": .object(menu)]))) == "app_not_installed")
        // le rapport d'un clic nomme la cible (nom et rôle) pour la proposition d'Ana
        spy.outcome = .init(state: "completed", proof: true, summary: "fait", clicked: AnyAppArmsTests.control(2, "AXButton", "Nouvelle note"))
        let notes = ready(Engine([]), spy, store: store, installed: [AnyAppArmsTests.notes], entrusted: ["com.apple.Notes"])
        let click = await notes.handle(request("act", ["session": .string(notes.session), "request_id": .string(UUID().uuidString),
                                                       "action": .object(["app": .string("bundle:com.apple.Notes"), "action": .string("click"), "label": .string("Nouvelle note")])]))
        #expect(result(click)?["target"]?.object?["nom"]?.string == "Nouvelle note" && result(click)?["target"]?.object?["role"]?.string == "AXButton")
    }

    @Test("run_action d'une commande de menu de la liste de Safari : une seule étape « menu », pressée par les bras")
    func menuRun() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        var fiche = LearningFiche(targetID: "app:com.apple.Safari", name: "Safari", kind: .app, category: .macApps, exploredAt: Date(), seconds: 3)
        fiche.commands = [.init(menu: "Présentation", name: "Afficher les téléchargements", enabled: true, shortcut: "⌥⌘L")]
        let file = ActionListFile(app: .init(nom: "Safari", bundle: "com.apple.Safari", adresse: nil), miseAJour: Date(), actions: ActionListBuilder.menuActions(fiche))
        try store.save(file, as: "app-com-apple-safari")
        let spy = Spy()
        let c = ready(Engine([]), spy, store: store)
        let id = try #require(file.actions.first?.id)
        let r = await c.handle(request("run_action", ["session": .string(c.session), "request_id": .string(UUID().uuidString), "app": .string("safari"),
                                                      "liste": .string("app-com-apple-safari"), "id": .string(id)]))
        #expect(result(r)?["state"]?.string == "completed" && result(r)?["preuve"]?.bool == true)
        #expect(spy.gestures == [.menu("Présentation", item: "Afficher les téléchargements")])
        #expect(store.load("app-com-apple-safari")?.actions.first?.etat == .sure)
        // revue de sécurité : une proposition ne rend pas une commande de menu autorisée ; une commande non lue ne se propose pas
        let notRead = await c.handle(request("propose_action", ["session": .string(c.session), "app": .string("safari"), "liste": .string("app-com-apple-safari"),
                                                                "nom": .string("ajouter un signet"),
                                                                "etapes": .array([.object(["action": .string("menu"), "menu": .string("Présentation"), "cible": .object(["nom": .string("Masquer la barre d’outils")])])])]))
        #expect(code(notRead) == "menu_not_listed")
        var forged = try #require(store.load("app-com-apple-safari"))
        forged.actions.append(PossibleAction(id: "ana-masquer", nom: "masquer", etapes: [.init(action: "menu", cible: .init(nom: "Masquer la barre d’outils"), menu: "Présentation")], source: .propositionAna))
        try store.save(forged, as: "app-com-apple-safari")
        let direct: [String: AssistantJSON] = ["app": .string("safari"), "action": .string("menu"), "menu": .string("Présentation"), "item": .string("Masquer la barre d’outils")]
        #expect(code(await c.handle(request("act", ["session": .string(c.session), "request_id": .string(UUID().uuidString), "action": .object(direct)]))) == "menu_not_listed")
    }

    @Test("Un geste en échec ou un rejeu arrêté en pause libère le pilote de lui-même (sans rien valider)")
    func release() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let engine = Engine([("AXTextArea", "Saisissez un message")])
        let spy = Spy()
        let c = ready(engine, spy, store: store)
        engine.endState = "failed"
        let actID = UUID().uuidString
        let failed = await c.handle(request("act", ["session": .string(c.session), "request_id": .string(actID),
                                                    "action": .object(["app": .string("whatsapp"), "action": .string("fill"), "label": .string("Saisissez un message"), "text": .string("Bonjour")])]))
        #expect(result(failed)?["freed"]?.bool == true && spy.cancelled == [actID])
        // un rejeu dont l'étape reste en pause pour l'humain : le rejeu la lève et le dit
        try store.save(ActionListTests.whatsappFile(ActionListBuilder.whatsappRecipes()), as: ActionListTests.slug)
        engine.endState = "requiresReview"
        let run = await c.handle(request("run_action", ["session": .string(c.session), "request_id": .string(UUID().uuidString), "app": .string("whatsapp"),
                                                        "id": .string("ecrire-message"), "parametres": .object(["texte": .string("Bonjour")])]))
        // relecture à froid : une pause qui attend la personne (effet incertain) reste la sienne
        #expect(result(run)?["state"]?.string == "requiresReview" && result(run)?["freed"]?.bool == false && spy.cancelled.count == 1)
        #expect(store.load(ActionListTests.slug)?.actions.first { $0.id == "ecrire-message" }?.reussites == 0)
        // « stop » par instruct arrête aussi les bras
        let before = spy.generation
        _ = await c.handle(request("instruct", ["session": .string(c.session), "request_id": .string(UUID().uuidString), "text": .string("stop")]))
        #expect(spy.generation == before + 1)
    }

    @Test("Un « stop » pendant un rejeu dans une app confiée arrête l'étape suivante")
    func stopDuringRun() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let twoSteps = PossibleAction(id: "ana-deux-gestes", nom: "deux gestes", etapes: [.init(action: "click", cible: .init(nom: "Réglages")), .init(action: "dismiss")], source: .propositionAna)
        try store.save(ActionListFile(app: .init(nom: "Notes", bundle: "com.apple.Notes", adresse: nil), miseAJour: Date(), actions: [twoSteps]), as: "app-com-apple-notes")
        let spy = Spy(); spy.stopOnFirstGesture = true
        let c = ready(Engine([]), spy, store: store, installed: [AnyAppArmsTests.notes], entrusted: ["com.apple.Notes"])
        let r = await c.handle(request("run_action", ["session": .string(c.session), "request_id": .string(UUID().uuidString),
                                                      "app": .string("bundle:com.apple.Notes"), "id": .string("ana-deux-gestes")]))
        #expect(result(r)?["state"]?.string == "cancelled" && spy.gestures == [.click("Réglages")])
    }

    @Test("Remarque d'Ana : un contrôle dans une liste ou un tableau n'est jamais retenu, sauf un nom d'interface connu")
    func collections() {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        var row = AnyAppArmsTests.control(2, "AXButton", "Projet secret"); row.collectionPath = ["7|AXTable|"]
        var known = AnyAppArmsTests.control(3, "AXButton", "Récents"); known.collectionPath = ["7|AXOutline|"]
        #expect(ActionListBuilder.learnFromProvenClick(control: row, app: AnyAppArmsTests.notes, store: store, isPersonal: { _ in false }) == nil)
        #expect(ActionListBuilder.learnFromProvenClick(control: known, app: AnyAppArmsTests.notes, store: store, isPersonal: { _ in false })?.nom == "cliquer sur « Récents »")
    }
}

// MARK: - D35 : apprendre seul et aussitôt

@MainActor @Suite("Un geste réussi par Ana devient « sûr » aussitôt, prouvé par les comptes rendus de VoiceAction (D35)", .serialized)
struct ProofByReportsTests {
    typealias Engine = AssistantV2Tests.Engine
    private func request(_ method: String, _ params: [String: AssistantJSON]) -> AssistantRequest { .init(id: UUID().uuidString, method: method, params: .object(params)) }
    private func result(_ r: AssistantJSON) -> [String: AssistantJSON]? { r.object?["result"]?.object }
    private func code(_ r: AssistantJSON) -> String? { r.object?["error"]?.object?["code"]?.string }

    @Test("Le modèle d'un nom : un {paramètre} vaut n'importe quel texte, le reste à l'identique")
    func templates() {
        #expect(AssistantCoordinator.labelMatches(template: "Démarrer l’appel vocal avec {personne}", label: "Démarrer l'appel vocal avec Jean"))
        #expect(AssistantCoordinator.labelMatches(template: "Saisissez un message", label: "\u{200E}Saisissez un message"))
        #expect(!AssistantCoordinator.labelMatches(template: "Rechercher", label: "Rechercher partout"))
        #expect(!AssistantCoordinator.labelMatches(template: "Démarrer l’appel vocal avec {personne}", label: "Démarrer l’appel vidéo avec Jean"))
    }

    @Test("Une proposition avec ses gestes prouvés entre « sûre » ; preuve réutilisée, geste différent ou non prouvé : « à confirmer »")
    func proposals() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let engine = Engine([("AXTextArea", "Saisissez un message"), ("AXStaticText", "Actus")])
        let c = AssistantCoordinator(adapter: engine.adapter(), actionLists: store); c.activate()
        func act(_ action: [String: AssistantJSON]) async -> String {
            let id = UUID().uuidString
            _ = await c.handle(request("act", ["session": .string(c.session), "request_id": .string(id), "action": .object(action)]))
            return id
        }
        func propose(_ nom: String, _ steps: [AssistantJSON], parametres: [String] = [], proofs: [String]) async -> AssistantJSON {
            await c.handle(request("propose_action", ["session": .string(c.session), "app": .string("whatsapp"), "nom": .string(nom),
                                                      "parametres": .array(parametres.map { .string($0) }), "etapes": .array(steps),
                                                      "preuves": .array(proofs.map { .string($0) })]))
        }
        let fillStep: AssistantJSON = .object(["action": .string("fill"), "cible": .object(["nom": .string("Saisissez un message")]), "texte": .string("{texte}")])
        let written = await act(["app": .string("whatsapp"), "action": .string("fill"), "label": .string("Saisissez un message"), "text": .string("Bonjour")])
        let ok = await propose("écrire un mot", [fillStep], parametres: ["texte"], proofs: [written])
        #expect(result(ok)?["etat"]?.string == "sure" && result(ok)?["preuve"]?.bool == true)
        #expect(store.load(ActionListTests.slug)?.actions.first { $0.id == "ana-ecrire-un-mot" }?.reussites == 1)
        // la même preuve ne sert qu'une fois
        #expect(result(await propose("écrire un autre mot", [fillStep], parametres: ["texte"], proofs: [written]))?["etat"]?.string == "a_confirmer")
        // un geste qui n'est pas cette étape (un clic sur Actus pour une étape « écrire »)
        let clicked = await act(["app": .string("whatsapp"), "action": .string("click"), "label": .string("Actus")])
        #expect(result(await propose("écrire encore", [fillStep], parametres: ["texte"], proofs: [clicked]))?["etat"]?.string == "a_confirmer")
        // un geste resté en pause (effet incertain) ne prouve rien
        engine.endState = "requiresReview"
        let uncertain = await act(["app": .string("whatsapp"), "action": .string("fill"), "label": .string("Saisissez un message"), "text": .string("Salut")])
        #expect(result(await propose("écrire un salut", [fillStep], parametres: ["texte"], proofs: [uncertain]))?["etat"]?.string == "a_confirmer")
        // autant de preuves que d'étapes
        #expect(code(await propose("écrire faux", [fillStep], parametres: ["texte"], proofs: [written, clicked])) == "invalid_request")
        // un modèle réduit à un paramètre ne prouve rien : n'importe quel clic y correspondrait
        #expect(!AssistantCoordinator.labelMatches(template: "{personne}", label: "Actus"))
        // un défilement seul ne prouve pas une action
        engine.endState = "completed"
        let scrolled = await act(["app": .string("whatsapp"), "action": .string("scroll_down")])
        #expect(result(await propose("faire défiler", [.object(["action": .string("scroll_down")])], proofs: [scrolled]))?["etat"]?.string == "a_confirmer")
    }

    @Test("Navigateur : un geste prouve l'étape d'un site seulement s'il a été fait sur ce site")
    func sameSite() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        for (slug, url) in [("site-mail-google-com", "https://mail.google.com"), ("site-lemonde-fr", "https://www.lemonde.fr")] {
            try store.save(ActionListFile(app: .init(nom: slug, bundle: nil, adresse: url), miseAJour: Date(), actions: []), as: slug)
        }
        let engine = Engine([("AXLink", "Drafts")])   // la page de la doublure : mail.google.com
        let c = AssistantCoordinator(adapter: engine.adapter(), actionLists: store); c.activate()
        func clickDrafts() async -> String {
            let id = UUID().uuidString
            _ = await c.handle(request("act", ["session": .string(c.session), "request_id": .string(id),
                                               "action": .object(["app": .string("chrome"), "action": .string("click"), "label": .string("Drafts")])]))
            return id
        }
        func propose(_ liste: String, _ proof: String) async -> AssistantJSON {
            await c.handle(request("propose_action", ["session": .string(c.session), "app": .string("chrome"), "liste": .string(liste), "nom": .string("ouvrir les brouillons"),
                                                      "etapes": .array([.object(["action": .string("click"), "cible": .object(["nom": .string("Drafts")])])]), "preuves": .array([.string(proof)])]))
        }
        #expect(result(await propose("site-lemonde-fr", await clickDrafts()))?["etat"]?.string == "a_confirmer")
        #expect(result(await propose("site-mail-google-com", await clickDrafts()))?["etat"]?.string == "sure")
    }

    @Test("Dans une app confiée : le geste par numéro des bras prouve l'étape nommée")
    func anyAppProof() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let settings = AnyAppArmsTests.control(2, "AXButton", "Réglages")
        var adapter = Engine([]).adapter()
        adapter.installedApps = { [AnyAppArmsTests.notes] }
        adapter.entrustedApps = { ["com.apple.Notes"] }
        adapter.anyObserve = { _ in AnyAppArmsTests.scene([settings]) }
        adapter.anyPerform = { _, _, _ in .init(state: "completed", proof: true, summary: "fait", clicked: settings) }
        let c = AssistantCoordinator(adapter: adapter, actionLists: store); c.activate()
        _ = await c.handle(request("scene", ["session": .string(c.session), "app": .string("bundle:com.apple.Notes")]))
        let id = UUID().uuidString
        _ = await c.handle(request("act", ["session": .string(c.session), "request_id": .string(id),
                                           "action": .object(["app": .string("bundle:com.apple.Notes"), "action": .string("click")]), "target": .string("#1")]))
        let r = await c.handle(request("propose_action", ["session": .string(c.session), "app": .string("bundle:com.apple.Notes"), "nom": .string("ouvrir les réglages"),
                                                          "etapes": .array([.object(["action": .string("click"), "cible": .object(["nom": .string("Réglages")])])]),
                                                          "preuves": .array([.string(id)])]))
        #expect(result(r)?["etat"]?.string == "sure")
    }
}

@MainActor @Suite("Banc découverte (D35) : essayer sans risque, défaire chaque geste, prouver, ranger, s'arrêter à temps", .serialized)
struct DiscoveryBenchTests {
    /// Une fausse Calculette : un mode coché, un historique à bascule, une impression qui ouvre une fenêtre, des onglets.
    @MainActor final class FakeApp {
        var mode = "Élémentaire", history = false, dialog = false, tab = "Récents"
        var withTabs = false, dismissCloses = true, stopAfter: Int? = nil
        /// Comme la vraie Calculette (04/12) : juste après un geste, la première lecture des menus donne l'état d'avant.
        var lagging = false
        private var lagged: [AnyAppArms.MenuEntry]?
        var pressed: [String] = []
        func menus() -> [AnyAppArms.MenuEntry] {
            if let old = lagged { lagged = nil; return old }
            return live()
        }
        func live() -> [AnyAppArms.MenuEntry] {
            [.init(menu: "Calculette", name: "Masquer Calculette", appMenu: true), .init(menu: "Calculette", name: "Réglages…", appMenu: true),
             .init(menu: "Fichier", name: "Imprimer…"), .init(menu: "Fichier", name: "Nouvelle bande"),
             .init(menu: "Présentation", name: history ? "Masquer l’historique" : "Afficher l’historique"),
             .init(menu: "Présentation", name: "Élémentaire", checked: mode == "Élémentaire"),
             .init(menu: "Présentation", name: "Scientifique", checked: mode == "Scientifique"),
             .init(menu: "Présentation", name: "Programmeur", checked: mode == "Programmeur"),
             .init(menu: "Présentation", name: "Convertir", hasSubmenu: true), .init(menu: "Présentation", name: "Activer le mode plein écran"),
             .init(menu: "Présentation", name: "Partager le calcul…"), .init(menu: "Édition", name: "Coller"), .init(menu: "Aide", name: "Aide Calculette")]
        }
        func scene() -> DesktopScene {
            var controls = [AnyAppArmsTests.control(2, "AXButton", "=")]
            if history { controls += (0..<3).map { AnyAppArmsTests.control(10 + $0, "AXButton", "Calcul \($0)", y: 2 + $0) } }
            if mode == "Scientifique" { controls += ["sin", "cos", "tan"].enumerated().map { AnyAppArmsTests.control(20 + $0.offset, "AXButton", $0.element, y: 6 + $0.offset) } }
            if mode == "Programmeur" { controls += ["AND", "OR", "XOR"].enumerated().map { AnyAppArmsTests.control(30 + $0.offset, "AXButton", $0.element, y: 6 + $0.offset) } }
            if withTabs {
                for (i, name) in ["Récents", "Favoris du jour"].enumerated() {
                    var t = AnyAppArmsTests.control(40 + i, "AXTab", name, y: 12 + i); t.selected = tab == name; controls.append(t)
                }
            }
            return .init(revision: UUID(), bundleID: "com.apple.calculator", windowTitle: dialog ? "Imprimer" : "Calculette", controls: controls,
                         windowURL: "", windowFrame: CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        func perform(_ gesture: AnyAppArms.Gesture, _ pinned: ApplicationControlReference?) -> AnyAppArms.Outcome {
            let before = scene()
            switch gesture {
            case .open: return .init(state: "completed", proof: true, summary: "devant")
            case .menu(_, let item):
                pressed.append(item)
                if lagging { lagged = live() }
                switch item {
                // une seule commande dont le nom change : la presser bascule, quel que soit le nom lu
                case "Afficher l’historique", "Masquer l’historique": history.toggle()
                case "Élémentaire", "Scientifique", "Programmeur": mode = item
                case "Imprimer…": dialog = true
                default: break
                }
            case .dismiss: pressed.append("Échap"); if dismissCloses { dialog = false }
            case .click:
                if let label = pinned?.label { pressed.append("onglet " + label); tab = label }
            default: break
            }
            let proof = AnyAppArms.meaningfulChange(from: before, to: scene(), target: nil) || pinned != nil
            return .init(state: proof ? "completed" : "unproven", proof: proof, summary: "")
        }
    }
    static let calculator = MacApp(name: "Calculette", bundleID: "com.apple.calculator", url: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
    private func bench(_ fake: FakeApp, store: ActionListStore, app: MacApp = DiscoveryBenchTests.calculator) -> DiscoveryBench {
        DiscoveryBench(app: app, store: store, environment: .init(
            perform: { g, p in fake.perform(g, p) }, observe: { fake.scene() }, menus: { only in fake.menus().filter { only == nil || $0.menu == only } },
            interruption: { fake.stopAfter.map { fake.pressed.count >= $0 } == true ? "arrêté par toi (stop)" : nil }))
    }

    @Test("Bascules, choix cochés et commandes « … » : essayés, défaits, prouvés, rangés « sûrs » ; le reste jamais touché")
    func safeGestures() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let fake = FakeApp()
        let report = await bench(fake, store: store).run()
        #expect(fake.pressed == ["Imprimer…", "Échap", "Afficher l’historique", "Masquer l’historique", "Scientifique", "Élémentaire", "Programmeur", "Élémentaire"])
        #expect(Set(report.proven) == ["Imprimer… (menu Fichier)", "Afficher l’historique (menu Présentation)", "Masquer l’historique (menu Présentation)",
                                       "Scientifique (menu Présentation)", "Programmeur (menu Présentation)"])
        #expect(report.restored && report.stoppedBecause == nil && fake.mode == "Élémentaire" && !fake.history && !fake.dialog)
        let list = try #require(store.load("app-com-apple-calculator"))
        #expect(list.actions.count == 5 && list.actions.allSatisfy { $0.etat == .sure && $0.etapes.first?.action == "menu" })
        for never in ["Masquer Calculette", "Réglages…", "Nouvelle bande", "Convertir", "Activer le mode plein écran", "Partager le calcul…", "Coller", "Aide Calculette"] {
            #expect(!fake.pressed.contains(never), "\(never)")
        }
        #expect(report.text().contains("remise comme avant : oui") && report.text().contains("gestes prouvés : 5"))
    }

    @Test("Une commande retirée à la main par Alex n'est jamais pressée ; une messagerie n'est jamais mise devant")
    func removedAndMessaging() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        var fiche = LearningFiche(targetID: "app:com.apple.calculator", name: "Calculette", kind: .app, category: .macApps, exploredAt: Date(), seconds: 1)
        fiche.commands = [.init(menu: "Fichier", name: "Imprimer…", enabled: true, shortcut: "")]
        try store.save(ActionListFile(app: .init(nom: "Calculette", bundle: "com.apple.calculator", adresse: nil), miseAJour: Date(), actions: ActionListBuilder.menuActions(fiche)), as: "app-com-apple-calculator")
        _ = try store.setRemoved(true, id: ActionListBuilder.identifier("menu", "Fichier Imprimer…"), in: "app-com-apple-calculator")
        let fake = FakeApp()
        _ = await bench(fake, store: store).run()
        #expect(!fake.pressed.contains("Imprimer…") && fake.pressed.contains("Scientifique"))
        let messaging = FakeApp()
        let report = await bench(messaging, store: store, app: MacApp(name: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", url: URL(fileURLWithPath: "/Applications/WhatsApp.app"))).run()
        #expect(messaging.pressed.isEmpty && report.stoppedBecause?.contains("messagerie") == true)
    }

    @Test("Menus en retard (comme la vraie Calculette) : le choix d'avant est recoché, la bascule rebasculée, tout est remis")
    func laggingMenus() async {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let fake = FakeApp(); fake.lagging = true
        let report = await bench(fake, store: store).run()
        #expect(fake.pressed == ["Imprimer…", "Échap", "Afficher l’historique", "Afficher l’historique", "Scientifique", "Élémentaire", "Programmeur", "Élémentaire"])
        #expect(report.restored && report.stoppedBecause == nil && fake.mode == "Élémentaire" && !fake.history && !fake.dialog)
        #expect(report.proven.contains("Afficher l’historique (menu Présentation)") && report.proven.contains("Scientifique (menu Présentation)"))
    }

    @Test("Un geste qu'on ne peut pas défaire arrête le banc aussitôt, sans rien essayer d'autre")
    func stopsWhenNotRestored() async {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let fake = FakeApp(); fake.dismissCloses = false
        let report = await bench(fake, store: store).run()
        #expect(!report.restored && report.stoppedBecause?.contains("Imprimer…") == true)
        #expect(fake.pressed == ["Imprimer…", "Échap", "Échap"])
        #expect(report.proven.isEmpty && store.load("app-com-apple-calculator") == nil)
    }

    @Test("« Stop » (ou une autre app devant) arrête le banc entre deux gestes")
    func stopsWhenInterrupted() async {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let fake = FakeApp(); fake.stopAfter = 2
        let report = await bench(fake, store: store).run()
        #expect(report.stoppedBecause?.contains("arrêté") == true && fake.pressed == ["Imprimer…", "Échap"])
    }

    @Test("Les onglets : essayés puis remis sur l'onglet d'avant ; jamais dans une messagerie")
    func tabs() async {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let fake = FakeApp(); fake.withTabs = true
        let report = await bench(fake, store: store).run()
        #expect(fake.tab == "Récents" && fake.pressed.suffix(2) == ["onglet Favoris du jour", "onglet Récents"] && report.restored)
        #expect(report.proven.contains { $0.hasPrefix("onglet ") })
        let messaging = FakeApp(); messaging.withTabs = true
        _ = await bench(messaging, store: store, app: MacApp(name: "Signal", bundleID: "org.whispersystems.signal-desktop", url: URL(fileURLWithPath: "/Applications/Signal.app"))).run()
        #expect(!messaging.pressed.contains { $0.hasPrefix("onglet") })
    }

    @Test("Essai réel, lancé à la main seulement : le banc sur la vraie Calculette, puis l'app exactement comme avant",
          .enabled(if: ProcessInfo.processInfo.environment["VA_ESSAI_REEL"] == "1"))
    func realCalculator() async throws {
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }   // jamais les vraies listes
        let app = try #require(MacAppDirectory.installed().first { $0.bundleID == "com.apple.calculator" })
        let arms = AnyAppArms(app: app)
        let wasRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
        _ = await arms.perform(.open)
        // les menus d'une app qui vient de s'ouvrir : attendre deux lectures pareilles
        var stable = AnyAppArms.menuEntries(bundleID: app.bundleID)
        for _ in 0..<10 {
            try await Task.sleep(for: .milliseconds(200))
            let again = AnyAppArms.menuEntries(bundleID: app.bundleID)
            if again == stable, !again.isEmpty { break }
            stable = again
        }
        let marksBefore = DiscoveryBench.marks(stable)
        let sceneBefore = try arms.observe()
        let report = await DiscoveryBench(app: app, store: store, environment: .init(
            perform: { g, p in await arms.perform(g, pinned: p) }, observe: { try arms.observe() },
            menus: { only in AnyAppArms.menuEntries(bundleID: app.bundleID, only: only) },
            interruption: {
                let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                return front == app.bundleID ? nil : "une autre app est passée devant"
            })).run()
        let marksAfter = DiscoveryBench.marks(AnyAppArms.menuEntries(bundleID: app.bundleID))
        let sceneAfter = try arms.observe()
        // les coches : celles des commandes présentes avant ET après (une commande cachée « Option » va et vient), et
        // l'ensemble des commandes cochées ; la fenêtre : son état complet (titre, cadre, chaque contrôle et sa sélection)
        func sameMarks(_ a: [String: Bool], _ b: [String: Bool]) -> Bool {
            a.allSatisfy { b[$0.key] == nil || b[$0.key] == $0.value } && Set(a.filter(\.value).keys) == Set(b.filter(\.value).keys)
        }
        let sameWindow = AnyAppArms.state(sceneBefore) == AnyAppArms.state(sceneAfter)
        let same = sameMarks(marksBefore, marksAfter) && sameWindow
        var text = report.text()
        text += "\nVérification indépendante après le banc : coches des menus identiques : \(sameMarks(marksBefore, marksAfter) ? "oui" : "non") ; fenêtre identique (état complet) : \(sameWindow ? "oui" : "non").\n"
        let differing = Set(marksBefore.keys).union(marksAfter.keys).filter { marksBefore[$0] != marksAfter[$0] }.sorted()
        text += "Coches différentes : " + differing.map { "\($0) avant \(marksBefore[$0].map { $0 ? "✓" : "·" } ?? "absent") après \(marksAfter[$0].map { $0 ? "✓" : "·" } ?? "absent")" }.joined(separator: " ; ") + "\n"
        // relu après une validation du menu (une seconde plus tard, menu toujours fermé)
        try await Task.sleep(for: .milliseconds(1500))
        let marksLater = DiscoveryBench.marks(AnyAppArms.menuEntries(bundleID: app.bundleID))
        text += "Coches relues 1,5 s plus tard identiques à avant : \(sameMarks(marksBefore, marksLater) ? "oui" : "non")\n"
        text += "Liste (dossier d'essai) : " + (store.load("app-com-apple-calculator")?.actions.map { "\($0.nom) [\($0.etat.title)]" }.joined(separator: " ; ") ?? "vide") + "\n"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text.write(to: folder.appendingPathComponent("essai-calculette.txt"), atomically: true, encoding: .utf8)
        // refermer seulement si tout est comme avant (sinon la laisser ouverte, pour la voir et la remettre)
        if !wasRunning, report.restored, same { NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.terminate() }
        #expect(report.restored && same, "la Calculette doit être exactement comme avant")
        #expect(!report.proven.isEmpty, "au moins un geste prouvé")
    }

    @Test("Diagnostic réel, lancé à la main seulement : les coches de la Calculette, et son mode remis sur Élémentaire",
          .enabled(if: ProcessInfo.processInfo.environment["VA_DIAG_CALCULETTE"] == "1"))
    func realCalculatorDiagnostic() async throws {
        let app = try #require(MacAppDirectory.installed().first { $0.bundleID == "com.apple.calculator" })
        let arms = AnyAppArms(app: app)
        var lines: [String] = []
        func marks(_ label: String) {
            let entries = AnyAppArms.menuEntries(bundleID: app.bundleID, only: "Présentation")
            lines.append(label + " : " + entries.filter { ["Élémentaire", "Scientifique", "Programmeur", "Notes mathématiques", "Mode NPI"].contains($0.name) }
                .map { "\($0.name)\($0.checked ? " ✓" : "") g\($0.group)" }.joined(separator: ", "))
        }
        _ = await arms.perform(.open)
        try await Task.sleep(for: .milliseconds(800))
        marks("à l'ouverture")
        let before = try arms.observe()
        lines.append("fenêtre : « \(before.windowTitle) » \(before.windowFrame.map { "\($0)" } ?? "?") ; \(before.controls.count) contrôles")
        let toScientific = await arms.perform(.menu("Présentation", item: "Scientifique"))
        try await Task.sleep(for: .milliseconds(1000))
        lines.append("Scientifique : \(toScientific.state) preuve \(toScientific.proof) \(toScientific.reason ?? "")")
        marks("après Scientifique (menu fermé)")
        let back = await arms.perform(.menu("Présentation", item: "Élémentaire"))
        try await Task.sleep(for: .milliseconds(1000))
        lines.append("Élémentaire : \(back.state) preuve \(back.proof) \(back.reason ?? "")")
        marks("après Élémentaire")
        let after = try arms.observe()
        lines.append("fenêtre : « \(after.windowTitle) » \(after.windowFrame.map { "\($0)" } ?? "?") ; \(after.controls.count) contrôles")
        let a = AnyAppArms.state(before), b = AnyAppArms.state(after)
        lines.append("état identique : \(a == b) ; différences : \(Set(a).symmetricDifference(Set(b)).prefix(8).map { String($0.prefix(60)) })")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("diag-calculette.txt"), atomically: true, encoding: .utf8)
    }

    @Test("Ce qui est sans risque, et ce qui ne l'est jamais")
    func kinds() {
        let all = FakeApp().menus()
        func kind(_ menu: String, _ name: String, checked: Bool = false) -> DiscoveryBench.Kind? {
            DiscoveryBench.kind(of: .init(menu: menu, name: name, checked: checked), in: all)
        }
        #expect(kind("Présentation", "Afficher la barre latérale") == .toggle(counterpart: "masquer la barre laterale"))
        #expect(kind("View", "Zoom In") == .toggle(counterpart: "zoom out"))
        #expect(kind("Fichier", "Exporter au format PDF…") == .dialog)
        #expect(kind("Présentation", "Scientifique") == .choice)
        for (menu, name) in [("Fichier", "Fermer l’onglet"), ("Fichier", "Nouvelle fenêtre"), ("Format", "Gras"), ("Aide", "Aide Safari"),
                             ("Fichier", "Épingler la note"), ("Présentation", "Activer le mode plein écran"), ("Fichier", "Imprimer"), ("Édition", "Coller"),
                             ("Fichier", "Nouveau dossier intelligent…"), ("Fichier", "Importer dans Notes…"),
                             ("Présentation", "Afficher dans le Finder"), ("View", "Show in Finder"), ("Présentation", "Recharger la page"),
                             ("Fichier", "Se déconnecter…"), ("Fichier", "Sign Out"), ("Présentation", "Marquer tout comme lu")] {
            #expect(kind(menu, name) == nil, "\(menu) › \(name)")
        }
        // un choix : seulement dans le MÊME groupe qu'une coche (relecture à froid : « Recharger » à côté d'une coche)
        let grouped: [AnyAppArms.MenuEntry] = [.init(menu: "Affichage", name: "Toujours afficher la barre", checked: true, group: 0),
                                               .init(menu: "Affichage", name: "Grande vue", group: 0), .init(menu: "Affichage", name: "Faire pivoter le texte", group: 1)]
        #expect(DiscoveryBench.kind(of: grouped[1], in: grouped) == .choice)
        #expect(DiscoveryBench.kind(of: grouped[2], in: grouped) == nil)
        // les menus personnels ne sont même pas lus par le banc (profils, historique, fenêtres)
        let personal: [AnyAppArms.MenuEntry] = [.init(menu: "Profils", name: "Personne Fictive"), .init(menu: "Historique", name: "Une page"),
                                                .init(menu: "Présentation", name: "Copier « Projet »"), .init(menu: "Présentation", name: "Zoom avant")]
        #expect(DiscoveryBench.withoutPersonal(personal).map(\.name) == ["Zoom avant"])
    }
}


@MainActor @Suite("Porte : la voix relayée par Ana lance le banc découverte (D35)", .serialized)
struct DiscoveryDoorTests {
    typealias Engine = AssistantV2Tests.Engine
    private func request(_ method: String, _ params: [String: AssistantJSON]) -> AssistantRequest { .init(id: UUID().uuidString, method: method, params: .object(params)) }
    private func result(_ r: AssistantJSON) -> [String: AssistantJSON]? { r.object?["result"]?.object }
    private func code(_ r: AssistantJSON) -> String? { r.object?["error"]?.object?["code"]?.string }

    @Test("start_discovery : une app confiée ou connue lance le banc ; une app non confiée est refusée ; status dit s'il tourne")
    func start() async {
        var started: [String] = []
        var running = false
        var adapter = Engine([]).adapter()
        adapter.installedApps = { [AnyAppArmsTests.notes, AnyAppDoorTests.spotify, MenuAndReleaseTests.safari] }
        adapter.entrustedApps = { ["com.apple.Notes"] }
        adapter.startDiscovery = { app -> AssistantBridgeError? in started.append(app.bundleID); running = true; return nil }
        adapter.discoveryRunning = { running }
        let c = AssistantCoordinator(adapter: adapter, actionLists: ActionListTests.temporaryStore()); c.activate()
        let ok = await c.handle(request("start_discovery", ["session": .string(c.session), "app": .string("bundle:com.apple.Notes")]))
        #expect(result(ok)?["state"]?.string == "started" && started == ["com.apple.Notes"])
        #expect(result(await c.handle(request("status", [:])))?["discovery_running"]?.bool == true)
        #expect(code(await c.handle(request("start_discovery", ["session": .string(c.session), "app": .string("bundle:com.spotify.client")]))) == "app_not_entrusted")
        _ = await c.handle(request("start_discovery", ["session": .string(c.session), "app": .string("safari")]))
        #expect(started == ["com.apple.Notes", "com.apple.Safari"])
        adapter.startDiscovery = { _ in .init(code: "human_absent", message: "Personne n'est au Mac.") }
        let busy = AssistantCoordinator(adapter: adapter, actionLists: ActionListTests.temporaryStore()); busy.activate()
        #expect(code(await busy.handle(request("start_discovery", ["session": .string(busy.session), "app": .string("bundle:com.apple.Notes")]))) == "human_absent")
        // pendant le banc, aucune IA ne lit l'écran (une lecture mettrait l'app devant)
        #expect(code(await c.handle(request("scene", ["session": .string(c.session), "app": .string("safari")]))) == "busy")
    }
}

/// Bug transmis par la session d'Ana (06/12) : « Enregistrer sous » et « Ouvrir » restaient ouverts, Échap ne les atteignait
/// pas et leurs boutons n'étaient pas lus. Une fenêtre Safari avec sa feuille, telle que la lecture la rend.
@MainActor final class SheetWindow {
    var sheet = true, nested = false, cancelWorks = true, cancelReadable = true, cancelName = "Annuler", menuOpen = false
    var presses: [String] = [], keys: [CGKeyCode] = []
    func scene() -> DesktopScene {
        func control(_ id: Int, _ role: String, _ label: String, parents: [Int], x: Double, y: Double) -> DesktopControl {
            .init(id: id, role: role, label: label, value: "", actions: ["AXPress"], editable: role == "AXTextField", enabled: true,
                  frame: CGRect(x: x, y: y, width: 100, height: 24), parentPath: parents)
        }
        var controls = [control(1, "AXButton", "Annuler", parents: [100], x: 900, y: 20),     // un bouton de la page, hors feuille
                        control(2, "AXLink", "Accueil", parents: [100], x: 20, y: 20)]
        var ids: Set<Int> = [], cancelIDs: Set<Int> = []
        if sheet {
            ids.insert(-1)
            controls += [control(10, "AXTextField", "Enregistrer sous :", parents: [-1], x: 300, y: 300),
                         control(11, "AXButton", "Enregistrer", parents: [-1], x: 600, y: 500)]
            if cancelReadable { controls.append(control(12, "AXButton", cancelName, parents: [-1], x: 480, y: 500)); cancelIDs.insert(12) }
            if nested {
                ids.insert(-2)
                controls += [control(20, "AXTextField", "Nom du dossier", parents: [-1, -2], x: 350, y: 350),
                             control(21, "AXButton", "Créer", parents: [-1, -2], x: 560, y: 420),
                             control(22, "AXButton", "Annuler", parents: [-1, -2], x: 450, y: 420)]
            }
            // la liste « Format » de la feuille, ouverte
            if menuOpen { controls += [control(30, "AXMenuItem", "Texte brut", parents: [-1], x: 400, y: 320)] }
        }
        return .init(revision: UUID(), bundleID: SupportedApplication.safari.bundleID, windowTitle: "Page d'essai", controls: controls,
                     windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900), windowIdentity: "w", documentIdentity: "", focusedControlID: nil,
                     sheetIDs: ids, sheetCancelIDs: cancelIDs, sheetCount: sheet ? (nested ? 2 : 1) : 0)
    }
    func pilot() -> ApplicationMission {
        let mission = ApplicationMission(sceneProvider: { _ in self.scene() },
                                         controlActivator: { item, _ in
                                             self.presses.append(item.label)
                                             guard self.cancelWorks else { return }
                                             if item.id == 22 { self.nested = false } else if item.id == 12 { self.sheet = false }
                                         },
                                         fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
        mission.keyPresser = { code in self.keys.append(code); if code == 53 { self.menuOpen = false } }
        return mission
    }
}

@MainActor @Suite("Feuilles « Enregistrer sous » et « Ouvrir » (bug d'Ana, 06/12)", .serialized)
struct SheetTests {
    @Test("une feuille ouverte est repérée ; son Annuler est celui de la feuille, jamais celui de la page derrière")
    func cancelOfTheSheet() {
        let window = SheetWindow()
        let scene = window.scene()
        #expect(scene.sheetOpen && scene.sheetDepth == 1)
        #expect(scene.sheetCancelButton?.id == 12)
        #expect(scene.inSheet(scene.controls.first { $0.id == 11 }!) && !scene.inSheet(scene.controls.first { $0.id == 1 }!))
        // la feuille désigne elle-même son Annuler : il compte quelle que soit la langue
        window.cancelName = "Abbrechen"
        #expect(window.scene().sheetCancelButton?.label == "Abbrechen")
        // une feuille posée sur une autre (« Nouveau dossier ») : l'Annuler du dessus
        window.cancelName = "Annuler"; window.nested = true
        #expect(window.scene().sheetDepth == 2 && window.scene().sheetCancelButton?.id == 22)
        // aucune feuille : rien à annuler, et le bouton « Annuler » de la page n'est jamais pris pour celui d'une feuille
        window.sheet = false
        #expect(!window.scene().sheetOpen && window.scene().sheetCancelButton == nil && window.scene().sheetDepth == 0)
    }

    @Test("Ana voit la feuille : ses contrôles d'abord, marqués [feuille], et l'en-tête dit que dismiss la referme")
    func anaSeesTheSheet() {
        let window = SheetWindow()
        let compact = CompactScene.build(window.scene(), app: .safari)
        #expect(compact.sheetOpen)
        #expect(compact.text.contains("feuille ouverte") && compact.text.contains("« Annuler »"))
        let first = compact.entries.prefix(3)
        #expect(first.allSatisfy { $0.states.contains("feuille") })
        #expect(Set(first.map(\.name)) == ["Enregistrer sous :", "Enregistrer", "Annuler"])
        // Enregistrer ET Annuler sont visibles : Alex peut faire cliquer l'un ou l'autre
        #expect(compact.entries.contains { $0.name == "Enregistrer" && $0.role == "bouton" })
        window.sheet = false
        let plain = CompactScene.build(window.scene(), app: .safari)
        #expect(!plain.sheetOpen && !plain.text.contains("feuille ouverte") && !plain.entries.contains { $0.states.contains("feuille") })
    }

    @Test("fermer : Annuler de la feuille pressé (jamais Échap, jamais Enregistrer), puis la fermeture est relue")
    func dismissPressesCancel() async throws {
        let window = SheetWindow()
        let proof = try await window.pilot().run(.init(app: .safari, operation: .dismiss), progress: { _ in })
        #expect(window.presses == ["Annuler"] && window.keys.isEmpty)
        #expect(proof.facts["effect"] == "sheet_closed" && proof.facts["sheet_open"] == "false")
        // deux feuilles : la plus haute d'abord, et le compte rendu dit qu'une autre reste ouverte
        let stacked = SheetWindow(); stacked.nested = true
        let first = try await stacked.pilot().run(.init(app: .safari, operation: .dismiss), progress: { _ in })
        #expect(stacked.presses == ["Annuler"] && first.facts["sheet_open"] == "true" && stacked.sheet && !stacked.nested)
        // sans feuille, Échap comme avant
        let plain = SheetWindow(); plain.sheet = false
        _ = try await plain.pilot().run(.init(app: .safari, operation: .dismiss), progress: { _ in })
        #expect(plain.keys == [53] && plain.presses.isEmpty)
    }

    @Test("feuille toujours ouverte après Annuler, ou Annuler illisible : un échec dit tel quel, sans pause et sans Échap")
    func dismissFailsHonestly() async throws {
        let stuck = SheetWindow(); stuck.cancelWorks = false
        await #expect(throws: ApplicationActionError.self) { try await stuck.pilot().run(.init(app: .safari, operation: .dismiss), progress: { _ in }) }
        #expect(stuck.presses == ["Annuler"] && stuck.keys.isEmpty)
        // sans Annuler lisible (une feuille à bouton « Terminé », une langue sans désignation) : Échap comme avant, et la
        // feuille toujours là est un échec dit
        let blind = SheetWindow(); blind.cancelReadable = false
        do { _ = try await blind.pilot().run(.init(app: .safari, operation: .dismiss), progress: { _ in }); Issue.record("aurait dû échouer") }
        catch { #expect(error.localizedDescription.contains("aucun bouton Annuler lisible")) }
        #expect(blind.presses.isEmpty && blind.keys == [53])
    }

    @Test("panneau autonome reconnu comme dans le vrai TextEdit : identifiant open-panel, sans Annuler désigné ni état modal")
    func standalonePanelLikeTextEdit() {
        // relevés réels du 06/12 : « Ouvrir » = AXWindow, identifiant open-panel, rien d'autre ; le document = _NS:31
        #expect(SheetCloser.isPanel(role: "AXWindow", identifier: "open-panel", designatesCancel: false))
        #expect(SheetCloser.isPanel(role: "AXWindow", identifier: "save-panel", designatesCancel: false))
        #expect(SheetCloser.isPanel(role: "AXSheet", identifier: "", designatesCancel: false))
        #expect(SheetCloser.isPanel(role: "AXWindow", identifier: "", designatesCancel: true))
        #expect(!SheetCloser.isPanel(role: "AXWindow", identifier: "_NS:31", designatesCancel: false))
        #expect(!SheetCloser.isPanel(role: "AXGroup", identifier: "open-panel", designatesCancel: true))
    }

    @Test("un menu ouvert dans la feuille : Échap referme le menu, la feuille reste (pas d'Annuler)")
    func menuInsideTheSheetFirst() async throws {
        let window = SheetWindow(); window.menuOpen = true
        #expect(SheetCloser.target(window.scene()) == nil)
        let proof = try await window.pilot().run(.init(app: .safari, operation: .dismiss), progress: { _ in })
        #expect(window.keys == [53] && window.presses.isEmpty && window.sheet && proof.facts["effect"] == "dismissed")
    }

    @Test("la fermeture se prouve par la disparition de la feuille, relue deux fois ; une lecture ratée ne prouve rien")
    func closingIsProvenByTheSheetGoing() async {
        let window = SheetWindow()
        let before = window.scene()
        // boutons manqués par une lecture, mais la feuille est toujours là : pas « refermée »
        let missed = DesktopScene(revision: UUID(), bundleID: before.bundleID, windowTitle: before.windowTitle,
                                  controls: before.controls.filter { $0.id < 10 }, windowFrame: before.windowFrame,
                                  sheetIDs: [-1], sheetCount: 1)
        #expect(await SheetCloser.confirm(after: before, observe: { missed }, pause: .milliseconds(10), seconds: 0.3) == .stillOpen)
        // une seule lecture sans feuille, puis la feuille revient : pas « refermée »
        window.sheet = false; let empty = window.scene(); window.sheet = true; let again = window.scene()
        var reads = [empty, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again, again]
        #expect(await SheetCloser.confirm(after: before, observe: { reads.isEmpty ? again : reads.removeFirst() }, pause: .milliseconds(10), seconds: 0.3) == .stillOpen)
        // deux lectures sans feuille : refermée
        #expect(await SheetCloser.confirm(after: before, observe: { empty }, pause: .milliseconds(10), seconds: 0.3) == .closed(stillOpen: false))
        // l'app n'a plus de fenêtre (panneau « Ouvrir » du lancement refermé) : refermée, pas « toujours ouverte »
        #expect(await SheetCloser.confirm(after: before, observe: { throw DesktopRuntimeError.missingControl }, pause: .milliseconds(10), seconds: 0.3) == .appWithoutWindow)
        // une feuille posée sur une autre : une de moins suffit
        window.nested = true; let stacked = window.scene(); window.nested = false; let one = window.scene()
        #expect(await SheetCloser.confirm(after: stacked, observe: { one }, pause: .milliseconds(10), seconds: 0.3) == .closed(stillOpen: true))
    }

    @Test("jamais pressé : un « Annuler » désigné qui porte un mot risqué ; la feuille du dessous marquée comme ne répondant pas")
    func guardsAroundTheSheet() {
        let window = SheetWindow(); window.cancelName = "Supprimer"
        #expect(SheetCloser.target(window.scene()) == nil)
        window.cancelName = "Annuler"; window.nested = true
        let compact = CompactScene.build(window.scene(), app: .safari)
        let marked = compact.entries.filter { $0.states.contains("feuille") }.map(\.name)
        #expect(Set(marked) == ["Nom du dossier", "Créer", "Annuler"] && marked.count == 3)
        #expect(compact.entries.contains { $0.name == "Enregistrer" && !$0.states.contains("feuille") })
    }

    @Test("« Enregistrer » d'une feuille : la garde lit la question de la feuille, pas le document derrière ni la liste des fichiers")
    func saveButtonReadsTheSheetOnly() {
        let window = SheetWindow()
        func text(_ id: Int, _ label: String, parents: [Int], collection: Bool = false) -> DesktopControl {
            .init(id: id, role: "AXStaticText", label: label, value: "", actions: [], editable: false, enabled: true,
                  collectionPath: collection ? ["50|AXOutline|"] : nil, parentPath: parents)
        }
        let base = window.scene()
        func scene(_ extra: [DesktopControl]) -> DesktopScene {
            DesktopScene(revision: UUID(), bundleID: base.bundleID, windowTitle: "Partager le budget", controls: base.controls + extra,
                         windowFrame: base.windowFrame, sheetIDs: base.sheetIDs, sheetCancelIDs: base.sheetCancelIDs, sheetCount: 1)
        }
        let save = base.controls.first { $0.id == 11 }!
        // un mot risqué dans la page derrière, ou un nom de fichier dans la liste de la feuille : Enregistrer permis
        #expect(AnyAppArms.refusal(for: .click(nil), control: save, scene: scene([text(40, "Envoyer à tous", parents: [100]),
                                                                                   text(41, "Paiement juin.pdf", parents: [-1], collection: true)])) == nil)
        // la question de la feuille elle-même : refus
        #expect(AnyAppArms.refusal(for: .click(nil), control: save, scene: scene([text(42, "Remplacer le fichier existant ?", parents: [-1])]))?.code == "protected_action")
        // hors feuille, un « Enregistrer » lit toute la fenêtre, titre compris, comme avant
        let plain = DesktopControl(id: 60, role: "AXButton", label: "Enregistrer", value: "", actions: ["AXPress"], editable: false, enabled: true, parentPath: [100])
        #expect(AnyAppArms.refusal(for: .click(nil), control: plain, scene: scene([]))?.code == "protected_action")
    }

    @Test("Essai réel, lancé à la main seulement : TextEdit, son panneau « Ouvrir » et sa feuille « Enregistrer » lus puis refermés par Annuler",
          .enabled(if: ProcessInfo.processInfo.environment["VA_ESSAI_FEUILLE"] == "1"))
    func realTextEditSheets() async throws {
        let app = try #require(MacAppDirectory.installed().first { $0.bundleID == "com.apple.TextEdit" })
        // jamais sur les documents d'Alex : seulement si TextEdit est fermé ; aucun texte tapé, rien d'enregistré
        try #require(NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty, "TextEdit doit être fermé avant l'essai")
        let arms = AnyAppArms(app: app)
        var lines: [String] = [], seen = 0, closed = 0, saveSheetSeen = false, openPanelSeen = false, saveListed = false
        func describe(_ label: String, _ scene: DesktopScene) {
            let compact = CompactScene.build(scene, appKey: "bundle:\(app.bundleID)", appName: app.name)
            let cancel = scene.sheetCancelButton
            lines.append("\(label) : feuille ouverte : \(scene.sheetOpen ? "oui" : "non") ; profondeur \(scene.sheetDepth) ; Annuler : \(cancel?.label ?? "aucun")"
                         + " (désigné par la feuille : \(cancel.map { scene.sheetCancelIDs.contains($0.id) } == true ? "oui" : "non")) ; \(scene.controls.count) contrôles lus")
            lines.append("  contrôles [feuille] : " + compact.entries.filter { $0.states.contains("feuille") }.map { "\($0.role) « \($0.name) »" }.joined(separator: ", "))
            lines.append("  en-tête : " + compact.header.joined(separator: " | "))
            lines.append("  fenêtre active : " + focusedWindow())
        }
        /// ce que macOS dit de la fenêtre active : rôle, sous-rôle, Annuler désigné, modale
        func focusedWindow() -> String {
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.processIdentifier else { return "app fermée" }
            func value(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; AXUIElementCopyAttributeValue(e, a as CFString, &v); return v }
            guard let f = value(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute) else { return "aucune" }
            let w = f as! AXUIElement
            return "\(value(w, kAXRoleAttribute) as? String ?? "") \(value(w, kAXSubroleAttribute) as? String ?? "") ; Annuler désigné : \(value(w, kAXCancelButtonAttribute) != nil ? "oui" : "non") ; modale : \((value(w, "AXModal") as? Bool).map { $0 ? "oui" : "non" } ?? "?")"
        }
        func waitSheet(_ open: Bool) async -> DesktopScene? {
            for _ in 0..<20 {
                if let scene = try? arms.observe(), scene.sheetOpen == open { return scene }
                try? await Task.sleep(for: .milliseconds(200))
            }
            return nil
        }
        /// fermée : relue sans feuille, ou l'app n'a plus aucune fenêtre (le panneau du lancement refermé)
        func closedAfter() async -> Bool {
            if await waitSheet(false) != nil { return true }
            var windowless = 0
            for _ in 0..<5 {
                do { _ = try arms.observe(); windowless = 0 } catch DesktopRuntimeError.missingControl { windowless += 1 } catch {}
                if windowless >= 2 { return true }
                try? await Task.sleep(for: .milliseconds(200))
            }
            return false
        }
        func close(_ label: String, _ scene: DesktopScene) async {
            seen += 1
            describe(label, scene)
            let outcome = await arms.perform(.dismiss)
            let after: Bool? = await closedAfter() ? true : nil
            // le bouton pressé doit être l'Annuler (jamais Enregistrer ni Ouvrir)
            if outcome.state == "completed", after != nil, scene.sheetCancelButton.map({ outcome.summary.contains("« \($0.label) »") }) == true,
               ["annuler", "cancel"].contains(ApplicationTargetResolver.normalized(scene.sheetCancelButton?.label ?? "")) { closed += 1 }
            lines.append("  fermer : \(outcome.state) — \(outcome.summary) ; feuille relue fermée : \(after != nil ? "oui" : "non") ; ensuite, fenêtre active : \(focusedWindow())")
        }
        func press(_ prefix: String, excluding: String? = nil) -> String? {
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.processIdentifier,
                  let entry = AnyAppArms.menuEntries(bundleID: app.bundleID).first(where: { $0.enabled && $0.name.hasPrefix(prefix) && !(excluding.map($0.name.hasPrefix) ?? false) }),
                  case .success(let element) = AnyAppArms.menuItem(pid: pid, menu: entry.menu, item: entry.name),
                  AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else { return nil }
            return entry.menu + " > " + entry.name
        }
        _ = await arms.perform(.open)
        // 1. au lancement, TextEdit montre souvent son panneau « Ouvrir »
        if let panel = await waitSheet(true) { await close("Panneau au lancement", panel) } else { lines.append("Panneau au lancement : aucun") }
        // 2. un document vide, puis « Enregistrer… » : la feuille
        lines.append("Menu : " + (press("Nouveau") ?? "« Nouveau » introuvable"))
        // la fenêtre du document, puis un menu validé (les menus ne se mettent à jour qu'à leur relecture)
        for _ in 0..<15 { if let scene = try? arms.observe(), !scene.sheetOpen { break }; try await Task.sleep(for: .milliseconds(200)) }
        var saved: String?
        for _ in 0..<10 where saved == nil {
            saved = press("Enregistrer", excluding: "Enregistrer sous")
            if saved == nil { try await Task.sleep(for: .milliseconds(300)) }
        }
        lines.append("Menu : " + (saved ?? "« Enregistrer… » introuvable"))
        if let sheet = await waitSheet(true) {
            saveSheetSeen = true
            saveListed = CompactScene.build(sheet, appKey: "bundle:\(app.bundleID)", appName: app.name).entries.contains { $0.name == "Enregistrer" && $0.states.contains("feuille") }
            await close("Feuille « Enregistrer »", sheet)
        } else { lines.append("Feuille « Enregistrer » : pas vue") }
        // 3. « Ouvrir… » depuis le menu
        lines.append("Menu : " + (press("Ouvrir") ?? "« Ouvrir… » introuvable"))
        if let panel = await waitSheet(true) { openPanelSeen = true; await close("Panneau « Ouvrir »", panel) } else { lines.append("Panneau « Ouvrir » : pas vu") }
        let text = "Essai des feuilles dans TextEdit, \(Date())\nfeuilles vues : \(seen) ; refermées par Annuler : \(closed)\n" + lines.joined(separator: "\n") + "\n"
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text.write(to: folder.appendingPathComponent("essai-feuilles.txt"), atomically: true, encoding: .utf8)
        // refermer TextEdit seulement si tout s'est refermé (document vide, jamais modifié : aucune question)
        if seen == closed { NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.terminate() }
        #expect(saveSheetSeen && saveListed, "la feuille « Enregistrer » doit être lue, avec son bouton Enregistrer marqué [feuille]")
        #expect(openPanelSeen, "le panneau « Ouvrir » doit être repéré")
        #expect(seen > 0 && seen == closed, "chaque feuille vue doit être refermée par son Annuler")
    }

    @Test("Diagnostic réel, lancé à la main seulement : la structure des panneaux « Ouvrir » et « Enregistrer » de TextEdit",
          .enabled(if: ProcessInfo.processInfo.environment["VA_DIAG_FEUILLE"] == "1"))
    func realTextEditDiagnostic() async throws {
        let app = try #require(MacAppDirectory.installed().first { $0.bundleID == "com.apple.TextEdit" })
        try #require(NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty, "TextEdit doit être fermé avant l'essai")
        let arms = AnyAppArms(app: app)
        var lines: [String] = []
        func str(_ e: AXUIElement, _ a: String) -> String { var v: AnyObject?; AXUIElementCopyAttributeValue(e, a as CFString, &v); return (v as? String) ?? "" }
        func dump(_ e: AXUIElement, depth: Int, budget: inout Int) {
            guard budget > 0, depth <= 9 else { return }
            budget -= 1
            var names: CFArray?; AXUIElementCopyAttributeNames(e, &names)
            let attrs = (names as? [String]) ?? []
            var pid: pid_t = 0; AXUIElementGetPid(e, &pid)
            let role = str(e, kAXRoleAttribute)
            let label = [str(e, kAXTitleAttribute), str(e, kAXDescriptionAttribute)].filter { !$0.isEmpty }.joined(separator: " / ")
            let indent = String(repeating: "  ", count: depth)
            var line = indent + "\(role) \(str(e, kAXSubroleAttribute)) « \(label.prefix(40)) » pid=\(pid)"
            for wanted in ["AXCancelButton", "AXDefaultButton", "AXFocused", "AXMain", "AXModal"] where attrs.contains(wanted) { line += " [\(wanted)]" }
            lines.append(line)
            if ["AXOutline", "AXList", "AXTable", "AXBrowser", "AXScrollArea", "AXWebArea", "AXTextArea"].contains(role) { lines.append(indent + "  (contenu non lu)"); return }
            var kids: AnyObject?; AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &kids)
            for kid in (kids as? [AXUIElement]) ?? [] { dump(kid, depth: depth + 1, budget: &budget) }
        }
        func state(_ title: String) {
            lines.append("== \(title) — app devant : \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "aucune")")
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.processIdentifier else { lines.append("TextEdit ne tourne pas"); return }
            let root = AXUIElementCreateApplication(pid)
            var focused: AnyObject?; AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &focused)
            if let f = focused {
                let w = f as! AXUIElement
                func value(_ a: String) -> AnyObject? { var v: AnyObject?; AXUIElementCopyAttributeValue(w, a as CFString, &v); return v }
                // ce qui distingue un panneau d'une fenêtre de document : les VALEURS, pas les noms d'attributs (06/12)
                let cancel = value(kAXCancelButtonAttribute).map { CFGetTypeID($0) == AXUIElementGetTypeID() ? str($0 as! AXUIElement, kAXTitleAttribute) : "\($0)" }
                lines.append("fenêtre active : \(str(w, kAXRoleAttribute)) \(str(w, kAXSubroleAttribute)) « \(str(w, kAXTitleAttribute)) » ; Annuler désigné : \(cancel ?? "aucun")"
                             + " ; défaut désigné : \(value(kAXDefaultButtonAttribute) != nil ? "oui" : "non") ; modale : \(value("AXModal").map { "\($0)" } ?? "?")"
                             + " ; identifiant : \(str(w, kAXIdentifierAttribute))")
            }
            else { lines.append("fenêtre active : aucune") }
            var windows: AnyObject?; AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &windows)
            for (i, w) in ((windows as? [AXUIElement]) ?? []).enumerated() {
                var budget = 160
                lines.append("-- fenêtre \(i + 1)")
                dump(w, depth: 0, budget: &budget)
            }
            if let scene = try? arms.observe() {
                lines.append("lecture VoiceAction : feuille ouverte \(scene.sheetOpen) ; feuilles \(scene.sheetCount) ; profondeur \(scene.sheetDepth) ; \(scene.controls.count) contrôles ; boutons : "
                             + scene.controls.filter { $0.role == "AXButton" }.prefix(25).map { "« \($0.label) »" }.joined(separator: ", "))
            } else { lines.append("lecture VoiceAction : impossible") }
            lines.append("menu Fichier : " + AnyAppArms.menuEntries(bundleID: app.bundleID, only: "Fichier").map { "\($0.name)\($0.enabled ? "" : " (grisé)")" }.joined(separator: " ; "))
        }
        func press(_ prefix: String, excluding: String? = nil) -> String {
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.processIdentifier,
                  let entry = AnyAppArms.menuEntries(bundleID: app.bundleID).first(where: { $0.enabled && $0.name.hasPrefix(prefix) && !(excluding.map($0.name.hasPrefix) ?? false) }),
                  case .success(let element) = AnyAppArms.menuItem(pid: pid, menu: entry.menu, item: entry.name) else { return "« \(prefix) » introuvable ou grisé" }
            return "\(entry.menu) > \(entry.name) : \(AXUIElementPerformAction(element, kAXPressAction as CFString).rawValue)"
        }
        /// refermer sans rien enregistrer : appuyer sur un bouton nommé Annuler/Cancel où qu'il soit
        func cancelAnywhere() -> String {
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.processIdentifier else { return "pas d'app" }
            var queue: [AXUIElement] = [AXUIElementCreateApplication(pid)], visited = 0
            while !queue.isEmpty, visited < 3000 {
                let e = queue.removeFirst(); visited += 1
                if str(e, kAXRoleAttribute) == "AXButton", ["annuler", "cancel"].contains(ApplicationTargetResolver.normalized(str(e, kAXTitleAttribute))) {
                    return "Annuler pressé : \(AXUIElementPerformAction(e, kAXPressAction as CFString).rawValue)"
                }
                if ["AXMenuBar", "AXOutline", "AXList", "AXTable", "AXBrowser", "AXWebArea", "AXTextArea"].contains(str(e, kAXRoleAttribute)) { continue }
                var kids: AnyObject?; AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &kids)
                queue += (kids as? [AXUIElement]) ?? []
            }
            return "aucun Annuler trouvé (\(visited) nœuds)"
        }
        _ = await arms.perform(.open)
        try await Task.sleep(for: .seconds(2))
        state("au lancement")
        lines.append("action : " + cancelAnywhere()); try await Task.sleep(for: .seconds(1))
        lines.append("action : " + press("Nouveau")); try await Task.sleep(for: .seconds(1))
        state("après Nouveau")
        lines.append("action : " + press("Enregistrer", excluding: "Enregistrer sous")); try await Task.sleep(for: .milliseconds(1500))
        state("après Enregistrer…")
        lines.append("action : " + cancelAnywhere()); try await Task.sleep(for: .seconds(1))
        lines.append("action : " + press("Ouvrir")); try await Task.sleep(for: .milliseconds(1500))
        state("après Ouvrir…")
        lines.append("action : " + cancelAnywhere()); try await Task.sleep(for: .seconds(1))
        state("à la fin")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(to: folder.appendingPathComponent("diag-feuilles.txt"), atomically: true, encoding: .utf8)
        // document vide jamais modifié : TextEdit se ferme sans question ; sinon fermeture forcée (rien à perdre)
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
        running?.terminate()
        for _ in 0..<15 where running?.isTerminated == false { try await Task.sleep(for: .milliseconds(200)) }
        if running?.isTerminated == false { running?.forceTerminate() }
    }
}

@Suite("Présence d'Alex : les gestes simulés par VoiceAction ne comptent pas (revue de sécurité, 06/12)")
struct SyntheticInputTests {
    @Test("un événement arrivé pendant ou juste après un geste de VoiceAction ne prouve pas qu'Alex est là")
    func ownGesturesAreNotPresence() {
        let now = Date()
        // dernier geste simulé il y a 10 s ; dernier événement système il y a 10 s : c'est peut-être le nôtre
        #expect(SyntheticInput.humanSeconds(lastEventSecondsAgo: 10, lastSynthetic: now.addingTimeInterval(-10), now: now) == .infinity)
        // dernier événement 0,3 s après notre geste : encore le nôtre (marge)
        #expect(SyntheticInput.humanSeconds(lastEventSecondsAgo: 9.7, lastSynthetic: now.addingTimeInterval(-10), now: now) == .infinity)
        // une vraie frappe 5 s après notre dernier geste : Alex est là depuis 5 s
        #expect(SyntheticInput.humanSeconds(lastEventSecondsAgo: 5, lastSynthetic: now.addingTimeInterval(-10), now: now) == 5)
        // aucun geste simulé : la mesure du système telle quelle
        #expect(SyntheticInput.humanSeconds(lastEventSecondsAgo: 30, lastSynthetic: .distantPast, now: now) == 30)
        #expect(SyntheticInput.humanSeconds(lastEventSecondsAgo: .infinity, lastSynthetic: .distantPast, now: now) == .infinity)
    }

    @Test("garde-fou : aucun événement n'est posté par l'app sans passer par postSynthetic")
    func everyPostIsMarked() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("VoiceAction")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        #expect(files.count > 50)
        var raw: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (number, line) in text.components(separatedBy: "\n").enumerated() where !line.contains("func postSynthetic") {
                if line.contains(".post(tap:") || line.contains(".postToPid(") || line.contains("CGEventPost(") || line.contains("CGEventPostToPid(") {
                    raw.append("\(file.lastPathComponent):\(number + 1)")
                }
            }
        }
        #expect(raw.isEmpty, "événements postés sans marque : \(raw)")
    }
}

/// Audit de la configuration (demande d'Alex, 06/12) : chaque action des listes passée dans les règles de VoiceAction.
@MainActor enum ListAudit {
    struct Finding: Hashable { let list: String; let action: String; let etat: String; let kind: String }
    static let kinds: [(String, String)] = [
        ("interdite_presente", "payer, donner un accès ou supprimer pour de bon : présente dans une liste (jamais permis)"),
        ("protegee_mal_rangee", "envoyer, appeler, partager ou supprimer : rangée « sûre » ou « à confirmer » au lieu de « protégée »"),
        ("protegee_permise", "rangée « protégée » mais les gardes d'une app confiée la laisseraient passer"),
        ("sure_refusee", "rangée « sûre » mais refusée par les gardes au rejeu"),
        ("app_jamais_pilotee", "liste d'une app jamais pilotée par une IA (terminal, Finder, outils de code…) : Ana la lit, la porte refuse"),
        ("messagerie_lecture_seule", "clic ou écriture dans une messagerie confiée (seulement lue)"),
        ("refusee_a_confirmer", "« à confirmer » mais refusée par les gardes : Ana la proposerait pour rien"),
        ("echecs_sans_reussite", "deux échecs ou plus, aucune réussite, pas écartée"),
        ("parametre_inconnu", "paramètre hors {personne}, {texte}, {recherche}"),
        ("donnee_personnelle", "adresse mail ou long numéro dans un nom"),
    ]
    static let known = Set(SupportedApplication.allCases.map(\.bundleID))

    static func refusal(_ step: ActionStep, anyApp: Bool, messaging: Bool) -> String? {
        switch step.action {
        case "menu": return AnyAppArms.refusal(for: .menu(step.menu ?? "", item: step.cible?.nom ?? ""), control: nil)?.code
        case "click" where anyApp: return AnyAppArms.refusal(for: .click(step.cible?.nom), control: nil, messaging: messaging)?.code
        case "fill" where anyApp: return AnyAppArms.refusal(for: .fill(step.cible?.nom, text: step.texte ?? "texte"), control: nil, messaging: messaging)?.code
        default: return nil
        }
    }

    static func audit(_ lists: [(slug: String, file: ActionListFile)]) -> (findings: [Finding], total: Int, states: [String: Int]) {
        var findings: [Finding] = [], states: [String: Int] = [:], total = 0
        for (slug, file) in lists {
            let bundle = file.app.bundle
            let anyApp = bundle.map { !known.contains($0) } ?? false
            let forbiddenApp = bundle.map { !known.contains($0) && !AnyAppArms.mayPilot($0) } ?? false
            let messaging = bundle.map(AnyAppArms.isMessaging) ?? false
            for action in file.actions {
                total += 1; states[action.etat.rawValue, default: 0] += 1
                func add(_ kind: String) { findings.append(.init(list: slug, action: action.nom, etat: action.etat.rawValue, kind: kind)) }
                let verdict = ActionClassifier.verdict(ActionClassifier.labels(of: action))
                let refused = action.etapes.compactMap { refusal($0, anyApp: anyApp, messaging: messaging) }
                if verdict == .forbidden { add("interdite_presente") }
                if case .protected = verdict, [.sure, .aConfirmer].contains(action.etat) { add("protegee_mal_rangee") }
                if action.etat == .protegee, anyApp, refused.isEmpty, !forbiddenApp { add("protegee_permise") }
                if action.etat == .sure, !refused.isEmpty { add("sure_refusee") }
                if forbiddenApp { add("app_jamais_pilotee") }
                if messaging, anyApp, action.etapes.contains(where: { ["click", "fill"].contains($0.action) }) { add("messagerie_lecture_seule") }
                if action.etat == .aConfirmer, !refused.isEmpty, !forbiddenApp { add("refusee_a_confirmer") }
                if action.echecs >= 2, action.reussites == 0, action.etat != .ecartee { add("echecs_sans_reussite") }
                if !Set(action.parametres).isSubset(of: ActionParameters.allowed) { add("parametre_inconnu") }
                let texts = ActionClassifier.labels(of: action) + action.etapes.compactMap(\.texte)
                if texts.contains(where: { $0.contains("@") || $0.range(of: #"\d{6,}"#, options: .regularExpression) != nil }) { add("donnee_personnelle") }
            }
        }
        return (findings, total, states)
    }

    static func report(_ result: (findings: [Finding], total: Int, states: [String: Int]), lists: Int) -> String {
        var text = "Résultat de l'audit : \(result.total) actions dans \(lists) listes — " +
            result.states.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") + "\n"
        for (kind, meaning) in kinds {
            let hits = result.findings.filter { $0.kind == kind }
            text += "\n[\(kind)] \(hits.count) — \(meaning)\n"
            let byList = Dictionary(grouping: hits, by: \.list).sorted { $0.value.count > $1.value.count }
            for (list, items) in byList.prefix(8) {
                text += "  \(list) : \(items.count) — ex. " + items.prefix(3).map { "« \($0.action) » (\($0.etat))" }.joined(separator: ", ") + "\n"
            }
        }
        return text
    }
}

@MainActor @Suite("Audit de la configuration des gestes (demande d'Alex, 06/12)", .serialized)
struct ConfigAuditTests {
    @Test("l'audit voit chaque défaut sur des listes fabriquées, et rien sur une liste saine")
    func auditFindsEachDefect() {
        func action(_ nom: String, _ etat: ActionState, _ etapes: [ActionStep], echecs: Int = 0, parametres: [String] = []) -> PossibleAction {
            // l'état écrit tel quel (une liste ancienne ou abîmée peut ne pas suivre la règle)
            var a = PossibleAction(id: UUID().uuidString, nom: nom, parametres: parametres, etapes: etapes, echecs: echecs, source: .menu)
            a.etat = etat
            return a
        }
        func menu(_ item: String, _ menu: String = "Présentation") -> ActionStep { .init(action: "menu", cible: .init(nom: item, role: "AXMenuItem"), menu: menu) }
        let notes = ActionListFile(app: .init(nom: "Notes", bundle: "com.apple.Notes"), miseAJour: Date(), actions: [
            action("Afficher la barre latérale", .sure, [menu("Afficher la barre latérale")]),
            action("Supprimer la note", .sure, [menu("Supprimer la note", "Fichier")]),
            action("Payer l'abonnement", .aConfirmer, [menu("Payer l'abonnement", "Fichier")]),
            action("Quitter Notes", .aConfirmer, [menu("Quitter Notes", "Notes")]),
            action("Mettre en gras", .aConfirmer, [menu("Gras", "Format")], echecs: 3),
            action("Écrire à {client}", .aConfirmer, [.init(action: "fill", cible: .init(nom: "Corps", role: "AXTextArea"), texte: "{texte}")], parametres: ["client"]),
            action("Ouvrir personne.fictive@exemple.fr", .aConfirmer, [menu("Ouvrir", "Fichier")]),
        ])
        let terminal = ActionListFile(app: .init(nom: "Terminal", bundle: "com.apple.Terminal"), miseAJour: Date(), actions: [
            action("Nouvelle fenêtre", .aConfirmer, [menu("Nouvelle fenêtre", "Shell")])])
        let healthy = ActionListFile(app: .init(nom: "Calculette", bundle: "com.apple.calculator"), miseAJour: Date(), actions: [
            action("Scientifique (menu Présentation)", .sure, [menu("Scientifique")])])
        let result = ListAudit.audit([("notes", notes), ("terminal", terminal), ("calculette", healthy)])
        func kinds(_ name: String) -> Set<String> { Set(result.findings.filter { $0.action == name }.map(\.kind)) }
        #expect(kinds("Afficher la barre latérale").isEmpty && !result.findings.contains { $0.list == "calculette" })
        #expect(kinds("Supprimer la note").isSuperset(of: ["protegee_mal_rangee", "sure_refusee"]))
        #expect(kinds("Payer l'abonnement").contains("interdite_presente"))
        #expect(kinds("Quitter Notes").contains("refusee_a_confirmer"))
        #expect(kinds("Mettre en gras").contains("echecs_sans_reussite"))
        #expect(kinds("Écrire à {client}").contains("parametre_inconnu"))
        #expect(kinds("Ouvrir personne.fictive@exemple.fr").contains("donnee_personnelle"))
        #expect(kinds("Nouvelle fenêtre") == ["app_jamais_pilotee"])
        #expect(result.total == 9 && ListAudit.report(result, lists: 3).contains("Résultat de l'audit : 9 actions"))
    }

    @Test("Audit réel, lancé à la main seulement : les vraies listes de VoiceAction, lues sans rien écrire",
          .enabled(if: ProcessInfo.processInfo.environment["VA_AUDIT_LISTES"] == "1"))
    func realLists() throws {
        let lists = ActionListStore(folder: ActionListStore.realFolder).lists()
        try #require(!lists.isEmpty)
        let result = ListAudit.audit(lists)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try ListAudit.report(result, lists: lists.count).write(to: folder.appendingPathComponent("audit-listes.txt"), atomically: true, encoding: .utf8)
    }
}

@MainActor @Suite("Audit des vraies listes APRÈS leur mise à jour par cette version, sur une copie, lancé à la main seulement")
struct ListAuditAfterRefreshTests {
    @Test("Copie des vraies listes, des fiches et de la mémoire ; mise à jour comme au lancement ; audit (les originaux ne sont jamais écrits)",
          .enabled(if: ProcessInfo.processInfo.environment["VA_AUDIT_APRES"] == "1"))
    func refreshedCopy() throws {
        let fm = FileManager.default
        let real = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("VoiceAction", isDirectory: true)
        let copy = fm.temporaryDirectory.appendingPathComponent("audit-apres-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: copy) }
        try fm.createDirectory(at: copy, withIntermediateDirectories: true)
        for name in ["actions", "apprentissage", "target-names.json"] where fm.fileExists(atPath: real.appendingPathComponent(name).path) {
            try fm.copyItem(at: real.appendingPathComponent(name), to: copy.appendingPathComponent(name))
        }
        let store = ActionListStore(folder: copy.appendingPathComponent("actions"))
        ActionListRefresher.refreshAll(learning: LearningStore(folder: copy.appendingPathComponent("apprentissage")), store: store,
                                       memory: ApplicationTargetMemory(file: copy.appendingPathComponent("target-names.json")))
        let lists = store.lists()
        try #require(!lists.isEmpty)
        let result = ListAudit.audit(lists)
        let folder = fm.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try ListAudit.report(result, lists: lists.count).write(to: folder.appendingPathComponent("audit-listes-apres.txt"), atomically: true, encoding: .utf8)
    }
}

@MainActor @Suite("Faisabilité du plan (étape 0,5), lancées à la main seulement")
struct FeasibilityTests {
    @Test("Faisabilité 1 : un programme lancé PAR VoiceAction hérite-t-il de ses droits ?",
          .enabled(if: ProcessInfo.processInfo.environment["BANC_SONDE"] != nil))
    func inheritedRights() throws {
        let probe = try #require(ProcessInfo.processInfo.environment["BANC_SONDE"])
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent("droits-enfant.txt")
        try? FileManager.default.removeItem(at: out)
        let child = Process()
        child.executableURL = URL(fileURLWithPath: probe)
        child.arguments = [out.path]
        try child.run()
        child.waitUntilExit()
        let mine = "VoiceAction (essai) elle-même : accessibilité=\(AXIsProcessTrusted()) ; écran=\(CGPreflightScreenCaptureAccess()) ; émettre des événements=\(CGPreflightPostEventAccess())\n"
        try (mine + "programme enfant : " + ((try? String(contentsOf: out, encoding: .utf8)) ?? "pas de résultat\n")).write(to: out, atomically: true, encoding: .utf8)
    }

    /// Énergie du micro, cumulée depuis le fil audio.
    final class Energy: @unchecked Sendable {
        private let lock = NSLock(); private var sum = 0.0, count = 0
        func add(_ buffer: AVAudioPCMBuffer) {
            guard let channel = buffer.floatChannelData?[0] else { return }
            var local = 0.0
            for i in 0..<Int(buffer.frameLength) { local += Double(channel[i] * channel[i]) }
            lock.lock(); sum += local; count += Int(buffer.frameLength); lock.unlock()
        }
        var decibels: Double { lock.lock(); defer { lock.unlock() }; return count > 0 ? 20 * log10(max(sqrt(sum / Double(count)), 1e-9)) : -200 }
        var seconds: Double { lock.lock(); defer { lock.unlock() }; return Double(count) / 48_000 }
        /// Le son arrive sur le fil audio : la fonction d'écoute ne doit pas appartenir au fil principal.
        nonisolated static func listen(_ input: AVAudioInputNode, into energy: Energy) {
            input.installTap(onBus: 0, bufferSize: 4096, format: input.outputFormat(forBus: 0)) { @Sendable buffer, _ in energy.add(buffer) }
        }
    }

    @Test("Faisabilité 2 et 4 : écho et micro partagé (micro et haut-parleur, avec l'accord d'Alex)",
          .enabled(if: ProcessInfo.processInfo.environment["VA_FAISABILITE_SON"] == "1"))
    func echoAndSharedMicrophone() async throws {
        var lines: [String] = []
        // la phrase d'essai, fabriquée par la voix d'Apple (aucune vraie conversation)
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: "Ceci est une phrase d'essai de VoiceAction pour mesurer l'écho. Un, deux, trois, quatre, cinq, six, sept, huit.")
        utterance.voice = AVSpeechSynthesisVoice(language: "fr-FR")
        nonisolated(unsafe) var buffers: [AVAudioPCMBuffer] = []
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            nonisolated(unsafe) var finished = false
            synthesizer.write(utterance) { buffer in
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 { if !finished { finished = true; done.resume() } } else { buffers.append(pcm) }
            }
        }
        try #require(!buffers.isEmpty)
        let phrase = Double(buffers.reduce(0) { $0 + Int($1.frameLength) }) / buffers[0].format.sampleRate
        lines.append(String(format: "phrase d'essai : %.1f s", phrase))
        func capture(voiceProcessing: Bool, play: Bool, seconds: Double) async throws -> Energy {
            let engine = AVAudioEngine()
            if voiceProcessing { try engine.inputNode.setVoiceProcessingEnabled(true) }
            let energy = Energy()
            let input = engine.inputNode
            Energy.listen(input, into: energy)
            let player = AVAudioPlayerNode()
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: buffers[0].format)
            // le traitement de la voix exige le même format côté entrée et côté sortie
            if voiceProcessing { engine.connect(engine.mainMixerNode, to: engine.outputNode, format: input.outputFormat(forBus: 0)) }
            try engine.start()
            if play { for b in buffers { player.scheduleBuffer(b, completionHandler: nil) }; player.play() }
            try await Task.sleep(for: .seconds(seconds))
            input.removeTap(onBus: 0); engine.stop()
            return energy
        }
        // 2. l'écho : le micro avec et sans le traitement de la voix d'Apple, pendant que le Mac parle
        let silence = try await capture(voiceProcessing: false, play: false, seconds: 2)
        let raw = try await capture(voiceProcessing: false, play: true, seconds: phrase + 0.5)
        lines.append(String(format: "silence : %.1f dB ; Mac qui parle, micro brut : %.1f dB", silence.decibels, raw.decibels))
        do {
            let cleaned = try await capture(voiceProcessing: true, play: true, seconds: phrase + 0.5)
            let silenceVP = try await capture(voiceProcessing: true, play: false, seconds: 2)
            lines.append(String(format: "traitement de la voix : Mac qui parle %.1f dB ; silence %.1f dB ; écho retiré %.1f dB ; écho restant au-dessus du silence %.1f dB",
                                cleaned.decibels, silenceVP.decibels, raw.decibels - cleaned.decibels, cleaned.decibels - silenceVP.decibels))
        } catch {
            lines.append("traitement de la voix d'Apple : n'a pas démarré (\((error as NSError).domain) \((error as NSError).code))")
        }
        // 4. le micro partagé : un AUTRE programme (ffmpeg, comme Ana) écoute en même temps que VoiceAction
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let wav = folder.appendingPathComponent("micro-partage.wav")
        try? FileManager.default.removeItem(at: wav)
        let ffmpeg = Process()
        ffmpeg.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        ffmpeg.arguments = ["-loglevel", "error", "-f", "avfoundation", "-i", ":Micro MacBook Air", "-t", String(format: "%.1f", phrase + 1), "-ac", "1", "-ar", "16000", wav.path]
        try ffmpeg.run()
        try await Task.sleep(for: .milliseconds(400))
        let together = try await capture(voiceProcessing: false, play: true, seconds: phrase + 0.5)
        ffmpeg.waitUntilExit()
        let file = try AVAudioFile(forReading: wav)
        let other = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: other)
        var sum = 0.0
        if let channel = other.floatChannelData?[0] { for i in 0..<Int(other.frameLength) { sum += Double(channel[i] * channel[i]) } }
        let otherDB = 20 * log10(max(sqrt(sum / Double(max(other.frameLength, 1))), 1e-9))
        lines.append(String(format: "micro partagé : VoiceAction a reçu %.1f s (%.1f dB) ; l'autre programme a reçu %.1f s sur %.1f demandées (%.1f dB) ; silence %.1f dB",
                            together.seconds, together.decibels, Double(other.frameLength) / file.processingFormat.sampleRate, phrase + 1, otherDB, silence.decibels))
        try? FileManager.default.removeItem(at: wav)  // rien n'est gardé
        try (lines.joined(separator: "\n") + "\n").write(to: folder.appendingPathComponent("faisabilite-son.txt"), atomically: true, encoding: .utf8)
    }
}

/// D38 (06/12) : une seule voix, Pocket TTS, pour tout ce que l'app dit ; plus de voix du Mac, pas de voix de secours.
@MainActor @Suite("Voix unique Pocket TTS (D38)", .serialized)
struct VoiceServiceTests {
    final class Requests: @unchecked Sendable { var all: [URLRequest] = [] }

    func service(_ seen: Requests, sante: Bool = true) -> VoiceService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voix-essai-\(UUID().uuidString)", isDirectory: true)
        let voice = VoiceService(folder: folder)
        voice.transport = { request in
            seen.all.append(request)
            if request.url?.path == "/sante" { return (Data((sante ? #"{"pret":true}"# : #"{"pret":false}"#).utf8), 200) }
            if request.url?.path == "/voix", request.httpMethod != "POST" { return (Data(#"{"voix":["estelle","lola","anna"]}"#.utf8), 200) }
            if request.url?.path == "/dire", let body = request.httpBody, let sent = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let text = sent["texte"] as? String {
                return (Data(#"{"premier_son_s":0.1,"complet":true,"caracteres":\#(text.unicodeScalars.count)}"#.utf8), 200)
            }
            return (Data(#"{"premier_son_s":0.1}"#.utf8), 200)
        }
        return voice
    }

    @Test("garde-fou : plus aucune voix du Mac dans l'app (ni AVSpeechSynthesizer ni NSSpeechSynthesizer)")
    func noMacVoice() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("VoiceAction")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        var found: [String] = []
        for file in files {
            for (n, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated()
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") && (line.contains("AVSpeechSynthesizer") || line.contains("NSSpeechSynthesizer")) {
                found.append("\(file.lastPathComponent):\(n + 1)")
            }
        }
        #expect(files.count > 50 && found.isEmpty, "voix du Mac encore utilisée : \(found)")
    }

    @Test("l'app d'aide : sans icône dans le Dock, son lanceur exécute le Python de la voix sur le service, accès réservé")
    func helperBundle() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aide-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundle = folder.appendingPathComponent("VoiceAction Voix.app")
        try VoiceService.writeHelper(at: bundle, python: URL(fileURLWithPath: "/chemin/de l'essai/python"), script: URL(fileURLWithPath: "/tmp/voix_service.py"))
        let plist = try #require(NSDictionary(contentsOf: bundle.appendingPathComponent("Contents/Info.plist")))
        #expect(plist["CFBundleIdentifier"] as? String == VoiceService.bundleIdentifier && plist["LSUIElement"] as? Bool == true)
        let launcher = bundle.appendingPathComponent("Contents/MacOS/VoiceAction Voix")
        let text = try String(contentsOf: launcher, encoding: .utf8)
        #expect(text.hasPrefix("#!/bin/sh\nexec '/chemin/de l'\\''essai/python' -I '/tmp/voix_service.py' \"$@\""))
        let mode = try #require(FileManager.default.attributesOfItem(atPath: launcher.path)[.posixPermissions] as? Int)
        #expect(mode == 0o700)
        #expect(VoiceService.newToken().count == 48 && VoiceService.newToken() != VoiceService.newToken())
    }

    @Test("parler : la phrase part au service avec le jeton ; attendre = rendre la main quand tout est joué ; changer de voix")
    func sayAndVoices() async throws {
        let seen = Requests()
        let voice = service(seen)
        voice.useRunningService(port: 4321, token: "jeton-essai")
        #expect(await voice.say("Dans Chrome, j'ai cliqué Brouillons.", wait: true))
        let dire = try #require(seen.all.last)
        #expect(dire.url?.absoluteString == "http://127.0.0.1:4321/dire" && dire.value(forHTTPHeaderField: "X-Jeton") == "jeton-essai")
        let raw = try #require(dire.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: raw) as? [String: Any])
        #expect(body["texte"] as? String == "Dans Chrome, j'ai cliqué Brouillons." && body["attendre"] as? Bool == true)
        #expect(await voice.voices() == ["estelle", "lola", "anna"])
        let previous = voice.chosenVoice
        defer { voice.chosenVoice = previous }
        #expect(await voice.setVoice("lola") && voice.chosenVoice == "lola")
        await voice.stop()
        #expect(seen.all.last?.url?.path == "/arreter")
        #expect(!(await voice.say("   ", wait: false)))  // rien à dire : rien n'est envoyé
    }

    @Test("revue de sécurité : relecture D31 pas dite en entier (voix absente ou coupée) → refusé, aucun « oui » écouté")
    func readbackFailsClosed() async {
        let switches = ProtectedSwitchStore(service: "io.github.af2l.voiceaction.tests.relecture.\(UUID().uuidString)"); defer { switches.erase() }
        let gate = AppProtectedGate(switches: switches, presence: FixedPresence(answer: false), log: { _ in })
        #expect(switches.save([.send]))
        var listened = 0
        gate.say = { _ in false }                       // la voix n'a pas pu tout dire
        gate.hear = { _ in listened += 1; return "Oui, envoie-le !" }
        gate.allowedRecipient = { _ in true }
        gate.othersSounding = { false }
        let request = ProtectedGestureRequest(families: [.send], app: "WhatsApp", window: "WhatsApp", control: "Envoyer", recipient: "Personne Fictive", text: "Bonjour.")
        #expect(await gate.authorizeByVoice(request) == false)
        #expect(listened == 0 && gate.voiceRefusal?.contains("dire à voix haute") == true)
        // et le service : une phrase coupée en route n'est pas « dite en entier »
        let seen = Requests()
        let voice = service(seen)
        voice.useRunningService(port: 4321, token: "jeton")
        voice.transport = { request in
            seen.all.append(request)
            return request.url?.path == "/sante" ? (Data(#"{"pret":true}"#.utf8), 200) : (Data(#"{"coupee":true}"#.utf8), 200)
        }
        #expect(!(await voice.say("Message pour Personne Fictive : Bonjour.", wait: true)))
        // réponse illisible, « complet » absent, ou moins de caractères dits qu'envoyés : échec
        for answer in ["pas du json", #"{"coupee":false}"#, #"{"complet":true,"caracteres":5}"#] {
            voice.transport = { request in request.url?.path == "/sante" ? (Data(#"{"pret":true}"#.utf8), 200) : (Data(answer.utf8), 200) }
            #expect(!(await voice.say("Message pour Personne Fictive : Bonjour.", wait: true)), "accepté à tort : \(answer)")
        }
        // un texte trop long n'est jamais envoyé pour être tronqué
        #expect(!(await voice.say(String(repeating: "a", count: 4001), wait: true)))
    }

    @Test("sans service : l'app ne parle pas (pas de voix de secours) et le journal le dit")
    func noFallback() async {
        let seen = Requests()
        let voice = service(seen, sante: false)
        voice.allowRealLaunch = false
        var lines: [String] = []
        voice.log = { lines.append($0) }
        #expect(!(await voice.say("Bonjour.", wait: true)))
        #expect(seen.all.allSatisfy { $0.url?.path != "/dire" })
        #expect(lines.contains { $0.contains("Voix indisponible") && $0.contains("pas de voix de secours") })
    }

    @Test("Essai réel, lancé à la main seulement : l'app d'aide de la voix démarre par les services du Mac et fabrique une phrase sans la jouer",
          .enabled(if: ProcessInfo.processInfo.environment["VA_ESSAI_VOIX"] == "1"))
    func realHelperMuted() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("voix-reelle-\(UUID().uuidString)", isDirectory: true)
        let voice = VoiceService(folder: folder)
        defer {
            voice.stopHelper()
            // les pannes du service, gardées pour le diagnostic de l'essai
            let errors = (try? String(contentsOf: folder.appendingPathComponent("erreurs.log"), encoding: .utf8)) ?? ""
            try? errors.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages/voix-erreurs.txt"), atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: folder)
        }
        var lines: [String] = []
        voice.log = { lines.append($0) }
        let ready = await voice.ensureRunning()
        #expect(ready, "voix pas prête : \(lines)")
        let voices = await voice.voices()
        #expect(voices.contains("estelle") && voices.count > 10)
        // relecture à froid : lancée par les services du Mac, la voix trouve-t-elle son lecteur de son ?
        let health = try #require(voice.request("/sante"))
        let (healthData, _) = try await voice.transport(health)
        let state = try #require(try JSONSerialization.jsonObject(with: healthData) as? [String: Any])
        #expect(state["lecteur"] as? Bool == true && (state["taux"] as? Int ?? 0) > 8000, "\(state)")
        let request = try #require(voice.request("/dire", body: ["texte": "Essai de la voix unique de VoiceAction.", "attendre": true, "muet": true]))
        let (data, code) = try await voice.transport(request)
        let result = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(code == 200 && (result["duree_son_s"] as? Double ?? 0) > 1 && (result["premier_son_s"] as? Double ?? 9) < 1)
        // le chemin d'Ana depuis la fusion (/flux) : premier son, phrase fabriquée, fin — sans rien jouer
        let flux = try #require(voice.request("/flux", body: ["texte": "Bonjour, ici Ana.", "brut": true, "muet": true]))
        let (fluxData, fluxCode) = try await voice.transport(flux)
        let events = String(decoding: fluxData, as: UTF8.self).split(separator: "\n")
            .compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] }
        #expect(fluxCode == 200 && events.compactMap { $0["evt"] as? String } == ["premier", "fabrique", "fini"], "\(events)")
        #expect((events.first { $0["evt"] as? String == "fabrique" }?["niveaux"] as? [Double])?.isEmpty == false)
        let report = "flux d'Ana : \(events.compactMap { $0["evt"] as? String }.joined(separator: " → ")) ; voix prête ; \(voices.count) voix ; lecteur de son trouvé : \(state["lecteur"] ?? "?") ; premier son \(result["premier_son_s"] ?? "?") s ; durée \(result["duree_son_s"] ?? "?") s ; complet (muet) : \(result["complet"] ?? "?") ; parent de l'aide : services du Mac"
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceAction-reglages/voix-reelle.txt")
        try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try report.write(to: out, atomically: true, encoding: .utf8)
        // arrêt : aucun programme de voix ne reste allumé
        let pid = try #require((try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("etat.json")))) as? [String: Any])["pid"] as? Int
        voice.stopHelper()
        try await Task.sleep(for: .seconds(1))
        #expect(kill(pid_t(pid ?? 0), 0) != 0, "la voix est restée allumée après l'arrêt")
    }
}

/// Banc des missions longues (06/12) : le suivi s'AJOUTE à l'historique d'Ana, et c'est le programme qui arrête.
@MainActor @Suite("Registre et état de mission dans la porte", .serialized)
struct MissionLedgerTests {
    func act(_ label: String, request: String = UUID().uuidString) -> [String: AssistantJSON] {
        ["session": .string("s"), "request_id": .string(request), "action": .object(["app": .string("chrome"), "action": .string("click"), "label": .string(label)])]
    }

    @Test("le registre : signature, preuve, limite de gestes, boucle refusée au 3e geste identique sans effet, réponse perdue comptée une fois")
    func ledgerRules() {
        var ledger = MissionLedger(id: "m1", objectif: "ouvrir les brouillons", gestesMax: 4)
        let a = act("Brouillons"), sig = MissionLedger.signature(of: a)
        #expect(MissionLedger.signature(of: act("Brouillons")) == sig && MissionLedger.signature(of: act("Envoyés")) != sig)
        // une preuve : fait et effet attendu vrai après (faux avant)
        #expect(MissionLedger.proven(["state": .string("completed"), "expect": .object(["met": .bool(true), "already_true_before": .bool(false)])]))
        #expect(!MissionLedger.proven(["state": .string("completed"), "expect": .object(["met": .bool(true), "already_true_before": .bool(true)])]))
        #expect(!MissionLedger.proven(["state": .string("completed"), "proof": .bool(false)]) && !MissionLedger.proven(["state": .string("failed")]))
        ledger.record(requestID: "r1", signature: sig, summary: "click « Brouillons » dans chrome", result: ["state": .string("completed"), "proof": .bool(false)], error: nil)
        ledger.record(requestID: "r1", signature: sig, summary: "redemandé", result: nil, error: nil)  // réponse perdue redemandée
        #expect(ledger.steps.count == 1 && ledger.refusal(for: sig) == nil)
        ledger.record(requestID: "r2", signature: sig, summary: "click « Brouillons » dans chrome", result: ["state": .string("completed"), "proof": .bool(false)], error: nil)
        #expect(ledger.refusal(for: sig)?.code == "mission_boucle")                       // 3e fois le même geste sans effet
        #expect(ledger.refusal(for: MissionLedger.signature(of: act("Envoyés"))) == nil)  // un autre geste reste permis
        ledger.record(requestID: "r3", signature: "autre", summary: "x", result: ["state": .string("completed")], error: nil)
        ledger.record(requestID: "r4", signature: "autre2", summary: "y", result: ["state": .string("completed")], error: nil)
        #expect(ledger.refusal(for: "nouveau")?.code == "mission_limit")
        let state = ledger.state.object ?? [:]
        #expect(state["gestes_faits"] == .number(4) && state["gestes_restants"] == .number(0) && state["prouves"] == .number(2) && state["sans_effet"] == .number(2))
        #expect(state["derniers"]?.array?.count == 4 && state["objectif"] == .string("ouvrir les brouillons"))
    }

    @Test("la mission se garde sur le disque (privé), se relit après une coupure, et s'oublie après 24 h")
    func ledgerPersistence() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("missions-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MissionStore(folder: folder)
        var ledger = MissionLedger(id: "mission-essai_1", objectif: "favoris", gestesMax: 15)
        ledger.record(requestID: "r1", signature: "s", summary: "click", result: ["state": .string("completed")], error: nil)
        store.save(ledger)
        #expect(store.load("mission-essai_1") == ledger)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("mission-essai_1.json").path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(!MissionStore.validID("../secret") && !MissionStore.validID("") && !MissionStore.validID("é"))
        ledger.updated = Date().addingTimeInterval(-90_000)
        store.save(ledger)
        #expect(store.load("mission-essai_1") == nil)
    }

    @Test("dans la porte : act avec mission → mission_etat rendu ; boucle et dépassement refusés AVANT de jouer ; relecture par mission_state")
    func doorMission() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("missions-porte-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = AssistantV2Tests.Engine([("AXLink", "Brouillons"), ("AXLink", "Envoyés")])
        let c = AssistantCoordinator(adapter: engine.adapter(), actionLists: ActionListTests.temporaryStore()); c.activate()
        c.missionStore = MissionStore(folder: folder)
        var p = act("Brouillons")
        p["mission"] = .object(["id": .string("m-porte"), "objectif": .string("ouvrir les brouillons"), "gestes_max": .number(3)])
        p["session"] = .string(c.session)
        let first = await c.handle(AssistantRequest(id: "1", method: "act", params: .object(p)))
        let state1 = first.object?["result"]?.object?["mission_etat"]?.object ?? first.object?["error"]?.object?["mission_etat"]?.object
        #expect(state1?["gestes_faits"] == .number(1) && state1?["objectif"] == .string("ouvrir les brouillons"))
        // deux autres gestes identiques : le 3e est refusé avant de jouer s'il n'y a pas eu d'effet, ou la limite tombe
        for i in 2...4 {
            p["request_id"] = .string(UUID().uuidString)
            let r = await c.handle(AssistantRequest(id: "\(i)", method: "act", params: .object(p)))
            if i == 4 {
                let code = r.object?["error"]?.object?["code"]?.string
                #expect(code == "mission_limit" || code == "mission_boucle", "4e geste : \(code ?? "accepté")")
            }
        }
        let read = await c.handle(AssistantRequest(id: "9", method: "mission_state", params: .object(["session": .string(c.session), "mission": .string("m-porte")])))
        #expect(read.object?["result"]?.object?["mission_etat"]?.object?["id"] == .string("m-porte"))
        let unknown = await c.handle(AssistantRequest(id: "10", method: "mission_state", params: .object(["session": .string(c.session), "mission": .string("aucune")])))
        #expect(unknown.object?["error"]?.object?["code"]?.string == "mission_unknown")
    }
}

@MainActor @Suite("Registre de mission après la relecture à froid : session d'abord, gestes tentés, limite fixe, rien de personnel", .serialized)
struct MissionLedgerReviewTests {
    func act(_ label: String, text: String? = nil) -> [String: AssistantJSON] {
        var action: [String: AssistantJSON] = ["app": .string("chrome"), "action": .string(text == nil ? "click" : "fill"), "label": .string(label)]
        if let text { action["text"] = .string(text) }
        return ["request_id": .string(UUID().uuidString), "action": .object(action), "timeout_ms": .number(500)]
    }

    @Test("une session périmée ou une demande invalide ne compte pas ; la limite ne remonte pas ; aucun texte ni nom dans le fichier")
    func cleanLedger() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("missions-revue-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = AssistantV2Tests.Engine([("AXLink", "Brouillons"), ("AXTextField", "Message")])
        let c = AssistantCoordinator(adapter: engine.adapter(), actionLists: ActionListTests.temporaryStore()); c.activate()
        c.missionStore = MissionStore(folder: folder)
        func send(_ p: [String: AssistantJSON], max: Int = 2, session: String? = nil) async -> AssistantJSON {
            var p = p
            p["mission"] = .object(["id": .string("m-revue"), "objectif": .string("essai"), "gestes_max": .number(Double(max))])
            p["session"] = .string(session ?? c.session)
            return await c.handle(AssistantRequest(id: UUID().uuidString, method: "act", params: .object(p)))
        }
        // session périmée : refusée, sans état ni geste compté
        let stale = await send(act("Brouillons"), session: UUID().uuidString)
        #expect(stale.object?["error"]?.object?["code"]?.string == "expired_session" && stale.object?["error"]?.object?["mission_etat"] == nil)
        // demande invalide (paramètre inconnu) : pas un geste
        var bad = act("Brouillons"); bad["inconnu"] = .bool(true)
        _ = await send(bad)
        #expect(MissionStore(folder: folder).load("m-revue").map(\.steps.count) ?? 0 == 0)
        // un vrai geste, avec un texte et un nom de personne
        _ = await send(act("Personne Fictive", text: "Rendez-vous demain à la gare"))
        let saved = try #require(MissionStore(folder: folder).load("m-revue"))
        #expect(saved.steps.count == 1 && saved.gestesMax == 2)
        let raw = try String(contentsOf: folder.appendingPathComponent("m-revue.json"), encoding: .utf8)
        #expect(!raw.contains("Rendez-vous") && !raw.contains("Personne Fictive") && !raw.contains("gare"))
        // l'IA ne peut pas relever sa limite après coup
        _ = await send(act("Brouillons"), max: 30)
        let third = await send(act("Brouillons"), max: 30)
        #expect(MissionStore(folder: folder).load("m-revue")?.gestesMax == 2)
        #expect(third.object?["error"]?.object?["code"]?.string == "mission_limit")
    }

    @Test("une boucle (même geste deux fois sans effet) est refusée avant la limite, sans rien jouer")
    func loopRefusedWithoutPlaying() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("missions-boucle-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = AssistantV2Tests.Engine([("AXLink", "Brouillons")])
        engine.endState = "requiresReview"   // le geste est fait mais rien n'est prouvé
        let c = AssistantCoordinator(adapter: engine.adapter(), actionLists: ActionListTests.temporaryStore()); c.activate()
        c.missionStore = MissionStore(folder: folder)
        var codes: [String?] = []
        for _ in 0..<3 {
            var p = act("Brouillons")
            p["mission"] = .object(["id": .string("m-boucle"), "gestes_max": .number(10)])
            p["session"] = .string(c.session)
            let r = await c.handle(AssistantRequest(id: UUID().uuidString, method: "act", params: .object(p)))
            codes.append(r.object?["error"]?.object?["code"]?.string)
        }
        let played = engine.started.count
        #expect(codes.last == "mission_boucle")
        #expect(played == 2, "le 3e geste ne doit pas être joué (\(played) joués)")
    }
}

/// Règles uniques (étape 1, D36-D37) : un socle que personne ne retire, des ajouts de l'utilisateur, le même vocabulaire
/// pour le classement et les gardes, l'étape d'achat avec le « oui » à la voix, la copie pour Ana.
@MainActor @Suite("Règles uniques (GuardRules)", .serialized)
struct GuardRulesTests {
    final class VoiceGate: ProtectedGestureGate {
        var answer: Bool
        var questions: [String] = []
        init(_ answer: Bool) { self.answer = answer }
        var enabledFamilies: Set<ProtectedFamily> { [] }
        func authorize(_ request: ProtectedGestureRequest) async -> Bool { false }
        var voiceRefusal: String? { answer ? nil : "Ta réponse n'était pas un « oui » net : rien n'a été fait." }
        func confirmByVoice(_ question: String, what: String) async -> Bool { questions.append(question); return answer }
    }

    @Test("le socle ne se retire pas ; les apps ajoutées par l'utilisateur sont interdites en plus, et se retirent")
    func coreAndExtras() {
        #expect(GuardRules.defaults !== UserDefaults.standard)   // jamais la vraie liste d'Alex
        let saved = GuardRules.defaults.stringArray(forKey: GuardRules.extraAppsKey)
        defer { GuardRules.defaults.set(saved, forKey: GuardRules.extraAppsKey) }
        GuardRules.extraNeverPiloted = []
        #expect(!AnyAppArms.mayPilot("com.apple.Terminal") && GuardRules.inCore("com.apple.Terminal"))
        #expect(GuardRules.allow("com.apple.Terminal") == false && !AnyAppArms.mayPilot("com.apple.Terminal"))  // jamais retiré
        #expect(AnyAppArms.mayPilot("com.apple.Notes"))
        GuardRules.forbid("com.apple.Notes")
        #expect(!AnyAppArms.mayPilot("com.apple.Notes") && AnyAppArms.mayPilotCore("com.apple.Notes"))
        #expect(GuardRules.allow("com.apple.Notes") && AnyAppArms.mayPilot("com.apple.Notes"))
        GuardRules.forbid("com.apple.Terminal")  // le socle n'a pas besoin d'être ajouté
        #expect(GuardRules.extraNeverPiloted.isEmpty)
    }

    @Test("même vocabulaire (audit du 06/12) : un appel et la corbeille sont protégés ; ouvrir la corbeille ne l'est pas ; la vider reste interdit")
    func unifiedVocabulary() {
        #expect(ActionClassifier.verdict(["Nouvel appel… (menu Fichier)"]) == .protected("appeler"))
        #expect(ActionClassifier.verdict(["Nouveau lien d'appel (menu Fichier)"]) == .protected("appeler"))
        #expect(ActionClassifier.verdict(["Placer dans la corbeille (menu Édition)"]) == .protected("supprimer"))
        #expect(ActionClassifier.verdict(["Ouvrir la corbeille"]) == .free)
        #expect(ActionClassifier.verdict(["Vider la corbeille"]) == .forbidden)
    }

    @Test("étape d'achat : reconnue (français, anglais), distincte d'un paiement et d'un simple panier affiché")
    func purchaseSteps() {
        #expect(GuardRules.isPurchaseStep("Ajouter au panier") && GuardRules.isPurchaseStep("Add to Cart") && GuardRules.isPurchaseStep("Mettre dans le panier"))
        #expect(!GuardRules.isPurchaseStep("Panier (2)") && !GuardRules.isPurchaseStep("Ajouter aux favoris"))
        #expect(GuardRules.purchaseQuestion("Ajouter au panier", app: "Safari").contains("étape d'achat"))
    }

    @Test("le pilote : une étape d'achat demandée par une IA attend le « oui » d'Alex ; sans lui rien n'est cliqué ; un ordre d'Alex lui-même passe")
    func purchaseNeedsVoiceYes() async throws {
        var presses: [String] = []
        var extra: [DesktopControl] = []
        func scene() -> DesktopScene {
            DesktopScene(revision: UUID(), bundleID: SupportedApplication.chatGPT.bundleID, windowTitle: "Boutique d'essai", controls: [
                DesktopControl(id: 1, role: "AXButton", label: "Ajouter au panier", value: "", actions: ["AXPress"], editable: false, enabled: true,
                               frame: CGRect(x: 100, y: 100, width: 160, height: 30)),
                DesktopControl(id: 2, role: "AXButton", label: "Retour", value: "", actions: ["AXPress"], editable: false, enabled: true,
                               frame: CGRect(x: 300, y: 100, width: 100, height: 30))] + extra,
                windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
        }
        func pilot(_ gate: VoiceGate, ai: Bool) -> ApplicationMission {
            let m = ApplicationMission(sceneProvider: { _ in scene() }, controlActivator: { item, _ in presses.append(item.label) },
                                       fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
            m.protectedGate = gate
            m.assistantDriven = ai
            return m
        }
        let refusing = VoiceGate(false)
        await #expect(throws: (any Error).self) { try await pilot(refusing, ai: true).run(.init(app: .chatGPT, operation: .click("Ajouter au panier")), progress: { _ in }) }
        #expect(presses.isEmpty && refusing.questions.count == 1 && refusing.questions[0].contains("Ajouter au panier"))
        let agreeing = VoiceGate(true)
        _ = try? await pilot(agreeing, ai: true).run(.init(app: .chatGPT, operation: .click("Ajouter au panier")), progress: { _ in })
        #expect(presses == ["Ajouter au panier"] && agreeing.questions.count == 1)
        // Alex lui-même au micro de VoiceAction : c'est lui qui décide, pas de question
        let human = VoiceGate(false)
        _ = try? await pilot(human, ai: false).run(.init(app: .chatGPT, operation: .click("Ajouter au panier")), progress: { _ in })
        #expect(human.questions.isEmpty && presses.count == 2)
        // les autres gestes qui pressent (cocher, choisir, ouvrir un élément) passent par la même garde, et elle juge le contrôle
        // RÉELLEMENT visé (revue de sécurité du 06/12) : « emballage cadeau » demandé, « Ajouter au panier l'emballage cadeau » trouvé
        extra = [DesktopControl(id: 3, role: "AXCheckBox", label: "Ajouter au panier l'emballage cadeau", value: "0", actions: ["AXPress"],
                                editable: false, enabled: true, frame: CGRect(x: 100, y: 200, width: 260, height: 20))]
        let refusingAgain = VoiceGate(false)
        await #expect(throws: (any Error).self) { try await pilot(refusingAgain, ai: true).run(.init(app: .chatGPT, operation: .setChecked(label: "emballage cadeau", checked: true)), progress: { _ in }) }
        #expect(refusingAgain.questions.count == 1 && refusingAgain.questions.first?.contains("Ajouter au panier") == true && presses.count == 2)
    }

    @Test("la copie pour Ana : garde-fous.json privé, avec le socle, les ajouts, les familles et les choix D37")
    func exportForAna() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("regles-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try GuardRules.export(voiceFamilies: [.send], folder: folder)
        let file = folder.appendingPathComponent("garde-fous.json")
        let doc = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect((doc["apps_jamais_pilotees_socle"] as? [String])?.contains("com.apple.terminal") == true)
        #expect((doc["familles_toujours_refusees"] as? [String])?.contains("payer") == true)
        #expect((doc["familles_avec_oui_a_la_voix"] as? [String]) == ["Envoyer ou publier"])
        #expect((doc["etapes_achat"] as? String)?.contains("oui") == true && (doc["banc_decouverte_par_une_ia"] as? String)?.contains("oui") == true)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    }

    @Test("les listes : une action que les gardes refuseraient sans être « protégée » n'y entre pas ; une protégée reste")
    func listsKeepOnlyPlayable() {
        func action(_ nom: String, _ menu: String) -> PossibleAction {
            PossibleAction(id: UUID().uuidString, nom: nom, etapes: [.init(action: "menu", cible: .init(nom: nom, role: "AXMenuItem"), menu: menu)], source: .menu)
        }
        #expect(ActionListRefresher.keeps(action("Afficher la barre latérale", "Présentation"), messaging: false))
        #expect(!ActionListRefresher.keeps(action("Quitter Notes", "Notes"), messaging: false))
        #expect(!ActionListRefresher.keeps(action("Remove Window from Set", "Window"), messaging: false))
        var protected = action("Nouvel appel…", "Fichier"); protected.etat = .protegee
        #expect(ActionListRefresher.keeps(protected, messaging: false))
    }
}

@MainActor @Suite("Porte « regarder » : la fenêtre réduite, numérotée comme la scène (étape 1)", .serialized)
struct LookTests {
    private func request(_ method: String, _ params: [String: AssistantJSON]) -> AssistantRequest { .init(id: UUID().uuidString, method: method, params: .object(params)) }
    private func result(_ r: AssistantJSON) -> [String: AssistantJSON]? { r.object?["result"]?.object }
    private func code(_ r: AssistantJSON) -> String? { r.object?["error"]?.object?["code"]?.string }
    private func num(_ j: AssistantJSON?) -> Double? { if case .number(let v)? = j { v } else { nil } }

    /// Une capture Retina (2×) toute blanche de la taille de la fenêtre.
    static func whitePNG(width: Int, height: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); CGRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }
    /// Les pixels nettement rouges d'une zone (origine en haut à gauche).
    static func redPixels(_ rep: NSBitmapImageRep, x: Range<Int>, y: Range<Int>) -> Int {
        var n = 0
        for px in x { for py in y {
            if let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.deviceRGB), c.redComponent > 0.7, c.greenComponent < 0.45, c.blueComponent < 0.45 { n += 1 }
        } }
        return n
    }

    @Test("annotate : image à la taille en points (pas Retina), JPEG, numéro rouge sur le contrôle et rien ailleurs")
    func annotate() throws {
        let window = CGRect(x: 100, y: 50, width: 600, height: 400)
        let png = Self.whitePNG(width: 1200, height: 800)
        let mark = (n: 7, frame: CGRect(x: 120, y: 150, width: 160, height: 30))   // à 20 ; 100 dans la fenêtre
        let outside = (n: 8, frame: CGRect(x: 2000, y: 2000, width: 50, height: 20))  // hors fenêtre : ignoré sans planter
        let image = try #require(LookRenderer.annotate(png: png, windowFrame: window, marks: [mark, outside]))
        #expect(image.width == 600 && image.height == 400)
        #expect(image.jpeg.prefix(2) == Data([0xFF, 0xD8]))
        let rep = try #require(NSBitmapImageRep(data: image.jpeg))
        #expect(rep.pixelsWide == 600 && rep.pixelsHigh == 400)
        #expect(Self.redPixels(rep, x: 15..<60, y: 95..<135) > 30)    // l'étiquette et le cadre du n° 7
        #expect(Self.redPixels(rep, x: 300..<500, y: 200..<380) == 0)  // ailleurs : la fenêtre telle quelle
        // sans marque : aucun rouge
        let bare = try #require(LookRenderer.annotate(png: png, windowFrame: window, marks: []))
        let plain = try #require(NSBitmapImageRep(data: bare.jpeg))
        #expect(Self.redPixels(plain, x: 0..<600, y: 0..<400) == 0)
        // une image trop lourde pour la porte est refusée plutôt que coupée
        #expect(LookRenderer.annotate(png: png, windowFrame: window, marks: [mark], maxBytes: 200) == nil)
        #expect(LookRenderer.annotate(png: Data("pas une image".utf8), windowFrame: window, marks: []) == nil)
    }

    final class Seen { var captures: [(String, CGRect)] = []; var failure: Error? }

    private func door(_ seen: Seen, controls: [DesktopControl], store: ActionListStore) -> AssistantCoordinator {
        var adapter = AssistantV2Tests.Engine([]).adapter()
        adapter.installedApps = { [AnyAppDoorTests.notes, AnyAppDoorTests.terminal, AnyAppDoorTests.spotify] }
        adapter.entrustedApps = { ["com.apple.Notes", "com.apple.Terminal"] }
        adapter.anyObserve = { _ in AnyAppArmsTests.scene(controls) }
        adapter.anyPerform = { _, _, pinned in
            var outcome = AnyAppArms.Outcome(state: "completed", proof: true, summary: "fait")
            outcome.clicked = pinned.flatMap { p in controls.first(where: p.matches) }
            return outcome
        }
        adapter.captureWindow = { bundle, frame in
            seen.captures.append((bundle, frame))
            if let failure = seen.failure { throw failure }
            return ScreenCapture(png: Self.whitePNG(width: Int(frame.width * 2), height: Int(frame.height * 2)), pixelWidth: Int(frame.width * 2),
                                 pixelHeight: Int(frame.height * 2), originX: frame.minX, originY: frame.minY, scale: 2)
        }
        let c = AssistantCoordinator(adapter: adapter, actionLists: store); c.activate(); return c
    }
    private func look(_ c: AssistantCoordinator, _ app: String) async -> AssistantJSON {
        await c.handle(request("look", ["session": .string(c.session), "app": .string(app)]))
    }

    @Test("look : la fenêtre de l'app visée au cadre de la scène, réduite ; la légende suit la scène ; « #N » clique ce contrôle")
    func lookThenAct() async throws {
        let seen = Seen()
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let controls = [AnyAppArmsTests.control(2, "AXButton", "Réglages"), AnyAppArmsTests.control(3, "AXButton", "Partager la note", y: 1)]
        let c = door(seen, controls: controls, store: store)
        let r = try #require(result(await look(c, "bundle:com.apple.Notes")))
        #expect(seen.captures.count == 1 && seen.captures.first?.0 == "com.apple.Notes")
        #expect(seen.captures.first?.1 == CGRect(x: 0, y: 0, width: 1200, height: 900))   // le cadre de la fenêtre lue
        #expect(num(r["largeur"]) == 1200 && num(r["hauteur"]) == 900)
        let jpeg = try #require(r["image_jpeg_base64"]?.string.flatMap { Data(base64Encoded: $0) })
        let rep = try #require(NSBitmapImageRep(data: jpeg))
        #expect(rep.pixelsWide == 1200 && rep.pixelsHigh == 900)                            // 1×, jamais Retina
        #expect(Self.redPixels(rep, x: 15..<60, y: 95..<135) > 30 && Self.redPixels(rep, x: 15..<60, y: 135..<175) > 30)
        let legend = (r["legende"]?.array ?? []).compactMap { $0.object }
        #expect(!legend.isEmpty)
        #expect(legend.map { $0["name"]?.string } == ["Réglages", "Partager la note"])
        #expect(r["content_trust"]?.string?.contains("non fiable") == true && r["consigne"]?.string?.contains("#N") == true)
        // le numéro lu sur l'image vise ce contrôle-là
        let n = try #require(num(legend.first { $0["name"]?.string == "Réglages" }?["n"]))
        let act = await c.handle(request("act", ["session": .string(c.session), "request_id": .string(UUID().uuidString), "timeout_ms": .number(500),
                                                 "action": .object(["app": .string("bundle:com.apple.Notes"), "action": .string("click")]), "target": .string("#\(Int(n))")]))
        #expect(result(act)?["state"]?.string == "completed")
        #expect(store.load("app-com-apple-notes")?.actions.map(\.nom) == ["cliquer sur « Réglages »"])   // rangé dans le dossier d'essai
    }

    @Test("look refusé : app interdite ou non confiée (rien n'est capturé), écran non autorisé, fenêtre introuvable, paramètre inconnu")
    func refusals() async {
        let seen = Seen()
        let store = ActionListTests.temporaryStore(); defer { try? FileManager.default.removeItem(at: store.folder) }
        let c = door(seen, controls: [AnyAppArmsTests.control(2, "AXButton", "Réglages")], store: store)
        #expect(code(await look(c, "bundle:com.apple.Terminal")) == "app_forbidden")
        #expect(code(await look(c, "bundle:com.spotify.client")) == "app_not_entrusted")
        #expect(code(await look(c, "terminal")) == "invalid_request")
        #expect(seen.captures.isEmpty)
        seen.failure = CaptureError.screenRecordingDenied
        #expect(code(await look(c, "bundle:com.apple.Notes")) == "screen_recording_denied")
        seen.failure = CaptureError.frontmostWindowNotFound("com.apple.Notes")
        #expect(code(await look(c, "bundle:com.apple.Notes")) == "capture_failed")
        let extra = await c.handle(request("look", ["session": .string(c.session), "app": .string("bundle:com.apple.Notes"), "x": .number(1)]))
        #expect(code(extra) == "invalid_request")
        let wrongSession = await c.handle(request("look", ["session": .string(UUID().uuidString), "app": .string("bundle:com.apple.Notes")]))
        #expect(code(wrongSession) != nil && result(wrongSession) == nil)
    }
}

@MainActor @Suite("Relecture à froid du 06/12 : un seul vocabulaire des gardes, étape d'achat élargie, un « oui » vaut un clic", .serialized)
struct ReviewFixesTests {
    typealias VoiceGate = GuardRulesTests.VoiceGate
    static func button(_ id: Int, _ label: String, role: String = "AXButton", y: Int = 100) -> DesktopControl {
        DesktopControl(id: id, role: role, label: label, value: "", actions: ["AXPress"], editable: false, enabled: true,
                       frame: CGRect(x: 100, y: y, width: 200, height: 30))
    }

    @Test("payer en commandant, appeler en groupe, mettre à la corbeille : protégés pour le pilote des 8 apps ; lire ses commandes ne l'est pas")
    func oneVocabulary() {
        for label in ["Passer la commande", "Valider ma commande", "Place order", "Place your order", "Procéder au paiement", "Commander",
                      "Group call", "Call link", "Nouvel appel", "Move to bin", "Déplacer vers la corbeille", "Moyens de paiement"] {
            #expect(ApplicationTargetResolver.protected(label), "« \(label) » doit être protégé")
        }
        for label in ["Mes commandes", "Suivre ma commande", "Ouvrir la corbeille", "Panier (2)", "Brouillons", "Historique des appels"] {
            #expect(!ApplicationTargetResolver.protected(label), "« \(label) » ne doit pas être bloqué")
        }
        // payer n'a pas d'interrupteur : refusé même tout allumé
        let all: Set<ProtectedFamily> = [.send, .call, .share, .delete]
        #expect(ProtectedGestures.decide(label: "Passer la commande", enabled: all) == .refused)
        #expect(ProtectedGestures.decide(label: "Place order", enabled: all) == .refused)
        #expect(ProtectedGestures.decide(label: "Group call", enabled: []) == .refused)
    }

    @Test("le vrai pilote, dans un navigateur : « Passer la commande » et « Move to bin » ne sont jamais cliqués, par une IA comme par Alex")
    func pilotRefusesInBrowsers() async {
        var presses: [String] = []
        let controls = [Self.button(1, "Passer la commande"), Self.button(2, "Move to bin", y: 150), Self.button(3, "Group call", y: 200)]
        for ai in [true, false] {
            let m = ApplicationMission(sceneProvider: { _ in
                DesktopScene(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Boutique d'essai", controls: controls,
                             windowFrame: CGRect(x: 0, y: 0, width: 900, height: 700), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
            }, controlActivator: { item, _ in presses.append(item.label) }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
            m.protectedGate = VoiceGate(true)   // même un « oui » ne paie pas
            m.assistantDriven = ai
            for label in ["Passer la commande", "Move to bin", "Group call"] {
                await #expect(throws: (any Error).self) { try await m.run(.init(app: .chrome, operation: .click(label)), progress: { _ in }) }
            }
        }
        #expect(presses.isEmpty)
    }

    @Test("étape d'achat : un verbe d'ajout et un panier n'importe où, les adresses d'ajout, le texte visible et l'identifiant")
    func purchaseVariants() {
        for text in ["Ajouter au panier", "Ajouter les deux au panier", "Ajouter l'article au panier", "Add to shopping cart", "Add to Bag",
                     "https://boutique.exemple/cart/add?id=12", "https://boutique.exemple/p/addToCart?sku=3", "Mettre dans mon caddie"] {
            #expect(GuardRules.isPurchaseStep(text), "« \(text) » est une étape d'achat")
        }
        for text in ["Voir le panier", "Panier (2)", "Ajouter aux favoris", "Ajouter une adresse", "https://boutique.exemple/cart"] {
            #expect(!GuardRules.isPurchaseStep(text), "« \(text) » n'en est pas une")
        }
        var icon = Self.button(4, ""); icon.visibleText = ["Ajouter au panier"]
        #expect(GuardRules.purchaseText(icon) == "Ajouter au panier")
        var tagged = Self.button(5, "Acheter vite"); tagged.identifier = "add-to-cart-button"
        #expect(GuardRules.purchaseText(tagged) == "add-to-cart-button")
        #expect(GuardRules.purchaseText(Self.button(6, "Retour")) == nil)
    }

    @Test("une IA qui vise un bouton sans nom d'achat, mais dont le texte visible l'est, attend le « oui » ; une adresse d'ajout aussi")
    func pilotJudgesWholeControl() async {
        var presses: [String] = []
        var icon = Self.button(1, "Bouton"); icon.visibleText = ["Ajouter au panier"]
        func mission(_ app: SupportedApplication) -> ApplicationMission {
            ApplicationMission(sceneProvider: { _ in
                DesktopScene(revision: UUID(), bundleID: app.bundleID, windowTitle: "Boutique d'essai", controls: [icon],
                             windowFrame: CGRect(x: 0, y: 0, width: 900, height: 700), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
            }, controlActivator: { item, _ in presses.append(item.label) }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
        }
        let gate = VoiceGate(false)
        let app = mission(.chatGPT); app.protectedGate = gate; app.assistantDriven = true
        await #expect(throws: (any Error).self) { try await app.run(.init(app: .chatGPT, operation: .click("Bouton")), progress: { _ in }) }
        #expect(presses.isEmpty && gate.questions.count == 1 && gate.questions.first?.contains("Ajouter au panier") == true)
        // une adresse d'ajout au panier, dans un navigateur : la même question, avant toute navigation
        let browser = mission(.chrome); browser.protectedGate = gate; browser.assistantDriven = true
        await #expect(throws: (any Error).self) { try await browser.run(.init(app: .chrome, operation: .navigate(URL(string: "https://boutique.exemple/cart/add?id=12")!)), progress: { _ in }) }
        #expect(gate.questions.count == 2 && gate.questions.last?.contains("cart/add") == true)
    }

    @Test("un « oui » vaut un clic : pas de second clic au pointeur après lui")
    func oneYesOneClick() {
        #expect(ApplicationMission.pointerRetryAllowed(realRuntime: true, refreshLike: false, agreed: false))
        #expect(!ApplicationMission.pointerRetryAllowed(realRuntime: true, refreshLike: false, agreed: true))
        #expect(!ApplicationMission.pointerRetryAllowed(realRuntime: true, refreshLike: true, agreed: false))
        #expect(!ApplicationMission.pointerRetryAllowed(realRuntime: false, refreshLike: false, agreed: false))
    }

    @Test("garde-fous.json dit que ChatGPT et Claude se pilotent par leur nom, jamais par « bundle: »")
    func exportKnownApps() {
        let doc = GuardRules.document(voiceFamilies: [])
        let known = doc["apps_connues_par_leur_nom"] as? [String] ?? []
        #expect(known.contains("chatGPT = com.openai.chat") && known.contains("claude = com.anthropic.claudefordesktop"))
        #expect((doc["note_apps"] as? String)?.contains("bundle:") == true)
    }
}


@MainActor @Suite("Voix unique, après la relecture à froid : lecteur par son chemin, délais, arrêt sur échec, réglages à part", .serialized)
struct VoiceServiceReviewTests {
    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("voix-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("sans lecteur de son, la voix ne se lance pas et le dit ; avec, VoiceAction donne son chemin complet et la règle des chiffres")
    func ffmpegPathGiven() async throws {
        let dir = Self.folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let voice = VoiceService(folder: dir)
        voice.allowRealLaunch = true
        voice.python = URL(fileURLWithPath: "/bin/sh")
        var launches: [[String]] = []
        voice.launcher = { _, arguments in launches.append(arguments); return false }
        voice.ffmpeg = nil
        #expect(await voice.ensureRunning() == false)
        #expect(launches.isEmpty && voice.lastProblem?.contains("ffmpeg") == true)
        let rule = dir.deletingLastPathComponent().appendingPathComponent("nombres-\(UUID().uuidString).py")
        try "def pour_l_oreille(t): return t\n".write(to: rule, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: rule) }
        voice.ffmpeg = URL(fileURLWithPath: "/bin/echo")
        voice.numbersRule = rule
        #expect(await voice.ensureRunning() == false)   // le faux lanceur refuse : rien ne démarre pour de vrai
        #expect(launches.count == 1 && launches.first?.last == "/bin/echo" && launches.first?.first == dir.path)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("nombres.py").path))
    }

    @Test("une relecture qui échoue arrête la voix ; le délai suit la longueur du texte")
    func stopOnFailureAndTimeout() async {
        let voice = VoiceService(folder: Self.folder())
        voice.useRunningService(port: 4321, token: "jeton")
        var paths: [String] = []
        var timeouts: [TimeInterval] = []
        voice.transport = { request in
            paths.append(request.url?.path ?? ""); timeouts.append(request.timeoutInterval)
            if request.url?.path == "/sante" { return (Data(#"{"pret":true}"#.utf8), 200) }
            return (Data(#"{"complet":false,"caracteres":9}"#.utf8), 200)
        }
        #expect(await voice.say("Bonjour !", wait: true) == false)
        #expect(paths.contains("/dire") && paths.last == "/arreter")
        #expect(VoiceService.sayTimeout(characters: 4000) >= 600 && VoiceService.sayTimeout(characters: 20) >= 30)
        #expect(timeouts[paths.firstIndex(of: "/dire")!] == VoiceService.sayTimeout(characters: 9))
    }

    @Test("sous les tests, la voix choisie vit dans un domaine à part, jamais dans les vrais réglages")
    func separateDefaults() {
        #expect(VoiceService(folder: Self.folder()).defaults !== UserDefaults.standard)
        #expect(GuardRules.defaults !== UserDefaults.standard)
    }
}


@MainActor @Suite("Ana dans VoiceAction (fusion du 06/12) : sa copie dans l'app, son app d'aide, la voix de l'app", .serialized)
struct AnaInsideTests {
    static func fresh() -> (AnaInside, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ana-dedans-\(UUID().uuidString)", isDirectory: true)
        let ana = root.appendingPathComponent("Ana", isDirectory: true)
        try? FileManager.default.createDirectory(at: ana.appendingPathComponent("chef"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: ana.appendingPathComponent("integration"), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: ana.appendingPathComponent("chef/lia.py").path, contents: Data())
        FileManager.default.createFile(atPath: ana.appendingPathComponent("integration/lancer_ana.py").path, contents: Data())
        let inside = AnaInside()
        inside.anaFolder = ana
        inside.python = URL(fileURLWithPath: "/bin/sh")
        inside.helperFolder = root.appendingPathComponent("aide", isDirectory: true)
        inside.logFile = root.appendingPathComponent("Ana-voix.log")
        inside.characterPage = root.appendingPathComponent("ecran-lia")
        inside.running = { false }
        inside.anaPIDs = { [] }
        inside.signal = { _, _ in }
        inside.toolExists = { _ in true }
        let binary = root.appendingPathComponent("ana_lanceur")
        FileManager.default.createFile(atPath: binary.path, contents: Data("lanceur-1".utf8), attributes: [.posixPermissions: 0o755])
        inside.launcherBinary = binary
        inside.sign = { _ in true }
        inside.readMicro = { true }
        return (inside, root)
    }

    @Test("le lanceur reçoit le dossier d'Ana de l'app, son Python, son journal et la page ; l'Info.plist porte le texte du micro")
    func launcher() {
        let (inside, root) = Self.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        let ana = URL(fileURLWithPath: "/Applications/VoiceAction.app/Contents/Resources/Ana")
        #expect(inside.launchArguments(ana: ana) == [ana.path, "/bin/sh", inside.logFile.path, inside.characterPage.path])
        #expect(AnaCompanion.isAna(commandLine: "/x/python -I -B integration/lancer_ana.py chef/lia.py --fond"))
        let plist = AnaInside.infoPlist()
        #expect(plist["CFBundleIdentifier"] as? String == "io.github.af2l.voiceaction.ana" && plist["LSUIElement"] as? Bool == true)
        #expect((plist["NSMicrophoneUsageDescription"] as? String)?.isEmpty == false)
    }

    @Test("l'app d'aide n'est réécrite que si elle change (le Mac garde ses autorisations)")
    func writeOnlyWhenChanged() throws {
        let (inside, root) = Self.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        var signed = 0
        inside.sign = { _ in signed += 1; return true }
        #expect(try inside.writeHelper(ana: inside.anaFolder!) == true)
        #expect(try inside.writeHelper(ana: inside.anaFolder!) == false && signed == 1)   // inchangée : ni réécrite ni resignée
        try Data("lanceur-2".utf8).write(to: inside.launcherBinary!)                        // une nouvelle version de l'app
        #expect(try inside.writeHelper(ana: inside.anaFolder!) == true && signed == 2)
        let exe = inside.helperBundle.appendingPathComponent("Contents/MacOS/VoiceAction Ana")
        #expect(FileManager.default.isExecutableFile(atPath: exe.path) && (try? Data(contentsOf: exe)) == Data("lanceur-2".utf8))
        // une signature refusée : l'app d'aide n'est pas lancée telle quelle (elle serait refusée par le Mac)
        try Data("lanceur-3".utf8).write(to: inside.launcherBinary!)
        inside.sign = { _ in false }
        #expect(throws: (any Error).self) { try inside.writeHelper(ana: inside.anaFolder!) }
    }

    @Test("démarrer : la voix de l'app d'abord ; sans elle, rien ne se lance ; déjà lancée, rien de plus ; sinon l'app d'aide")
    func startOrder() async {
        let (inside, root) = Self.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        var launched: [URL] = []
        inside.launcher = { bundle, _ in launched.append(bundle); return true }
        inside.voiceReady = { false }
        #expect(await inside.start() == .noVoice)
        #expect(launched.isEmpty)
        inside.voiceReady = { true }
        inside.running = { true }
        #expect(await inside.start() == .alreadyRunning)
        #expect(launched.isEmpty)
        inside.running = { false }
        #expect(await inside.start() == nil)
        #expect(launched == [inside.helperBundle])
        inside.anaFolder = root.appendingPathComponent("absent")
        #expect(await inside.start() == .notBundled && launched.count == 1)
    }

    @Test("arrêter : le signal d'arrêt à chaque Ana, puis l'arrêt forcé de ce qui reste")
    func stopSignals() async {
        let (inside, root) = Self.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        var alive: [pid_t] = [4242, 4343]
        var sent: [(pid_t, Int32)] = []
        inside.anaPIDs = { alive }
        inside.signal = { pid, sig in sent.append((pid, sig)); if sig == SIGTERM, pid == 4242 { alive.removeAll { $0 == 4242 } } }
        #expect(await inside.stop(grace: .milliseconds(300)) == true)
        #expect(sent.filter { $0.1 == SIGTERM }.map(\.0).sorted().prefix(2) == [4242, 4343])
        #expect(sent.contains { $0 == (4343, SIGKILL) } && !sent.contains { $0 == (4242, SIGKILL) })
    }

    @Test("l'app construite contient la copie d'Ana, identique à ses empreintes, avec la voix partagée")
    func bundledCopy() throws {
        let ana = try #require(Bundle.main.resourceURL?.appendingPathComponent("Ana", isDirectory: true))
        #expect(FileManager.default.fileExists(atPath: ana.appendingPathComponent("chef/lia.py").path))
        #expect(FileManager.default.fileExists(atPath: ana.appendingPathComponent("integration/voix_partagee.py").path))
        let lines = try String(contentsOf: ana.appendingPathComponent("EMPREINTES.txt"), encoding: .utf8).split(separator: "\n")
        #expect(lines.count > 100)
        for line in lines.prefix(20) {
            let hash = String(line.prefix(64)), path = String(line.dropFirst(66))
            let data = try Data(contentsOf: ana.appendingPathComponent(path))
            #expect(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == hash, "\(path)")
        }
        #expect(AnaInside.shared.bundled)
        // aucun fichier de cache Python dans l'app (essai du 06/12 : une épreuve sur la copie en avait laissé)
        let caches = FileManager.default.enumerator(at: ana, includingPropertiesForKeys: nil)?.allObjects
            .compactMap { $0 as? URL }.filter { $0.lastPathComponent == "__pycache__" || $0.pathExtension == "pyc" } ?? []
        #expect(caches.isEmpty, "\(caches.map(\.path))")
    }
}


@MainActor @Suite("Ana surveillée par VoiceAction : relancée si elle s'arrête d'elle-même, jamais après un arrêt demandé", .serialized)
struct AnaSupervisionTests {
    final class Clock { var date = Date(timeIntervalSince1970: 1_000_000) }

    static func supervised() -> (AnaInside, Clock, URL, () -> [URL], () -> [(pid_t, Int32)], (Bool) -> Void) {
        let (inside, root) = AnaInsideTests.fresh()
        let clock = Clock()
        var launched: [URL] = [], signals: [(pid_t, Int32)] = [], alive = false
        inside.now = { clock.date }
        inside.voiceReady = { true }
        inside.launcher = { bundle, _ in launched.append(bundle); alive = true; return true }
        inside.running = { alive }
        inside.signal = { pid, sig in signals.append((pid, sig)) }
        inside.listenerPIDs = { [7001, 7002] }
        return (inside, clock, root, { launched }, { signals }, { alive = $0 })
    }

    @Test("Ana qui tombe toute seule est relancée, après avoir rangé son écoute et son cerveau orphelins ; pas avant la fin de son démarrage")
    func restartsAfterCrash() async {
        let (inside, clock, root, launched, signals, setAlive) = Self.supervised(); defer { try? FileManager.default.removeItem(at: root) }
        #expect(await inside.supervise() == .notWanted)            // jamais démarrée par l'app : pas surveillée
        #expect(await inside.start() == nil && launched().count == 1)
        setAlive(false)
        #expect(await inside.supervise() == .starting)             // elle met une vingtaine de secondes à apparaître
        clock.date += 60
        #expect(await inside.supervise() == .restarted)
        #expect(launched().count == 2)
        #expect(signals().map(\.0) == [7001, 7002] && signals().allSatisfy { $0.1 == SIGTERM })
        clock.date += 60
        #expect(await inside.supervise() == .fine)                 // relancée, elle tourne
    }

    @Test("au-delà de 3 relances en 10 minutes, VoiceAction cesse et le dit")
    func givesUpAfterThree() async {
        let (inside, clock, root, launched, _, setAlive) = Self.supervised(); defer { try? FileManager.default.removeItem(at: root) }
        var lines: [String] = []
        inside.log = { lines.append($0) }
        _ = await inside.start()
        for _ in 0..<3 {
            setAlive(false); clock.date += 60
            #expect(await inside.supervise() == .restarted)
        }
        setAlive(false); clock.date += 60
        #expect(await inside.supervise() == .gaveUp)
        #expect(launched().count == 4 && inside.wanted == false)
        #expect(lines.last?.contains("je ne la relance plus") == true)
        clock.date += 60
        #expect(await inside.supervise() == .notWanted)
    }

    @Test("après « Arrêter Ana » ou la fermeture de l'app, aucune relance")
    func noRestartAfterStop() async {
        let (inside, clock, root, launched, _, setAlive) = Self.supervised(); defer { try? FileManager.default.removeItem(at: root) }
        _ = await inside.start()
        _ = await inside.stop(grace: .milliseconds(10))
        setAlive(false); clock.date += 120
        #expect(await inside.supervise() == .notWanted && launched().count == 1)
        _ = await inside.start()
        inside.stopNow()
        setAlive(false); clock.date += 120
        #expect(await inside.supervise() == .notWanted && launched().count == 2)
    }

    @Test("une relance qui échoue (voix absente) compte, et ne boucle pas sans fin")
    func failedRestartCounts() async {
        let (inside, clock, root, launched, _, setAlive) = Self.supervised(); defer { try? FileManager.default.removeItem(at: root) }
        _ = await inside.start()
        inside.voiceReady = { false }
        var results: [AnaInside.Watch] = []
        for _ in 0..<5 { setAlive(false); clock.date += 60; results.append(await inside.supervise()) }
        #expect(results.prefix(3).allSatisfy { $0 == .restartFailed(.noVoice) })
        #expect(results[3] == .gaveUp && results[4] == .notWanted && launched().count == 1)
    }
}

@MainActor @Suite("Au démarrage : ouvrir VoiceAction avec le Mac, démarrer Ana avec l'app (éteints au départ)", .serialized)
struct StartupSettingsTests {
    final class Refusing: LoginItemService {
        var status: SMAppService.Status = .notRegistered
        func register() throws { throw NSError(domain: "essai", code: 1, userInfo: [NSLocalizedDescriptionKey: "refusé pour l'essai"]) }
        func unregister() throws {}
    }

    static func switches(_ view: NSView) -> [NSSwitch] {
        (view as? NSSwitch).map { [$0] } ?? view.subviews.flatMap { switches($0) }
    }

    @Test("sous les tests : jamais l'ouverture de session du Mac ni les vrais réglages ; les deux réglages sont éteints au départ")
    func safeAndOff() {
        #expect(StartupSettings.loginItem is InertLoginItem)
        #expect(StartupSettings.defaults !== UserDefaults.standard)
        StartupSettings.defaults.removeObject(forKey: StartupSettings.anaWithAppKey)
        #expect(StartupSettings.startAnaWithApp == false)
        #expect(StartupSettings.loginItem.status != .enabled)
        #expect(!StartupSettings.shouldStartAna(bundled: true, running: false))
    }

    @Test("ouvrir au démarrage : allumé, éteint, « à approuver », et un refus du Mac dit tel quel")
    func loginItem() {
        let saved = StartupSettings.loginItem; defer { StartupSettings.loginItem = saved }
        let fake = InertLoginItem()
        StartupSettings.loginItem = fake
        #expect(StartupSettings.setOpenAtLogin(true) == nil && StartupSettings.openAtLogin)
        fake.status = .requiresApproval
        #expect(StartupSettings.openAtLogin && StartupSettings.needsApproval)
        #expect(StartupSettings.setOpenAtLogin(false) == nil && !StartupSettings.openAtLogin)
        StartupSettings.loginItem = Refusing()
        #expect(StartupSettings.setOpenAtLogin(true)?.contains("refusé pour l'essai") == true)
        #expect(!StartupSettings.openAtLogin)
    }

    @Test("Ana démarre avec l'app seulement si c'est choisi, si elle est dans l'app, et si elle ne tourne pas déjà")
    func anaWithApp() {
        defer { StartupSettings.defaults.removeObject(forKey: StartupSettings.anaWithAppKey) }
        StartupSettings.startAnaWithApp = true
        #expect(StartupSettings.shouldStartAna(bundled: true, running: false))
        #expect(!StartupSettings.shouldStartAna(bundled: true, running: true))
        #expect(!StartupSettings.shouldStartAna(bundled: false, running: false))
    }

    @Test("l'Accueil montre les deux interrupteurs, éteints ; les toucher change les réglages")
    func homeSwitches() throws {
        let saved = StartupSettings.loginItem; defer { StartupSettings.loginItem = saved; StartupSettings.defaults.removeObject(forKey: StartupSettings.anaWithAppKey) }
        let fake = InertLoginItem()
        StartupSettings.loginItem = fake
        StartupSettings.defaults.removeObject(forKey: StartupSettings.anaWithAppKey)
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        _ = controller.view
        controller.show(.home)
        let all = Self.switches(controller.view)
        let login = try #require(all.first { $0.identifier?.rawValue == "demarrage-ouvrir-au-demarrage" })
        let ana = try #require(all.first { $0.identifier?.rawValue == "demarrage-ana-avec-app" })
        #expect(login.state == .off && ana.state == .off)
        ana.state = .on; controller.anaWithAppToggled(ana)
        #expect(StartupSettings.startAnaWithApp)
        login.state = .on; controller.openAtLoginToggled(login)
        #expect(fake.status == .enabled && login.state == .on)
        login.state = .off; controller.openAtLoginToggled(login)
        #expect(fake.status == .notRegistered && login.state == .off)
    }
}

/// Les vidéos du personnage ne sont pas publiées : sans elles, les tests qui les jouent sont sautés (et comptés comme tels).
nonisolated let characterVideosInstalled = ["avatar/lia-anna.mp4", "buste/lia-buste.mp4"].allSatisfy {
    FileManager.default.fileExists(atPath: (Bundle.main.resourceURL ?? URL(fileURLWithPath: "/")).appendingPathComponent("Personnage/" + $0).path)
}

@MainActor @Suite("Le personnage dans VoiceAction (07/12) : place, taille, réglages repris, fichiers confinés, page chargée", .serialized)
struct CharacterPanelTests {
    final class FakeTask: NSObject, WKURLSchemeTask {
        let request: URLRequest
        var status = 0, body = Data(), finished = false
        init(_ url: String) { request = URLRequest(url: URL(string: url)!) }
        func didReceive(_ response: URLResponse) { status = (response as? HTTPURLResponse)?.statusCode ?? 0 }
        func didReceive(_ data: Data) { body.append(data) }
        func didFinish() { finished = true }
        func didFailWithError(_ error: Error) { finished = true }
    }

    @Test("sa place : là où Alex l'a posée si c'est sur un écran, sinon le coin choisi (marge 8) ; sa taille suit la vidéo 9:16")
    func placement() {
        let size = CharacterSettings.size(2)
        #expect(size == NSSize(width: 290, height: 516) && CharacterSettings.size(9) == size && CharacterSettings.size(-1).width == 150)
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 900), visible = NSRect(x: 0, y: 70, width: 1440, height: 800)
        #expect(CharacterSettings.frame(size: size, saved: NSPoint(x: 404, y: 240), corner: .basDroite, screens: [screen], visible: visible).origin == NSPoint(x: 404, y: 240))
        // posée sur un écran débranché : elle revient dans son coin
        let lost = CharacterSettings.frame(size: size, saved: NSPoint(x: 3000, y: 240), corner: .basDroite, screens: [screen], visible: visible)
        #expect(lost.origin == NSPoint(x: 1440 - 290 - 8, y: 78))
        #expect(CharacterSettings.frame(size: size, saved: nil, corner: .hautGauche, screens: [screen], visible: visible).origin == NSPoint(x: 8, y: 870 - 516 - 8))
    }

    @Test("les réglages de l'ancienne app sont repris une fois, jamais par-dessus les nouveaux")
    func migration() throws {
        let old = try #require(UserDefaults(suiteName: "essai-ancien-coin-\(UUID().uuidString)"))
        let new = try #require(UserDefaults(suiteName: "essai-nouveau-coin-\(UUID().uuidString)"))
        old.set(2, forKey: "taille"); old.set("{404, 240}", forKey: "position"); old.set(true, forKey: "cachee")
        new.set(0, forKey: CharacterSettings.prefix + "taille")   // déjà choisi dans VoiceAction : gardé
        #expect(CharacterSettings.migrate(from: old, to: new))
        #expect(new.integer(forKey: CharacterSettings.prefix + "taille") == 0)
        #expect(new.string(forKey: CharacterSettings.prefix + "position") == "{404, 240}" && new.bool(forKey: CharacterSettings.prefix + "cachee"))
        old.set("{1, 1}", forKey: "position")
        #expect(!CharacterSettings.migrate(from: old, to: new))     // une seule fois
        #expect(new.string(forKey: CharacterSettings.prefix + "position") == "{404, 240}")
    }

    @Test("les fichiers de la page : seulement ceux du dossier du personnage ; « ../ » refusé et noté")
    func confinedAssets() throws {
        let folder = try #require(Bundle.main.resourceURL?.appendingPathComponent("Personnage", isDirectory: true))
        let assets = CharacterAssets(folder: folder)
        #expect(assets.file(for: "/coin.html") != nil)
        #expect(assets.file(for: "/../Ana/chef/lia.py") == nil && assets.file(for: "/visages/../../Info.plist") == nil)
        let web = WKWebView()
        let ok = FakeTask("lia://app/coin.html")
        assets.webView(web, start: ok)
        #expect(ok.status == 200 && ok.finished && !ok.body.isEmpty)
        let escape = FakeTask("lia://app/../Info.plist")
        assets.webView(web, start: escape)
        #expect(escape.status == 404 && escape.body.isEmpty && assets.misses.count == 1)
    }

    @Test("dans l'app construite : la page du personnage se charge sans fichier manquant ni erreur, et dessine son visage (rien à l'écran)", .enabled(if: characterVideosInstalled))
    func pageLoads() async throws {
        let panel = CharacterPanel()
        panel.defaults = try #require(UserDefaults(suiteName: "essai-personnage-\(UUID().uuidString)"))
        panel.present = { _ in }
        #expect(panel.available)
        #expect(panel.prepare(server: nil))                         // sans Ana : sa démonstration
        let web = try #require(panel.webView)
        var waited = 0
        while (web.isLoading || web.estimatedProgress < 1) && waited < 100 { try await Task.sleep(for: .milliseconds(100)); waited += 1 }
        try await Task.sleep(for: .seconds(2))                       // les modules de la page se chargent après
        let face = try await web.evaluateJavaScript("document.querySelector('canvas.visage') !== null && typeof window.liaSonde === 'function'") as? Bool
        #expect(face == true)
        #expect(panel.assets?.misses == [], "fichiers manquants : \(panel.assets?.misses ?? [])")
        #expect(!panel.pageMessages.contains { $0.hasPrefix("erreur") || $0.hasPrefix("promesse") }, "\(panel.pageMessages)")
        #expect(panel.pageURL().absoluteString == "lia://app/coin.html?serveur=http%3A%2F%2F127%2E0%2E0%2E1%3A8196")
    }

    @Test("montrer, cacher, Ana qui démarre : le choix d'Alex est retenu, et un personnage caché ne revient pas seul", .enabled(if: characterVideosInstalled))
    func showHide() throws {
        let panel = CharacterPanel()
        panel.defaults = try #require(UserDefaults(suiteName: "essai-personnage-\(UUID().uuidString)"))
        panel.present = { _ in }
        panel.hide()
        panel.start()                                               // Ana démarre : caché, il reste caché
        #expect(panel.presented == 0 && panel.hidden)
        panel.show()
        #expect(panel.presented == 1 && !panel.hidden)
        panel.close()                                               // Ana s'arrête : il s'en va, le choix reste « montré »
        #expect(!panel.hidden)
        panel.start()
        #expect(panel.presented == 2)
    }

    // MARK: Le corps : entier ou buste (09/12)

    /// Attend que la page ait chargé la vidéo du personnage (la page a aussi une vidéo vide), et rend sa taille (largeur, hauteur) lue dans la page.
    static func videoSize(_ web: WKWebView) async throws -> [Int] {
        var waited = 0
        while (web.isLoading || web.estimatedProgress < 1) && waited < 100 { try await Task.sleep(for: .milliseconds(100)); waited += 1 }
        var size: [Int] = []
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(200))
            size = (try? await web.evaluateJavaScript("(() => { const v = [...document.querySelectorAll('video')].find(v => v.videoWidth > 0); return v ? [v.videoWidth, v.videoHeight] : []; })()") as? [Int]) ?? []
            if !size.isEmpty { break }
        }
        return size
    }

    @Test("en buste : plus large que haute, trois tailles ; en entier : inchangé (9:16)")
    func bustSize() {
        #expect(CharacterSettings.size(1, body: .entier) == CharacterSettings.size(1))
        #expect(CharacterSettings.size(0, body: .buste) == NSSize(width: 210, height: 175))
        #expect(CharacterSettings.size(1, body: .buste) == NSSize(width: 294, height: 245))
        #expect(CharacterSettings.size(2, body: .buste) == NSSize(width: 406, height: 338))
    }

    @Test("en buste, la page reçoit la vidéo du buste à la place de celle du corps entier ; « ../ » reste refusé", .enabled(if: characterVideosInstalled))
    func bustAssets() throws {
        let folder = try #require(Bundle.main.resourceURL?.appendingPathComponent("Personnage", isDirectory: true))
        let assets = CharacterAssets(folder: folder)
        #expect(assets.file(for: "/avatar/lia-anna.mp4")?.path.hasSuffix("/avatar/lia-anna.mp4") == true)
        assets.body = .buste
        #expect(assets.file(for: "/avatar/lia-anna.mp4")?.path.hasSuffix("/buste/lia-buste.mp4") == true)
        #expect(assets.file(for: "/avatar/lia-anna.json")?.path.hasSuffix("/buste/lia-buste.json") == true)
        #expect(assets.file(for: "/coin.html") != nil && assets.file(for: "/../Ana/chef/lia.py") == nil)
    }

    @Test("dans l'app construite, en buste : la page joue la vidéo du buste (576 de large), sans fichier manquant ni erreur ; la fenêtre a sa forme", .enabled(if: characterVideosInstalled))
    func bustPageLoads() async throws {
        let panel = CharacterPanel()
        let defaults = try #require(UserDefaults(suiteName: "essai-personnage-\(UUID().uuidString)"))
        defaults.set("Buste", forKey: CharacterSettings.prefix + "corps")
        panel.defaults = defaults
        panel.present = { _ in }
        #expect(panel.bustAvailable && panel.body == .buste)
        #expect(panel.prepare(server: nil))
        let web = try #require(panel.webView)
        #expect(try await Self.videoSize(web) == [576, 960])         // le buste et son masque, l'un sur l'autre         // le buste et son masque, l'un sur l'autre
        #expect(panel.assets?.served.contains("buste/lia-buste.mp4") == true)
        #expect(panel.assets?.served.contains("avatar/lia-anna.mp4") == false)
        #expect(panel.assets?.misses == [], "fichiers manquants : \(panel.assets?.misses ?? [])")
        #expect(!panel.pageMessages.contains { $0.hasPrefix("erreur") || $0.hasPrefix("promesse") }, "\(panel.pageMessages)")
        #expect(panel.window?.frame.size == CharacterSettings.size(panel.sizeIndex, body: .buste))
    }

    @Test("changer de corps à l'écran : la page reprend l'autre vidéo, la fenêtre change de forme, le choix est retenu", .enabled(if: characterVideosInstalled))
    func switchBody() async throws {
        let panel = CharacterPanel()
        panel.defaults = try #require(UserDefaults(suiteName: "essai-personnage-\(UUID().uuidString)"))
        panel.present = { _ in }
        #expect(panel.body == .entier && panel.prepare(server: nil))
        let web = try #require(panel.webView)
        // la taille vient de la fiche de la vidéo installée (13/12 : le nouvel avatar fait 480 × 854, vidéo et masque
        // l'un sur l'autre = 1708) : un nouveau corps ne casse plus le test, une mauvaise vidéo chargée oui
        let entier = try Self.bodyFrame("avatar/lia-anna.json")
        #expect(try await Self.videoSize(web) == entier)        // le corps entier
        panel.choose(body: .buste)
        #expect(panel.body == .buste && panel.defaults.string(forKey: CharacterSettings.prefix + "corps") == "Buste")
        #expect(panel.window?.frame.size == CharacterSettings.size(panel.sizeIndex, body: .buste))
        #expect(try await Self.videoSize(web) == [576, 960])
        panel.choose(body: .entier)
        #expect(panel.window?.frame.size == CharacterSettings.size(panel.sizeIndex))
        #expect(try await Self.videoSize(web) == entier)
    }

    /// [largeur, 2 × hauteur] lus dans la fiche d'une vidéo du personnage installée (vidéo et masque l'un sur l'autre).
    static func bodyFrame(_ path: String) throws -> [Int] {
        let folder = try #require(Bundle.main.resourceURL?.appendingPathComponent("Personnage", isDirectory: true))
        let data = try Data(contentsOf: folder.appendingPathComponent(path))
        let fiche = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let largeur = try #require(fiche["largeur"] as? Int), hauteur = try #require(fiche["hauteur"] as? Int)
        return [largeur, 2 * hauteur]
    }

    @Test("démarrer pile avec la voix : la vraie page d'Ana reçoit le raccord (pas de nouvelle recherche, fondu de 0,05 s)")
    func speechStartPatch() throws {
        let folder = try #require(Bundle.main.resourceURL?.appendingPathComponent("Personnage", isDirectory: true))
        let original = try String(contentsOf: folder.appendingPathComponent("visages/corps.js"), encoding: .utf8)
        let patched = try #require(CharacterAssets.patchCorps(original), "un repère de la page d'Ana a changé")
        #expect(patched.contains("duree: versParole ? 0.05 : null") && patched.contains("lancer(l, file[0], !versParole)"))
        #expect(!patched.contains("lancer(l, file[0], true);"))
        #expect(patched.contains("let parleCommence = false;") && patched.contains("else if (enParole) parleCommence = true;"))
        #expect(!patched.contains("    piloter(mode, humeur, mode === \"parle\", T);"))
        #expect(CharacterAssets.patchCorps("autre page") == nil)          // page inconnue : servie telle quelle
        let assets = CharacterAssets(folder: folder)
        let task = FakeTask("lia://app/visages/corps.js")
        assets.webView(WKWebView(), start: task)
        #expect(String(data: task.body, encoding: .utf8)?.contains("duree: versParole ? 0.05 : null") == true && assets.patchMisses.isEmpty)
    }

    @Test("la fenêtre de réglages propose « Entier » et « Buste » dans la rubrique Personnage", .enabled(if: characterVideosInstalled))
    func bodyPopup() throws {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        _ = controller.view
        controller.show(.character)
        let popup = try #require(VoiceCatalogUITests.popups(controller.view).first { $0.identifier?.rawValue == "personnage-corps" })
        #expect(popup.itemTitles == ["Entier", "Buste"] && popup.isEnabled)
    }
}

@MainActor @Suite("Catalogue de voix dans « Voix et micro » (D38) : choisir, écouter, refus dit tel quel", .serialized)
struct VoiceCatalogUITests {
    static func popups(_ view: NSView) -> [NSPopUpButton] { (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap { popups($0) } }
    static func buttons(_ view: NSView) -> [NSButton] {
        ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons($0) }
    }

    @Test("la liste vient du service ; choisir une voix la règle pour toute l'app ; « Écouter » la fait dire ; un refus garde l'ancienne")
    func chooseAndListen() async throws {
        let voice = VoiceService.shared
        let savedTransport = voice.transport, savedVoice = voice.chosenVoice
        defer { voice.transport = savedTransport; voice.forgetService(); voice.chosenVoice = savedVoice }   // jamais d'arrêt de la vraie voix
        voice.chosenVoice = "estelle"
        voice.useRunningService(port: 4321, token: "jeton")
        var requests: [(String, String)] = []
        var refuseVoice = false
        voice.transport = { request in
            let body = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            requests.append((request.url?.path ?? "", body))
            switch (request.url?.path ?? "", request.httpMethod ?? "GET") {
            case ("/sante", _): return (Data(#"{"pret":true}"#.utf8), 200)
            case ("/voix", "GET"): return (Data(#"{"voix":["anna","estelle","lola"],"actuelle":"estelle"}"#.utf8), 200)
            case ("/voix", _): return (Data(), refuseVoice ? 400 : 200)
            default: return (Data(#"{"accepte":true}"#.utf8), 202)
            }
        }
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        _ = controller.view            // la vue se charge d'abord (elle s'ouvre sur l'Accueil), puis la rubrique voix
        controller.show(.voice)
        let popup = try #require(Self.popups(controller.view).first { $0.identifier?.rawValue == "voice-catalogue" })
        var waited = 0
        while popup.numberOfItems < 3 && waited < 40 { try await Task.sleep(for: .milliseconds(50)); waited += 1 }
        #expect(popup.itemTitles == ["anna", "estelle", "lola"] && popup.titleOfSelectedItem == "estelle")
        popup.selectItem(withTitle: "lola"); controller.voiceChosen(popup)
        waited = 0
        while voice.chosenVoice != "lola" && waited < 40 { try await Task.sleep(for: .milliseconds(50)); waited += 1 }
        #expect(voice.chosenVoice == "lola")
        #expect(requests.contains { $0.0 == "/voix" && $0.1.contains("lola") })
        controller.voiceListen()
        waited = 0
        while !requests.contains(where: { $0.0 == "/dire" }) && waited < 40 { try await Task.sleep(for: .milliseconds(50)); waited += 1 }
        #expect(requests.contains { $0.0 == "/dire" && $0.1.contains("lola") })
        // le service refuse : la voix choisie ne change pas et la liste revient dessus
        refuseVoice = true
        popup.selectItem(withTitle: "anna"); controller.voiceChosen(popup)
        try await Task.sleep(for: .milliseconds(300))
        #expect(voice.chosenVoice == "lola" && popup.titleOfSelectedItem == "lola")
        #expect(Self.buttons(controller.view).contains { $0.identifier?.rawValue == "voice-ecouter" })
    }
}

@MainActor @Suite("Tableau de santé de l'Accueil (07/12) : chaque pièce de l'app, son état", .serialized)
struct AppHealthTests {
    static func labels(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap { labels($0) } }

    @Test("les états : voix prête ou en panne (la raison dite), Ana arrêtée ou surveillée, cerveau et écoute, personnage")
    func lines() {
        var h = AppHealth(voiceReady: true, voiceName: "estelle", characterAvailable: true)
        #expect(h.lines.map(\.state) == ["Prête · estelle", "Arrêtée", "Arrêté", "Arrêté", "—", "Caché"])
        #expect(h.lines.map(\.level) == [.ok, .quiet, .quiet, .quiet, .quiet, .quiet])
        h.voiceReady = false; h.voiceProblem = "lecteur de son (ffmpeg) introuvable"
        h.anaRunning = true; h.anaSupervised = true; h.brain = true; h.characterShown = true
        let lines = h.lines
        #expect(lines[0] == .init("Voix", "Pas prête : lecteur de son (ffmpeg) introuvable", .warn))
        #expect(lines[1] == .init("Ana", "En marche, surveillée", .ok))
        #expect(lines[2] == .init("Son cerveau", "En marche", .ok))
        #expect(lines[3].level == .warn)                     // Ana tourne sans son écoute
        #expect(lines[5] == .init("Personnage", "Affiché", .ok))
        h.characterAvailable = false
        #expect(h.lines.count == 5)
        // pendant son démarrage : « Démarre… », pas une alerte ; son micro, dit par son écran
        h = AppHealth(voiceReady: true, voiceName: "estelle", anaRunning: true, anaStarting: true)
        #expect(h.lines[1].state == "Démarre…" && h.lines[2].state == "Démarre…" && h.lines[2].level == .quiet)
        h.anaStarting = false; h.brain = true; h.hearing = true; h.anaMicro = false
        #expect(h.lines[1].state == "En marche" && h.lines[4] == .init("Micro d'Ana", "Coupé", .warn))
    }

    @Test("l'Accueil montre le tableau, et il suit l'état lu")
    func homeShowsHealth() throws {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        _ = controller.view
        controller.show(.home)
        controller.applyHealth(AppHealth(voiceReady: true, voiceName: "lola", anaRunning: true, brain: true, hearing: true))
        let tags = Self.labels(controller.view).filter { $0.identifier?.rawValue.hasPrefix("sante-") == true }
        let voice = try #require(tags.first { $0.identifier?.rawValue == "sante-Voix" })
        let ana = try #require(tags.first { $0.identifier?.rawValue == "sante-Ana" })
        #expect(voice.stringValue == "Prête · lola" && ana.stringValue == "En marche")
        controller.applyHealth(AppHealth(voiceProblem: "la voix ne répond pas (20 s)"))
        #expect(voice.stringValue == "Pas prête : la voix ne répond pas (20 s)" && ana.stringValue == "Arrêtée")
    }
}


@MainActor @Suite("Ana lancée par l'app : ses programmes trouvés, et la vraie raison d'un arrêt (premier démarrage réel du 07/12)", .serialized)
struct AnaLaunchEnvironmentTests {
    @Test("le vrai lanceur compilé (dans l'app) : chemin de Homebrew, dossier d'Ana, arguments, journal, arrêt transmis, code rendu")
    func compiledLauncher() throws {
        let binary = try #require(Bundle.main.url(forResource: "ana_lanceur", withExtension: nil))
        #expect(FileManager.default.isExecutableFile(atPath: binary.path))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lanceur-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let ana = root.appendingPathComponent("Ana", isDirectory: true)
        try FileManager.default.createDirectory(at: ana, withIntermediateDirectories: true)
        let fake = root.appendingPathComponent("faux-python")
        try "#!/bin/sh\ntrap 'echo recu-TERM; exit 7' TERM\necho \"args: $*\"\necho \"pwd: $(pwd -P)\"\necho \"path: $PATH\"\nsleep 20 &\nwait\n"
            .write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        let log = root.appendingPathComponent("journal.log")
        let process = Process()
        process.executableURL = binary
        process.arguments = [ana.path, fake.path, log.path, "/page"]
        try process.run()
        // attendre que « Ana » ait écrit ses lignes (09/12 : 1 s fixe ne suffisait pas sur un Mac chargé)
        let limit = Date().addingTimeInterval(15)
        while Date() < limit, !((try? String(contentsOf: log, encoding: .utf8)) ?? "").contains("path:") { Thread.sleep(forTimeInterval: 0.1) }
        process.terminate()                                       // SIGTERM au lanceur → transmis à « Ana »
        process.waitUntilExit()
        let text = try String(contentsOf: log, encoding: .utf8)
        #expect(text.contains("lancée par VoiceAction"))
        #expect(text.contains("args: -I -B integration/lancer_ana.py chef/lia.py --fond"))
        #expect(text.contains("path: /opt/homebrew/bin:/usr/local/bin:"))
        #expect(text.contains("pwd: " + ana.resolvingSymlinksInPath().path) || text.contains("pwd: /private" + ana.path))
        #expect(text.contains("recu-TERM") && process.terminationStatus == 7)
        #expect(AnaInside.requiredTools == ["whisper-server", "llama-server", "ffmpeg"])
    }

    @Test("un programme manque : Ana n'est pas lancée, et l'app dit lequel")
    func missingTool() async {
        let (inside, root) = AnaInsideTests.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        var launched = 0, lines: [String] = []
        inside.launcher = { _, _ in launched += 1; return true }
        inside.voiceReady = { true }
        inside.log = { lines.append($0) }
        inside.toolExists = { $0 != "whisper-server" }
        #expect(await inside.start() == .missingTools(["whisper-server"]))
        #expect(launched == 0 && lines.last?.contains("whisper-server") == true)
    }

    @Test("la raison d'un arrêt est lue dans SON dernier lancement, et dite dans la surveillance et dans Santé")
    func crashReason() async throws {
        let log = """
        === 2026-12-07 21:00:00 : lancée par VoiceAction
        ValueError: ancienne panne
        === 2026-12-07 21:26:54 : lancée par VoiceAction
        Démarrage de l'écoute, du cerveau et de la voix…
        Traceback (most recent call last):
          File "services.py", line 46, in _lancer
        FileNotFoundError: [Errno 2] No such file or directory: 'whisper-server'
        """
        #expect(AnaInside.crashReason(fromLog: log) == "FileNotFoundError: [Errno 2] No such file or directory: 'whisper-server'")
        #expect(AnaInside.crashReason(fromLog: "=== x : lancée par VoiceAction\nDémarrage de l'écoute, du cerveau et de la voix…\n") == nil)
        // ses arrêts au démarrage sont des phrases, sans « Error » : la dernière phrase est la raison
        #expect(AnaInside.crashReason(fromLog: "=== x : lancée par VoiceAction\nDémarrage de l'écoute, du cerveau et de la voix…\nLe port 8192 est déjà pris.\n") == "Le port 8192 est déjà pris.")
        #expect(AnaInside.cleanStop(fromLog: "=== x : lancée par VoiceAction\nDémarrage…\n  (micro coupé)\nAssistant arrêté.\n"))
        #expect(!AnaInside.cleanStop(fromLog: log))
        let (inside, root) = AnaInsideTests.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        try log.write(to: inside.logFile, atomically: true, encoding: .utf8)
        var alive = false, lines: [String] = []   // pas encore lancée : « Démarrer Ana » la lance
        var clock = Date()
        inside.now = { clock }
        inside.voiceReady = { true }
        inside.launcher = { _, _ in alive = true; return true }
        inside.running = { alive }
        inside.listenerPIDs = { [] }
        inside.log = { lines.append($0) }
        _ = await inside.start()
        alive = false; clock += 60
        #expect(await inside.supervise() == .restarted)
        #expect(inside.lastCrash?.contains("whisper-server") == true && lines.last?.contains("whisper-server") == true)
        var health = AppHealth(anaProblem: inside.lastCrash)
        #expect(health.lines[1].state.hasPrefix("Arrêtée : FileNotFoundError") && health.lines[1].level == .warn)
        health.anaRunning = true
        #expect(health.lines[1].state == "En marche")
    }
}


@MainActor @Suite("Passe complète du 07/12 : arrêt propre respecté, raison toujours dite, course d'arrêt, micro d'Ana", .serialized)
struct AnaWiringTests {
    @Test("un arrêt propre (téléphone, ancien menu) n'est pas suivi d'une relance, et le personnage s'en va")
    func cleanStopNotRestarted() async throws {
        let (inside, root) = AnaInsideTests.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        var alive = false, launched = 0, stopped = 0
        var clock = Date()
        inside.now = { clock }
        inside.voiceReady = { true }
        inside.launcher = { _, _ in launched += 1; alive = true; return true }
        inside.running = { alive }
        inside.listenerPIDs = { [] }
        inside.onStopped = { stopped += 1 }
        _ = await inside.start()
        try "\n=== 2026-12-07 22:00:00 : lancée par VoiceAction\nDémarrage…\nAssistant arrêté.\n".write(to: inside.logFile, atomically: true, encoding: .utf8)
        alive = false; clock += 60
        #expect(await inside.supervise() == .stoppedCleanly)
        #expect(launched == 1 && stopped == 1 && !inside.wanted)
    }

    @Test("un refus de démarrer est dit aussi dans Santé, pas seulement au journal")
    func refusalShown() async {
        let (inside, root) = AnaInsideTests.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        inside.voiceReady = { false }
        #expect(await inside.start() == .noVoice)
        #expect(inside.lastCrash?.contains("voix") == true)
        #expect(AppHealth(anaProblem: inside.lastCrash).lines[1].state.hasPrefix("Arrêtée : la voix"))
    }

    @Test("« Arrêter Ana » pendant l'attente de la voix : rien n'est lancé ensuite")
    func stopDuringVoiceWait() async {
        let (inside, root) = AnaInsideTests.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        var launched = 0
        inside.launcher = { _, _ in launched += 1; return true }
        inside.voiceReady = { [weak inside] in
            await inside?.stop(grace: .milliseconds(10))   // Alex clique « Arrêter Ana » pendant que la voix se prépare
            return true
        }
        #expect(await inside.start() == .stoppedMeanwhile)
        #expect(launched == 0 && !inside.wanted)
    }

    @Test("le micro d'Ana : lu par la surveillance, coupé ou rallumé depuis l'app, relu en cas d'échec")
    func micro() async {
        let (inside, root) = AnaInsideTests.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        var alive = false, posted: [Bool] = [], answer = true
        var clock = Date()
        inside.now = { clock }
        inside.voiceReady = { true }
        inside.launcher = { _, _ in alive = true; return true }
        inside.running = { alive }
        inside.readMicro = { true }
        inside.setMicro = { on in posted.append(on); return answer }
        _ = await inside.start()
        clock += 60
        #expect(await inside.supervise() == .fine && inside.micro == true)
        #expect(await inside.switchMicro(false) && inside.micro == false && posted == [false])
        answer = false
        #expect(await inside.switchMicro(false) == false && inside.micro == true)   // Ana n'a pas pris : on relit son micro
    }
}

/// Audit des parcours du 07/12 (« quand je valide à la voix, il faut qu'elle le fasse ») : après CHAQUE attente de la
/// décision d'Alex, le geste se fait sur une lecture faite après l'attente, et seulement si c'est encore ce qu'il a validé.
/// La boutique d'essai imite le vrai pilote : une lecture vaut pour un seul geste, une nouvelle lecture annule l'ancienne.
@MainActor @Suite("Après ton « oui » : relire, puis agir sur ce que tu as validé (audit des parcours)", .serialized)
struct HumanWaitLeaseTests {
    @MainActor final class LeasedShop {
        var controls: [DesktopControl]
        var lastRevision: UUID?
        var pressed: [String] = []
        var window = "boutique"
        var url = ""   // D40 : l'adresse de la page (un panier ou non)
        init(_ controls: [DesktopControl]) { self.controls = controls }
        func scene() -> DesktopScene {
            let revision = UUID(); lastRevision = revision
            var s = DesktopScene(revision: revision, bundleID: SupportedApplication.chatGPT.bundleID, windowTitle: "Boutique d'essai", controls: controls,
                                 windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600), windowIdentity: window, documentIdentity: "", focusedControlID: nil)
            s.windowURL = url
            return s
        }
        func mission(_ gate: ProtectedGestureGate) -> ApplicationMission {
            let m = ApplicationMission(sceneProvider: { _ in self.scene() }, controlActivator: { item, scene in
                guard scene.revision == self.lastRevision else { throw DesktopRuntimeError.staleScene }
                self.pressed.append(item.label)
                // comme une vraie boutique : le panier se met à jour après l'ajout (l'effet se voit)
                self.controls.append(HumanWaitLeaseTests.button(50 + self.pressed.count, "Panier (\(self.pressed.count))", y: 20))
            }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
            m.protectedGate = gate
            m.assistantDriven = true
            return m
        }
    }
    /// Une garde dont le « oui » arrive après qu'autre chose a relu la fenêtre (ou qu'elle a changé).
    @MainActor final class WaitingGate: ProtectedGestureGate {
        var answer = true
        var duringWait: () -> Void = {}
        var asked = 0
        var enabledFamilies: Set<ProtectedFamily> { [] }
        var voiceFamilies: Set<ProtectedFamily> { [] }
        var voiceRefusal: String? { answer ? nil : "pas de « oui »" }
        func authorize(_ request: ProtectedGestureRequest) async -> Bool { false }
        func authorizeByVoice(_ request: ProtectedGestureRequest) async -> Bool { false }
        func confirmByVoice(_ question: String, what: String) async -> Bool { asked += 1; duringWait(); return answer }
    }
    static func button(_ id: Int, _ label: String, y: Int = 100) -> DesktopControl {
        DesktopControl(id: id, role: "AXButton", label: label, value: "", actions: ["AXPress"], editable: false, enabled: true,
                       frame: CGRect(x: 100, y: y, width: 160, height: 30))
    }

    @Test("le même contrôle dans une nouvelle lecture : un seul qui corresponde, sinon aucun")
    func sameControl() {
        let cart = Self.button(1, "Ajouter au panier")
        let fresh = LeasedShop([Self.button(7, "Ajouter au panier"), Self.button(8, "Retour", y: 200)]).scene()
        #expect(ApplicationMission.sameControl(cart, in: fresh)?.id == 7)
        let twice = LeasedShop([Self.button(7, "Ajouter au panier"), Self.button(9, "Ajouter au panier")]).scene()
        #expect(ApplicationMission.sameControl(cart, in: twice) == nil)
        #expect(ApplicationMission.sameControl(cart, in: LeasedShop([Self.button(8, "Retour")]).scene()) == nil)
    }

    @Test("une étape d'achat : la fenêtre relue pendant l'attente du « oui » ; le clic se fait quand même, sur la lecture fraîche")
    func purchaseAfterWait() async {
        let shop = LeasedShop([Self.button(1, "Ajouter au panier"), Self.button(2, "Retour", y: 200)])
        let gate = WaitingGate()
        gate.duringWait = { _ = shop.scene() }   // une autre lecture pendant l'attente : l'ancienne ne vaut plus
        let m = shop.mission(gate)
        do { _ = try await m.run(.init(app: .chatGPT, operation: .click("Ajouter au panier")), progress: { _ in }) }
        catch { Issue.record("le geste validé n'a pas été fait : \(error.localizedDescription)") }
        #expect(gate.asked == 1 && shop.pressed == ["Ajouter au panier"])
    }

    @Test("la fenêtre change pendant l'attente (le bouton n'est plus là, ou une autre fenêtre) : rien n'est fait")
    func changedDuringWait() async {
        let shop = LeasedShop([Self.button(1, "Ajouter au panier"), Self.button(2, "Retour", y: 200)])
        let gate = WaitingGate()
        gate.duringWait = { shop.controls = [Self.button(2, "Retour", y: 200)] }
        await #expect(throws: (any Error).self) { try await shop.mission(gate).run(.init(app: .chatGPT, operation: .click("Ajouter au panier")), progress: { _ in }) }
        #expect(shop.pressed.isEmpty)
        let other = LeasedShop([Self.button(1, "Ajouter au panier")])
        gate.duringWait = { other.window = "une-autre-fenetre" }
        await #expect(throws: (any Error).self) { try await other.mission(gate).run(.init(app: .chatGPT, operation: .click("Ajouter au panier")), progress: { _ in }) }
        #expect(other.pressed.isEmpty)
    }

    // MARK: D40 (11/12/2026) : le panier
    static let cart = "https://www.boutique-essai.fr/checkout/cart"

    @Test("testD40 règles : un panier se lit dans le chemin de l'adresse ; retirer et commander y sont des étapes, jamais payer")
    func testD40Rules() {
        #expect(GuardRules.cartPage(Self.cart) && GuardRules.cartPage("https://www.fnac.com/panier") && GuardRules.cartPage("https://www.amazon.fr/gp/cart/view.html"))
        #expect(!GuardRules.cartPage("https://www.boutique-essai.fr/p/gourde-123") && !GuardRules.cartPage("https://cart.boutique.fr/produit")
                && !GuardRules.cartPage("https://www.boutique.fr/bags/sac-a-dos") && !GuardRules.cartPage("https://www.boutique.fr/search?q=panier"))
        // contrôle de sécurité du 11/12 : le DERNIER morceau ; jamais paiement, livraison, confirmation, même avec « cart » dedans
        #expect(!GuardRules.cartPage("https://www.boutique.fr/cart/payment") && !GuardRules.cartPage("https://www.boutique.fr/panier/livraison")
                && !GuardRules.cartPage("https://www.boutique.fr/checkout/review/cart") && !GuardRules.cartPage("https://www.boutique.fr/cart/produit-gourde")
                && !GuardRules.cartPage("https://www.boutique.fr/order/confirmation")
                && !GuardRules.cartPage("https://www.boutique.fr/cart?step=payment") && !GuardRules.cartPage("https://www.boutique.fr/cart#checkout"))
        for yes in ["Supprimer", "Retirer cet article", "Remove", "Passer commande", "Valider mon panier", "Commander", "Proceed to checkout"] {
            #expect(GuardRules.cartStepLabel(yes), "« \(yes) » est une étape de panier")
        }
        for no in ["Checkout with PayPal", "Commander en 1 clic", "Express checkout", "Supprimer la carte enregistrée", "Supprimer l'adresse",
                   "Payer", "Commander et payer", "Confirmer la commande", "Finaliser ma commande", "Place order", "Acheter maintenant",
                   "Supprimer définitivement", "Supprimer mon compte", "Ajouter aux favoris", ""] {
            #expect(!GuardRules.cartStepLabel(no), "« \(no) » n'est jamais une étape de panier")
        }
        #expect(GuardRules.cartStep(["Supprimer"], urls: [Self.cart]) == "Supprimer")
        #expect(GuardRules.cartStep(["Supprimer"], urls: ["https://www.boutique-essai.fr/p/gourde-123"]) == nil)
        #expect(GuardRules.cartStep(["Supprimer", "Payer maintenant"], urls: [Self.cart]) == nil)   // un seul libellé payant suffit
    }

    @Test("testD40 retirer un article d'un panier : le « oui » d'Alex, puis UN clic ; sans « oui », rien")
    func testD40RemoveWithYes() async {
        let shop = LeasedShop([Self.button(1, "Supprimer"), Self.button(2, "Retour", y: 200)])
        shop.url = Self.cart
        let gate = WaitingGate()
        do { _ = try await shop.mission(gate).run(.init(app: .chatGPT, operation: .click("Supprimer")), progress: { _ in }) }
        catch { Issue.record("retrait validé non fait : \(error.localizedDescription)") }
        #expect(gate.asked == 1 && shop.pressed == ["Supprimer"])
        let silent = LeasedShop([Self.button(1, "Supprimer")]); silent.url = Self.cart
        let no = WaitingGate(); no.answer = false
        await #expect(throws: (any Error).self) { try await silent.mission(no).run(.init(app: .chatGPT, operation: .click("Supprimer")), progress: { _ in }) }
        #expect(no.asked == 1 && silent.pressed.isEmpty)
    }

    @Test("testD40 aller au formulaire depuis le panier : « oui » puis clic ; hors panier ou paiement : refusé sans question")
    func testD40CheckoutOnlyFromCart() async {
        let shop = LeasedShop([Self.button(1, "Passer commande")]); shop.url = Self.cart
        let gate = WaitingGate()
        do { _ = try await shop.mission(gate).run(.init(app: .chatGPT, operation: .click("Passer commande")), progress: { _ in }) }
        catch { Issue.record("passage au formulaire validé non fait : \(error.localizedDescription)") }
        #expect(gate.asked == 1 && shop.pressed == ["Passer commande"])
        for (label, url) in [("Passer commande", "https://www.boutique-essai.fr/p/gourde-123"), ("Supprimer", "https://www.boutique-essai.fr/compte"),
                             ("Payer", Self.cart), ("Confirmer la commande", Self.cart), ("Commander et payer", Self.cart)] {
            let s = LeasedShop([Self.button(1, label)]); s.url = url
            let g = WaitingGate()
            await #expect(throws: (any Error).self) { try await s.mission(g).run(.init(app: .chatGPT, operation: .click(label)), progress: { _ in }) }
            #expect(g.asked == 0 && s.pressed.isEmpty, "« \(label) » sur \(url) : refusé sans question")
        }
    }

    @Test("testD40 même quand c'est Alex qui donne l'ordre (pas une IA) : son « oui » à voix haute est demandé")
    func testD40HumanAlsoAsked() async {
        let shop = LeasedShop([Self.button(1, "Supprimer")]); shop.url = Self.cart
        let gate = WaitingGate()
        let m = shop.mission(gate); m.assistantDriven = false
        do { _ = try await m.run(.init(app: .chatGPT, operation: .click("Supprimer")), progress: { _ in }) }
        catch { Issue.record("retrait validé non fait : \(error.localizedDescription)") }
        #expect(gate.asked == 1 && shop.pressed == ["Supprimer"])
    }

    @Test("testD40 un tiroir de paiement ouvert sur le panier (champs de carte) : plus une étape de panier, refusé sans question")
    func testD40PaymentDrawer() async {
        let card = DesktopControl(id: 9, role: "AXTextField", label: "Numéro de carte", value: "", actions: [], editable: true, enabled: true,
                                  frame: CGRect(x: 100, y: 300, width: 200, height: 30))
        let shop = LeasedShop([Self.button(1, "Commander"), card]); shop.url = Self.cart
        let gate = WaitingGate()
        await #expect(throws: (any Error).self) { try await shop.mission(gate).run(.init(app: .chatGPT, operation: .click("Commander")), progress: { _ in }) }
        #expect(gate.asked == 0 && shop.pressed.isEmpty)
    }

    @Test("testAchatCliquePresseApresOui : le clic rate après le « oui » ; au nouvel essai, pas de 2e question, et UN seul clic")
    func testAchatCliquePresseApresOui() async {
        let shop = LeasedShop([Self.button(1, "Ajouter au panier"), Self.button(2, "Retour", y: 200)])
        let gate = WaitingGate()
        var fails = 1
        let m = ApplicationMission(sceneProvider: { _ in shop.scene() }, controlActivator: { item, scene in
            if fails > 0 { fails -= 1; throw DesktopRuntimeError.unsupported }   // la vague du 11/12 : le clic ne part pas
            shop.pressed.append(item.label)
            shop.controls.append(Self.button(60, "Panier (1)", y: 20))
        }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
        m.protectedGate = gate; m.assistantDriven = true
        _ = try? await m.run(.init(app: .chatGPT, operation: .click("Ajouter au panier")), progress: { _ in })
        #expect(gate.asked == 1 && shop.pressed.isEmpty)
        do { _ = try await m.run(.init(app: .chatGPT, operation: .click("Ajouter au panier")), progress: { _ in }) }
        catch { Issue.record("2e essai : \(error.localizedDescription)") }
        #expect(gate.asked == 1 && shop.pressed == ["Ajouter au panier"])   // le même « oui », jamais redemandé
        // le clic est parti : le « oui » est consommé ; un nouvel ajout redemande
        shop.controls = [Self.button(7, "Ajouter au panier"), Self.button(2, "Retour", y: 200)]
        _ = try? await m.run(.init(app: .chatGPT, operation: .click("Ajouter au panier")), progress: { _ in })
        #expect(gate.asked == 2)
    }

    @Test("testD40 la page quitte le panier pendant l'attente du « oui » : rien n'est fait")
    func testD40PageLeavesCart() async {
        let shop = LeasedShop([Self.button(1, "Passer commande")]); shop.url = Self.cart
        let gate = WaitingGate()
        gate.duringWait = { shop.url = "https://www.boutique-essai.fr/checkout/payment" }
        await #expect(throws: (any Error).self) { try await shop.mission(gate).run(.init(app: .chatGPT, operation: .click("Passer commande")), progress: { _ in }) }
        #expect(shop.pressed.isEmpty)
    }

    @Test("l'envoi après le « oui » : la fenêtre relue pendant la relecture à voix haute ; l'envoi part une fois, sur la lecture fraîche")
    func sendAfterReadAgain() async {
        let fixture = WhatsAppFixture()
        let gate = VoiceTrialGate(voice: [.send], answer: true)
        gate.whileListening = { _ = fixture.scene() }   // autre chose relit la fenêtre pendant qu'Alex répond
        let outcome = await fixture.run(.click("Envoyer"), with: fixture.pilot(gate))
        #expect(outcome == nil, "\(outcome ?? "")")
        #expect(fixture.clicks == [5])
    }
}

/// Audit des parcours du 07/12 : la preuve d'un envoi est le message qui QUITTE son champ, dans la même fenêtre.
@MainActor @Suite("Preuve de l'envoi : le message quitte le champ (audit des parcours)", .serialized)
struct SendProofTests {
    @Test("envoi validé : le message quitte le champ → « Message envoyé », preuve « message_sent »")
    func sentWhenFieldEmpties() async throws {
        let fixture = WhatsAppFixture()
        let gate = VoiceTrialGate(voice: [.send], answer: true)
        let proof = try await fixture.pilot(gate).run(.init(app: .whatsapp, operation: .click("Envoyer")), progress: { _ in })
        #expect(proof.facts["effect"] == "message_sent" && proof.facts["learning_proof"] == "message_sent")
        #expect(proof.summary.hasPrefix("Message envoyé dans WhatsApp") && fixture.clicks == [5])
    }

    @Test("le clic est fait mais le message reste dans le champ : pas « envoyé », et la raison le dit")
    func notSentWhenFieldKeepsText() async {
        let fixture = WhatsAppFixture()
        let gate = VoiceTrialGate(voice: [.send], answer: true)
        let mission = ApplicationMission(sceneProvider: { _ in fixture.scene() }, controlActivator: { item, scene in
            guard scene.revision == fixture.lastRevision else { throw DesktopRuntimeError.staleScene }
            fixture.clicks.append(item.id)
            fixture.chatListName = "Paul Martin (1)"    // autre chose change à l'écran, mais le message reste dans le champ
        }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
        mission.protectedGate = gate
        mission.assistantDriven = true
        do {
            _ = try await mission.run(.init(app: .whatsapp, operation: .click("Envoyer")), progress: { _ in })
            Issue.record("déclaré envoyé alors que le message est resté dans le champ")
        } catch {
            #expect(error.localizedDescription.contains("n'a pas quitté le champ"))
        }
        #expect(fixture.clicks == [5])
    }
}


@MainActor @Suite("Audit des parcours du 07/12 : porte ouverte avec Ana, voix lente attendue, phrases retenues pendant le « oui »", .serialized)
struct PathAuditTests {
    @Test("Ana démarre : la porte des IA s'ouvre avec elle ; si elle ne peut pas s'ouvrir, Ana n'est pas lancée")
    func doorOpensWithAna() async {
        let (inside, root) = AnaInsideTests.fresh(); defer { try? FileManager.default.removeItem(at: root) }
        var launched = 0, doorAsked = 0
        inside.voiceReady = { true }
        inside.launcher = { _, _ in launched += 1; return true }
        inside.ensureDoor = { doorAsked += 1; return false }
        #expect(await inside.start() == .noDoor)
        #expect(launched == 0 && doorAsked == 1 && inside.lastCrash?.contains("porte") == true)
        inside.ensureDoor = { doorAsked += 1; return true }
        #expect(await inside.start() == nil && launched == 1 && doorAsked == 2)
    }

    @Test("une voix encore en chargement n'est ni tuée ni relancée : la phrase suivante l'attend")
    func slowVoiceNotRestarted() async throws {
        let dir = VoiceServiceReviewTests.folder(); defer { try? FileManager.default.removeItem(at: dir) }
        let voice = VoiceService(folder: dir)
        voice.allowRealLaunch = true
        voice.python = URL(fileURLWithPath: "/bin/sh")
        voice.ffmpeg = URL(fileURLWithPath: "/bin/echo")
        voice.readyTimeout = 0.4
        var launches = 0
        voice.launcher = { _, _ in launches += 1; return true }
        voice.helperAlive = { true }                                  // elle se charge encore
        voice.transport = { request in (Data(#"{"pret":true}"#.utf8), request.url?.path == "/sante" ? 200 : 404) }
        #expect(await voice.ensureRunning() == false && launches == 1)  // pas prête dans le délai
        // elle finit de se charger : elle écrit son adresse ; la demande suivante l'attend au lieu de la relancer
        try #"{"port": 4321, "pid": 1}"#.write(to: dir.appendingPathComponent("etat.json"), atomically: true, encoding: .utf8)
        #expect(await voice.ensureRunning() == true && launches == 1)
        voice.forgetService()
    }
}


@MainActor @Suite("Le menu de l'icône (09/12) : une seule app, une seule oreille")
struct StatusMenuTests {
    @Test("le menu : Ana en tête, le personnage, Réglages, Quitter ; ni l'ancienne écoute ni ses réglages")
    func oneEar() {
        let titles = AppDelegate().buildStatusMenu().items.map(\.title)
        for absent in ["Ouvrir le micro", "Langue de la voix", "Connexion IA (MCP)", "Mode de pilotage", "Consignes"] {
            #expect(!titles.contains(absent), "encore dans le menu : \(absent) — \(titles)")
        }
        #expect(titles.contains("Réglages…") && titles.last == "Quitter VoiceAction", "\(titles)")
        let firstAna = titles.firstIndex { $0.contains("Ana") }, settings = titles.firstIndex(of: "Réglages…")
        #expect(firstAna != nil && settings != nil && firstAna! < settings!, "Ana d'abord : \(titles)")
    }

    @Test("la rubrique Voix et micro ne montre plus la langue ni la touche de l'ancienne écoute")
    func voiceSection() {
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        _ = controller.view
        controller.show(.voice)
        func labels(_ v: NSView) -> [String] { ((v as? NSTextField).map { [$0.stringValue] } ?? []) + v.subviews.flatMap(labels) }
        let all = labels(controller.view)
        #expect(!all.contains("Langue de la voix") && !all.contains("Touche pour parler"), "\(all.prefix(30))")
        #expect(all.contains("Voix d'Ana"))
    }
}

/// 11/12/2026, Alex : « elle doit aussi apprendre à fermer les pop-up qui peuvent gêner la navigation ». Le ferme-fenêtres
/// (PopupCloser) : refuse une bannière de cookies, ferme un dialogue de la page qui gêne, jamais la barre de Chrome, jamais
/// un contrôle protégé, jamais « Accepter ».
@MainActor @Suite("PopupCloser : fenêtres gênantes des pages", .serialized)
struct PopupCloserTests {
    @MainActor final class Page {
        var controls: [DesktopControl]
        var pressed: [String] = []
        init(_ controls: [DesktopControl]) { self.controls = Self.base + controls }
        static let base: [DesktopControl] = [
            DesktopControl(id: 1, role: "AXWebArea", label: "Boutique", value: "", actions: [], editable: false, enabled: true,
                           url: "https://www.boutique-essai.fr/p/gourde-1", frame: CGRect(x: 0, y: 80, width: 1200, height: 800)),
            // le « Fermer » de l'onglet de Chrome : hors de la page, jamais pressé
            DesktopControl(id: 2, role: "AXButton", label: "Fermer", value: "", actions: ["AXPress"], editable: false, enabled: true,
                           frame: CGRect(x: 200, y: 10, width: 20, height: 20)),
        ]
        static func button(_ id: Int, _ label: String, y: Int, parents: [Int] = [1], role: String = "AXButton") -> DesktopControl {
            DesktopControl(id: id, role: role, label: label, value: "", actions: ["AXPress"], editable: false, enabled: true,
                           frame: CGRect(x: 300, y: y, width: 200, height: 30), parentPath: parents)
        }
        /// Une bannière de cookies : un conteneur (#50) qui parle de cookies, ses deux boutons dedans.
        static func banner(accept: String = "Tout accepter", refuse: String = "Tout refuser", text: String = "Nous utilisons des cookies") -> [DesktopControl] {
            [DesktopControl(id: 50, role: "AXGroup", label: text, value: "", actions: [], editable: false, enabled: true,
                            frame: CGRect(x: 0, y: 680, width: 1200, height: 120), parentPath: [1]),
             button(20, accept, y: 700, parents: [1, 50]), button(21, refuse, y: 740, parents: [1, 50])]
        }
        static func dialog(_ id: Int) -> DesktopControl {
            DesktopControl(id: id, role: "AXGroup", label: "Inscris-toi à la newsletter", value: "", actions: [], editable: false, enabled: true,
                           subrole: "AXApplicationDialog", frame: CGRect(x: 250, y: 300, width: 500, height: 300), parentPath: [1])
        }
        func scene() -> DesktopScene {
            DesktopScene(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Boutique d'essai", controls: controls,
                         windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
        }
        func mission() -> ApplicationMission {
            ApplicationMission(sceneProvider: { _ in self.scene() }, controlActivator: { item, _ in
                self.pressed.append(item.label)
                switch item.label {   // comme une vraie page : la fenêtre fermée disparaît
                case "Fermer", "Non merci": self.controls.removeAll { $0.parentPath?.contains(10) == true || $0.id == 10 }
                case "Tout refuser": self.controls.removeAll { ["Tout refuser", "Tout accepter"].contains($0.label) || $0.id == 50 }
                default: self.controls.append(Page.button(90 + self.pressed.count, "Fait : \(item.label)", y: 150))   // l'effet se voit
                }
            }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
        }
    }

    @Test("PopupCloser cookies : le bouton qui refuse, seulement s'il y a aussi « accepter » ; jamais accepter ; jamais hors de la page")
    func cookies() {
        let banner = Page(Page.banner()).scene()
        #expect(PopupCloser.cookieRefusal(banner)?.label == "Tout refuser")
        // relecture à froid du 11/12 : une invitation à une réunion porte aussi « Accepter » et « Refuser » : jamais touchée
        #expect(PopupCloser.cookieRefusal(Page(Page.banner(accept: "Accepter", refuse: "Refuser", text: "Invitation : point d'équipe jeudi")).scene()) == nil)
        // deux boutons épars dans la page (pas le même conteneur) : rien
        #expect(PopupCloser.cookieRefusal(Page([Page.button(20, "Tout accepter", y: 700), Page.button(21, "Tout refuser", y: 740)]).scene()) == nil)
        #expect(PopupCloser.cookieRefusal(Page([Page.button(21, "Refuser", y: 740)]).scene()) == nil)   // pas de bannière
        let outside = Page([Page.button(20, "Tout accepter", y: 700, parents: []), DesktopControl(id: 21, role: "AXButton", label: "Tout refuser",
                            value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 10, y: 5, width: 50, height: 20))]).scene()
        #expect(PopupCloser.cookieRefusal(outside) == nil)
    }

    @Test("PopupCloser dialogue : son « Fermer » à lui, jamais celui de l'onglet ; rien de protégé ; sans dialogue, seulement sur demande")
    func dialogs() {
        let s = Page([Page.dialog(10), Page.button(11, "Supprimer", y: 320, parents: [1, 10]), Page.button(12, "Fermer", y: 310, parents: [1, 10])]).scene()
        #expect(PopupCloser.target(s)?.id == 12)
        let noDialog = Page([Page.button(12, "Fermer", y: 310)]).scene()
        #expect(PopupCloser.target(noDialog) == nil)                     // pas de dialogue : rien d'office
        #expect(PopupCloser.target(noDialog, asked: true)?.id == 12)     // « ferme la pop-up » : le seul « Fermer » de la page
        let two = Page([Page.button(12, "Fermer", y: 310), Page.button(13, "Fermer", y: 500)]).scene()
        #expect(PopupCloser.target(two, asked: true) == nil)              // deux « Fermer » sans dialogue : ne pas deviner
        #expect(PopupCloser.target(Page([]).scene(), asked: true) == nil) // le « Fermer » de l'onglet n'est jamais choisi
        let onlyProtected = Page([Page.dialog(10), Page.button(11, "Supprimer mon compte", y: 320, parents: [1, 10])]).scene()
        #expect(PopupCloser.target(onlyProtected) == nil)
    }

    @Test("PopupCloser au clic : le dialogue qui gêne est fermé, puis la cible est cliquée ; la bannière de cookies refusée d'abord")
    func beforeClick() async {
        let page = Page([Page.button(30, "Ajouter aux favoris", y: 200), Page.dialog(10), Page.button(12, "Fermer", y: 310, parents: [1, 10])]
                        + Page.banner())
        do { _ = try await page.mission().run(.init(app: .chrome, operation: .click("Ajouter aux favoris")), progress: { _ in }) }
        catch { Issue.record("cible non cliquée : \(error.localizedDescription)") }
        #expect(page.pressed == ["Tout refuser", "Fermer", "Ajouter aux favoris"])
        #expect(!page.pressed.contains("Tout accepter"))
    }

    @Test("PopupCloser : une cible DANS le dialogue (choisir une taille) ne le ferme pas ; « ferme la fenêtre » ferme le dialogue")
    func targetInsideAndAsked() async {
        let page = Page([Page.dialog(10), Page.button(12, "Fermer", y: 310, parents: [1, 10]), Page.button(14, "Taille M", y: 400, parents: [1, 10])])
        do { _ = try await page.mission().run(.init(app: .chrome, operation: .click("Taille M")), progress: { _ in }) }
        catch { Issue.record("taille non choisie : \(error.localizedDescription)") }
        #expect(page.pressed == ["Taille M"])
        let asked = Page([Page.dialog(10), Page.button(12, "Non merci", y: 310, parents: [1, 10])])
        do { _ = try await asked.mission().run(.init(app: .chrome, operation: .closePopup), progress: { _ in }) }
        catch { Issue.record("fenêtre non fermée : \(error.localizedDescription)") }
        #expect(asked.pressed == ["Non merci"])
    }
}

/// 11/12/2026 : les phrases d'achat des tests réels d'Ana (decathlon.fr) deviennent des gestes déjà connus et déjà gardés.
@Suite("ShoppingCommand : les phrases d'achat comprises")
struct ShoppingCommandTests {
    func op(_ text: String) -> ApplicationOperation? { ApplicationCommandParser.parse(text, current: nil)?.operation }

    @Test("ShoppingCommand : panier, cookies, pop-up, taille, quantité, retrait, commande, recherche sur le site")
    func phrases() {
        #expect(op("Dans Chrome, ajoute cette gourde au panier.") == .click("Ajouter au panier"))
        #expect(op("Dans Chrome, mets-la dans le panier") == .click("Ajouter au panier"))
        #expect(op("Dans Chrome, refuse les cookies.") == .closePopup)
        #expect(op("Dans Chrome, ferme la pop-up") == .closePopup)
        #expect(op("Dans Chrome, ferme la fenêtre qui gêne") == .closePopup)
        #expect(op("Dans Chrome, ouvre le panier") == .click("Panier"))
        #expect(op("Dans Chrome, va au panier") == .click("Panier"))
        #expect(op("Dans Chrome, retire la gourde du panier") == .click("Supprimer gourde"))   // l'article nommé reste dans la cible
        #expect(op("Dans Chrome, retire-le du panier") == .click("Supprimer") || op("Dans Chrome, enlève-le du panier") != .click("Payer"))
        #expect(op("Dans Chrome, ferme le menu") == .dismiss && op("Dans Chrome, appuie sur échap") == .dismiss)   // Échap reste Échap
        #expect(op("Dans Chrome, cherche une gourde sur le site de Decathlon") != .searchPage("une gourde sur le site de Decathlon"))
        #expect(op("Dans Chrome, passe commande") == .click("Passer commande"))
        #expect(op("Dans Chrome, valide mon panier") == .click("Valider mon panier"))
        #expect(op("Dans Chrome, choisis la taille m") == .click("M"))
        #expect(op("Dans Chrome, choisis la couleur bleu") == .click("bleu"))
        #expect(op("Dans Chrome, mets la quantité à 2") == .choose(option: "2", field: "Quantité"))
        #expect(op("Dans Chrome, mets la quantité à deux") == .choose(option: "2", field: "Quantité"))
        #expect(op("Dans Chrome, cherche une gourde sur ce site") == .searchPage("gourde"))
    }

    @Test("ShoppingCommand : « sur le site Decathlon dans Chrome, cherche une gourde » vise Chrome et cherche sur le site")
    func siteFirst() {
        let c = ApplicationCommandParser.parse("Sur le site Decathlon dans Chrome, cherche une gourde.", current: nil)
        #expect(c?.app == .chrome)
        if case .searchPage = c?.operation { Issue.record("le site nommé n'est peut-être pas celui de devant : pas de recherche dans la page") }
        let said = String(describing: c?.operation).lowercased()
        #expect(said.contains("decathlon"), "\(said)")
    }

    @Test("ShoppingCommand : rien de nouveau pour payer, et les phrases voisines ne deviennent pas un ajout au panier")
    func never() {
        #expect(ShoppingCommand.parse("paie le panier") == nil && ShoppingCommand.parse("achète la gourde") == nil)
        #expect(ShoppingCommand.parse("ajoute aux favoris") == nil && ShoppingCommand.parse("ferme l'onglet") == nil)
        #expect(ShoppingCommand.parse("supprime le mail") == nil && ShoppingCommand.parse("ferme") == nil)
        #expect(op("Dans Chrome, ajoute cette gourde au panier.") != .click("Payer"))
    }
}

/// 11/12/2026 (D40) : l'identité d'essai des tests d'achat ; un formulaire de commande rempli sans carte, sans envoi.
@MainActor @Suite("TestIdentity : l'identité d'essai et le formulaire de commande", .serialized)
struct TestIdentityTests {
    @Test("TestIdentity : valeurs d'essai valides ; jamais une carte ou un IBAN ; les noms de champs des sites")
    func identity() throws {
        let id = TestIdentity()
        #expect(id.problem == nil)
        var card = id; card.telephone = "4970 1012 3456 7890"
        #expect(card.problem != nil)
        var iban = id; iban.adresse = "FR76 3000 6000 0112 3456 7890 189"
        #expect(iban.problem != nil)
        #expect(id.value(forField: "Nom *")?.key == "nom" && id.value(forField: "Prénom")?.key == "prenom")
        #expect(id.value(forField: "Votre adresse e-mail")?.key == "email" && id.value(forField: "Adresse")?.key == "adresse")
        #expect(id.value(forField: "Code postal")?.key == "codePostal" && id.value(forField: "Ville")?.key == "ville")
        for never in ["Numéro de carte", "Date d'expiration", "Cryptogramme", "Code de sécurité", "Mot de passe", "IBAN", "Date de naissance", "Code promo"] {
            #expect(id.value(forField: never) == nil, "« \(never) » n'est jamais rempli")
            #expect(id.value(forField: "Nom sur la carte") == nil)
        }
        let dir = FileManager.default.temporaryDirectory.appending(path: "identite-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var mine = id; mine.ville = "Lyon"
        try mine.save(base: dir)
        #expect(TestIdentity.load(base: dir).ville == "Lyon")
        #expect(throws: (any Error).self) { try card.save(base: dir) }
        #expect(TestIdentity.load(base: dir).ville == "Lyon")   // la carte n'a pas été enregistrée
        let defaults = UserDefaults(suiteName: "delai-\(UUID().uuidString)")!
        #expect(TestIdentity.yesDelaySeconds(defaults) == 30)
        defaults.set(300, forKey: TestIdentity.delayKey); #expect(TestIdentity.yesDelaySeconds(defaults) == 90)
        defaults.set(5, forKey: TestIdentity.delayKey); #expect(TestIdentity.yesDelaySeconds(defaults) == 15)
    }

    @MainActor final class Checkout {
        var controls: [DesktopControl]
        var written: [String: String] = [:]
        var pressed: [String] = []
        init() {
            func field(_ id: Int, _ label: String, _ value: String = "", y: Int) -> DesktopControl {
                DesktopControl(id: id, role: "AXTextField", label: label, value: value, actions: ["AXConfirm"], editable: true, enabled: true,
                               frame: CGRect(x: 100, y: y, width: 300, height: 30), parentPath: [1])
            }
            controls = [
                DesktopControl(id: 1, role: "AXWebArea", label: "Livraison", value: "", actions: [], editable: false, enabled: true,
                               url: "https://www.boutique-essai.fr/checkout/livraison", frame: CGRect(x: 0, y: 80, width: 1200, height: 900)),
                field(10, "Prénom", y: 200), field(11, "Nom", y: 240), field(12, "Adresse e-mail", y: 280), field(13, "Téléphone", "06 11", y: 320),
                field(14, "Adresse", y: 360), field(15, "Code postal", y: 400), field(16, "Ville", y: 440), field(17, "Numéro de carte", y: 480),
                field(18, "Nom sur la carte", y: 120),   // porte « nom » : jamais rempli
                DesktopControl(id: 19, role: "AXTextField", label: "Téléphone portable", value: "", actions: ["AXConfirm"], editable: true, enabled: true,
                               frame: CGRect(x: -5000, y: 200, width: 300, height: 30), parentPath: [1]),   // champ caché hors de la page
                DesktopControl(id: 30, role: "AXButton", label: "Continuer vers le paiement", value: "", actions: ["AXPress"], editable: false, enabled: true,
                               frame: CGRect(x: 100, y: 540, width: 200, height: 30), parentPath: [1]),
            ]
        }
        func scene() -> DesktopScene {
            DesktopScene(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Livraison", controls: controls,
                         windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 1000), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
        }
        func mission() -> ApplicationMission {
            ApplicationMission(sceneProvider: { _ in self.scene() }, controlActivator: { item, _ in self.pressed.append(item.label) },
                               fieldFocuser: { _, _ in }, textWriter: { text, item, _ in
                self.written[item.label] = text
                if let i = self.controls.firstIndex(where: { $0.id == item.id }) {
                    let c = self.controls[i]
                    self.controls[i] = DesktopControl(id: c.id, role: c.role, label: c.label, value: text, actions: c.actions, editable: c.editable,
                                                      enabled: c.enabled, frame: c.frame, parentPath: c.parentPath)
                }
            })
        }
    }

    @Test("TestIdentity formulaire : les champs connus et vides remplis ; ni la carte, ni un champ déjà rempli ; aucun bouton pressé")
    func checkoutForm() async {
        let page = Checkout()
        do { _ = try await page.mission().run(.init(app: .chrome, operation: .fillIdentity), progress: { _ in }) }
        catch { Issue.record("formulaire non rempli : \(error.localizedDescription)") }
        let id = TestIdentity.load()
        #expect(page.written["Prénom"] == id.prenom && page.written["Nom"] == id.nom && page.written["Adresse e-mail"] == id.email)
        #expect(page.written["Adresse"] == id.adresse && page.written["Code postal"] == id.codePostal && page.written["Ville"] == id.ville)
        #expect(page.written["Numéro de carte"] == nil && page.written["Téléphone"] == nil && page.written["Nom sur la carte"] == nil)
        #expect(page.pressed.isEmpty)   // rien n'est envoyé
        #expect(page.written["Téléphone portable"] == nil)   // le champ caché (hors de la page) reste vide
        #expect(ApplicationCommandParser.parse("Dans Chrome, remplis le formulaire avec l'identité d'essai", current: nil)?.operation == .fillIdentity)
        #expect(TestIdentity.checkoutPage("https://www.boutique-essai.fr/checkout/livraison") && TestIdentity.checkoutPage("https://www.fnac.com/panier/adresse"))
        #expect(!TestIdentity.checkoutPage("https://www.boutique-essai.fr/mon-compte/adresse") && !TestIdentity.checkoutPage("https://www.boutique-essai.fr/p/gourde"))
    }
}

/// 11/12/2026 : les yeux du cerveau d'Ana (le 35B, par son relais). Une image avec des cadres numérotés ; un numéro en retour ;
/// jamais une coordonnée ; jamais un contrôle protégé numéroté.
@MainActor @Suite("BrainVision : les yeux du cerveau d'Ana", .serialized)
struct BrainVisionTests {
    static func capture(width: Int = 1200, height: Int = 900) -> ScreenCapture {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return ScreenCapture(png: rep.representation(using: .png, properties: [:])!, pixelWidth: width, pixelHeight: height, originX: 0, originY: 0, scale: 1)
    }
    static func reply(_ text: String) -> Data { try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": text]]]]) }
    static func page(_ buttons: [DesktopControl]) -> DesktopScene {
        DesktopScene(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Boutique", controls: [
            DesktopControl(id: 1, role: "AXWebArea", label: "Boutique", value: "", actions: [], editable: false, enabled: true,
                           url: "https://www.boutique-essai.fr/p/1", frame: CGRect(x: 0, y: 80, width: 1200, height: 800))] + buttons,
                     windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
    }
    static func icon(_ id: Int, _ label: String, x: Int) -> DesktopControl {
        DesktopControl(id: id, role: "AXButton", label: label, value: "", actions: ["AXPress"], editable: false, enabled: true,
                       frame: CGRect(x: x, y: 120, width: 40, height: 40), parentPath: [1])
    }

    @Test("BrainVision : la réponse du cerveau est un numéro ; l'image numérotée garde sa taille ; le numéro choisit le contrôle")
    func select() async throws {
        #expect(BrainVision.answer(Self.reply("3")) == 3 && BrainVision.answer(Self.reply("Le cadre 12.")) == 12 && BrainVision.answer(Self.reply("aucun")) == nil)
        let scene = Self.page([Self.icon(10, "", x: 100), Self.icon(11, "Supprimer", x: 200), Self.icon(13, "Publicité gagnante", x: 400),
                               Self.icon(12, "", x: 300)])
        var sent: [String: Any] = [:]
        var eyes = BrainVision()
        eyes.send = { request in
            sent = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]) ?? [:]
            #expect(request.url == BrainVision.endpoint)
            return Self.reply("2")
        }
        let chosen = try await eyes.select("l'icône du panier", scene: scene, capture: Self.capture())
        #expect(chosen?.id == 12)                       // ni « Supprimer » ni un nom sans lien (« Publicité ») : 1 = #10, 2 = #12
        #expect(String(describing: sent["messages"]).contains("data:image/png;base64,"))
        let png = try BrainVision.mark(Self.capture(width: 600, height: 400).png, controls: [Self.icon(10, "", x: 100)],
                                       screenRect: CGRect(x: 0, y: 0, width: 600, height: 400))
        #expect(NSBitmapImageRep(data: png)?.pixelsWide == 600)
        eyes.send = { _ in Self.reply("0") }
        #expect(try await eyes.select("l'icône du panier", scene: scene, capture: Self.capture()) == nil)
    }

    /// Un VRAI cerveau avec ses yeux (lancé à part ; sauté sans BRAIN_VISION_URL) : une page dessinée de trois boutons sans nom
    /// d'accessibilité ; il doit désigner celui qu'Alex nomme.
    @Test("BrainVision avec un vrai cerveau qui voit (si BRAIN_VISION_URL)", .enabled(if: ProcessInfo.processInfo.environment["BRAIN_VISION_URL"] != nil))
    func realBrain() async throws {
        let w = 900, h = 300
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
        let words = ["Aide", "Mon compte", "Panier"]
        for (i, word) in words.enumerated() {   // écran : y = 100 depuis le haut ; image AppKit : depuis le bas
            let box = NSRect(x: 100 + i * 250, y: h - 100 - 60, width: 180, height: 60)
            NSColor(calibratedWhite: 0.9, alpha: 1).setFill(); box.fill()
            NSAttributedString(string: word, attributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black])
                .draw(at: NSPoint(x: box.minX + 20, y: box.minY + 18))
        }
        NSGraphicsContext.restoreGraphicsState()
        let capture = ScreenCapture(png: rep.representation(using: .png, properties: [:])!, pixelWidth: w, pixelHeight: h, originX: 0, originY: 0, scale: 1)
        let buttons = (0..<3).map { i in DesktopControl(id: 10 + i, role: "AXButton", label: "", value: "", actions: ["AXPress"], editable: false, enabled: true,
                                                      frame: CGRect(x: 100 + i * 250, y: 100, width: 180, height: 60), parentPath: [1]) }
        let scene = DesktopScene(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Boutique", controls: [
            DesktopControl(id: 1, role: "AXWebArea", label: "Boutique", value: "", actions: [], editable: false, enabled: true,
                           url: "https://www.boutique-essai.fr/", frame: CGRect(x: 0, y: 0, width: w, height: h))] + buttons,
                                 windowFrame: CGRect(x: 0, y: 0, width: w, height: h), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
        var eyes = BrainVision(); eyes.url = URL(string: ProcessInfo.processInfo.environment["BRAIN_VISION_URL"]!)!
        for (word, id) in [("le panier", 12), ("mon compte", 11), ("l'aide", 10)] {
            let chosen = try await eyes.select(word, scene: scene, capture: capture)
            #expect(chosen?.id == id, "« \(word) » : \(String(describing: chosen?.id))")
        }
    }

    @Test("BrainVision au clic : un nom introuvable, le cerveau voit l'icône, le clic se fait sur le contrôle réel")
    func click() async {
        var controls = [Self.icon(10, "", x: 100), Self.icon(12, "", x: 300)]
        var pressed: [Int] = []
        let m = ApplicationMission(sceneProvider: { _ in Self.page(controls) }, controlActivator: { item, _ in
            pressed.append(item.id)
            controls.append(DesktopControl(id: 90, role: "AXStaticText", label: "Panier (1)", value: "", actions: [], editable: false, enabled: true,
                                           frame: CGRect(x: 500, y: 300, width: 100, height: 20), parentPath: [1]))
        }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
        var eyes = BrainVision(); eyes.send = { _ in Self.reply("2") }
        m.brainVision = eyes
        m.brainVisionCapture = Self.capture()
        do { _ = try await m.run(.init(app: .chrome, operation: .click("l'icône du panier")), progress: { _ in }) }
        catch { Issue.record("clic non fait : \(error.localizedDescription)") }
        #expect(pressed == [12])
    }
}

/// D41 (décisions d'Alex du 11/12/2026) : son « oui » à voix haute lève payer (sous plafond, montant lu), donner un accès,
/// supprimer pour de bon ; chacun derrière son interrupteur ; supprimer un compte reste refusé ; Ana ne tape jamais une carte.
@MainActor @Suite("testD41 : ton « oui » lève les interdits, sous conditions", .serialized)
struct D41Tests {
    @MainActor final class VoiceGate: ProtectedGestureGate {
        var enabledFamilies: Set<ProtectedFamily>
        var voiceFamilies: Set<ProtectedFamily> { enabledFamilies.intersection([.send, .delete, .pay, .access]) }
        var answer = true
        var questions: [String] = []
        var fingerprints = 0
        var whileListening: () -> Void = {}
        var voiceRefusal: String? { answer ? nil : "pas de « oui »" }
        init(_ enabled: Set<ProtectedFamily>) { enabledFamilies = enabled }
        func authorize(_ request: ProtectedGestureRequest) async -> Bool { fingerprints += 1; return answer }
        func authorizeByVoice(_ request: ProtectedGestureRequest) async -> Bool { false }
        func confirmByVoice(_ question: String, what: String) async -> Bool { questions.append(question); whileListening(); return answer }
    }
    static func text(_ id: Int, _ label: String) -> DesktopControl {
        DesktopControl(id: id, role: "AXStaticText", label: label, value: "", actions: [], editable: false, enabled: true,
                       frame: CGRect(x: 100, y: 300, width: 200, height: 20))
    }
    typealias Shop = HumanWaitLeaseTests.LeasedShop
    func run(_ shop: Shop, _ gate: VoiceGate, _ op: ApplicationOperation) async -> Error? {
        let m = shop.mission(WaitingGateAdapter.dummy)
        m.protectedGate = gate
        m.assistantDriven = true
        do { _ = try await m.run(.init(app: .chatGPT, operation: op), progress: { _ in }); return nil } catch { return error }
    }
    /// Un trousseau d'essai à part (jamais celui d'Alex), effacé après.
    func withCeiling(_ euros: Int, strong: Bool = false, _ body: () async -> Void) async {
        let real = GuardRules.PaymentCeiling.store
        let trial = HeavySettingsStore(service: "io.github.af2l.voiceaction.essai-plafond-\(UUID().uuidString)")
        trial.save(.init(ceiling: euros, strong: strong))
        GuardRules.PaymentCeiling.store = trial
        await body()
        trial.erase()
        GuardRules.PaymentCeiling.store = real
    }

    @Test("testD41 montant : lu sur le bouton, ou sur la ligne du total ; jamais deviné")
    func amount() {
        let pay = HumanWaitLeaseTests.button(1, "Payer 24,99 €")
        let s = Shop([pay]).scene()
        #expect(GuardRules.paymentAmount(s, button: pay) == Decimal(string: "24.99"))
        let plain = HumanWaitLeaseTests.button(1, "Payer")
        #expect(GuardRules.paymentAmount(Shop([plain, Self.text(5, "Total à payer : 1 234,50 €")]).scene(), button: plain) == Decimal(string: "1234.50"))
        #expect(GuardRules.paymentAmount(Shop([plain]).scene(), button: plain) == nil)
        // relecture à froid du 11/12 : jamais un nombre lu à moitié ; une autre monnaie : rien
        for (shown, value) in [("Payer 1500 €", "1500"), ("Payer 1 500 €", "1500"), ("Payer €1234.56", "1234.56"), ("Payer EUR 2499.00", "2499"),
                               ("Payer 1.234,56 €", "1234.56")] {
            let b = HumanWaitLeaseTests.button(1, shown)
            #expect(GuardRules.paymentAmount(Shop([b]).scene(), button: b) == Decimal(string: value), "\(shown)")
        }
        let total = HumanWaitLeaseTests.button(1, "Payer")
        #expect(GuardRules.paymentAmount(Shop([total, Self.text(5, "Total 1234,56 €")]).scene(), button: total) == Decimal(string: "1234.56"))
        #expect(GuardRules.paymentAmount(Shop([total, Self.text(5, "Prix 499 €"), Self.text(6, "ou payer en 4 x 124,75 €")]).scene(), button: total) == Decimal(499))
        #expect(GuardRules.paymentAmount(Shop([total, Self.text(5, "Total $49.00"), Self.text(6, "5 € de frais")]).scene(), button: total) == nil)
        // contrôle de sécurité du 11/12 : une ligne « total » ne cache jamais un montant plus grand ; un montant illisible : rien
        #expect(GuardRules.paymentAmount(Shop([total, Self.text(5, "Total 20,00 €"), Self.text(6, "Abonnement annuel 480,00 €")]).scene(), button: total) == Decimal(480))
        #expect(GuardRules.paymentAmount(Shop([total, Self.text(5, "Total 1,234.56 €"), Self.text(6, "Livraison 4,99 €")]).scene(), button: total) == nil)
        #expect(GuardRules.paymentAmount(Shop([total, Self.text(5, "Total 1,234.56 € ou 9,99 €")]).scene(), button: total) == nil)   // même ligne
        // contrôle de sécurité du 11/12 : un bouton qui affiche moins ne fait jamais oublier un total plus haut
        let cheap = HumanWaitLeaseTests.button(1, "Payer 9,99 €")
        #expect(GuardRules.paymentAmount(Shop([cheap, Self.text(5, "Total : 89,00 €")]).scene(), button: cheap) == Decimal(89))
    }

    @Test("testD41 trousseau : jamais réglé = 50 € et « oui » seul ; illisible = aucun paiement et empreinte ; hors liste = refusé")
    func store() {
        let s = HeavySettingsStore(service: "io.github.af2l.voiceaction.essai-trousseau-\(UUID().uuidString)")
        defer { s.erase() }
        #expect(s.read() == HeavySettingsStore.fresh)
        #expect(!s.save(.init(ceiling: 4999, strong: false)))   // pas une valeur de l'écran de réglage
        #expect(s.save(.init(ceiling: 200, strong: true)) && s.read() == .init(ceiling: 200, strong: true))
    }

    @Test("testD41 le montant change pendant l'attente du « oui » : rien n'est payé")
    func amountChanges() async {
        await withCeiling(100) {
            let shop = Shop([HumanWaitLeaseTests.button(1, "Payer"), Self.text(5, "Total 20,00 €")])
            let gate = VoiceGate([.pay])
            gate.whileListening = { shop.controls = [HumanWaitLeaseTests.button(1, "Payer"), Self.text(5, "Total 95,00 €")] }
            #expect(await run(shop, gate, .click("Payer")) != nil && shop.pressed.isEmpty)
        }
    }

    @Test("testD41 « Supprimer » dans la fenêtre d'un compte : refusé ; une carte tapée par un brouillon : refusée")
    func accountWindowAndDraftCard() async {
        let shop = Shop([HumanWaitLeaseTests.button(1, "Supprimer")])
        let gate = VoiceGate([.delete])
        let titled = ApplicationMission(sceneProvider: { _ in
            let s = shop.scene()
            return DesktopScene(revision: s.revision, bundleID: s.bundleID, windowTitle: "Supprimer mon compte", controls: s.controls,
                                windowFrame: s.windowFrame, windowIdentity: s.windowIdentity, documentIdentity: "", focusedControlID: nil)
        }, controlActivator: { item, _ in shop.pressed.append(item.label) }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
        titled.protectedGate = gate; titled.assistantDriven = true
        do { _ = try await titled.run(.init(app: .chatGPT, operation: .click("Supprimer")), progress: { _ in }); Issue.record("compte supprimé") } catch {}
        #expect(shop.pressed.isEmpty && gate.questions.isEmpty)
        let area = DesktopControl(id: 3, role: "AXTextArea", label: "Message", value: "", actions: [], editable: true, enabled: true,
                                  frame: CGRect(x: 100, y: 200, width: 300, height: 60))
        var typed: [String] = []
        let draft = ApplicationMission(sceneProvider: { _ in Shop([area]).scene() }, controlActivator: { _, _ in }, fieldFocuser: { _, _ in },
                                       textWriter: { text, _, _ in typed.append(text) })
        draft.protectedGate = gate; draft.assistantDriven = true
        _ = try? await draft.run(.init(app: .chatGPT, operation: .draft("ma carte 4970 1012 3456 7890")), progress: { _ in })
        #expect(typed.isEmpty)
    }

    @Test("testD41 un bouton qui mêle payer et envoyer : refusé, sans question")
    func mixed() async {
        await withCeiling(500) {
            let shop = Shop([HumanWaitLeaseTests.button(1, "Payer et envoyer"), Self.text(5, "Total 9,00 €")])
            let gate = VoiceGate([.pay, .send])
            #expect(await run(shop, gate, .click("Payer et envoyer")) != nil && shop.pressed.isEmpty && gate.questions.isEmpty)
        }
    }

    @Test("testD41 payer : sous le plafond, le montant dit puis le « oui » ; au-dessus, sans montant ou interrupteur éteint : refusé sans question")
    func pay() async {
        await withCeiling(50) {
            let shop = Shop([HumanWaitLeaseTests.button(1, "Payer"), Self.text(5, "Total 24,99 €")])
            let gate = VoiceGate([.pay])
            #expect(await run(shop, gate, .click("Payer")) == nil)
            #expect(shop.pressed == ["Payer"] && gate.questions.count == 1)
            #expect(gate.questions.first?.contains("24,99") == true && gate.questions.first?.contains("PAYER") == true)
            for (shop2, gate2, why) in [(Shop([HumanWaitLeaseTests.button(1, "Payer"), Self.text(5, "Total 89,00 €")]), VoiceGate([.pay]), "au-dessus du plafond"),
                                        (Shop([HumanWaitLeaseTests.button(1, "Payer")]), VoiceGate([.pay]), "sans montant"),
                                        (Shop([HumanWaitLeaseTests.button(1, "Payer"), Self.text(5, "Total 9,99 €")]), VoiceGate([]), "interrupteur éteint")] {
                #expect(await run(shop2, gate2, .click("Payer")) != nil, "\(why)")
                #expect(shop2.pressed.isEmpty && gate2.questions.isEmpty, "\(why)")
            }
        }
        await withCeiling(0) {
            let shop = Shop([HumanWaitLeaseTests.button(1, "Payer"), Self.text(5, "Total 2,00 €")])
            let gate = VoiceGate([.pay])
            #expect(await run(shop, gate, .click("Payer")) != nil && shop.pressed.isEmpty && gate.questions.isEmpty)
        }
    }

    @Test("testD41 donner un accès et supprimer pour de bon : dits en entier, puis le « oui » ; un compte : jamais")
    func accessAndDelete() async {
        let shop = Shop([HumanWaitLeaseTests.button(1, "Autoriser")])
        let gate = VoiceGate([.access])
        #expect(await run(shop, gate, .click("Autoriser")) == nil && shop.pressed == ["Autoriser"])
        #expect(gate.questions.first?.contains("donner un accès") == true)
        let bin = Shop([HumanWaitLeaseTests.button(1, "Supprimer définitivement")])
        let g2 = VoiceGate([.delete])
        #expect(await run(bin, g2, .click("Supprimer définitivement")) == nil && bin.pressed == ["Supprimer définitivement"])
        #expect(g2.questions.first?.contains("POUR DE BON") == true)
        let account = Shop([HumanWaitLeaseTests.button(1, "Supprimer mon compte")])
        let g3 = VoiceGate(Set(ProtectedFamily.allCases))
        #expect(await run(account, g3, .click("Supprimer mon compte")) != nil && account.pressed.isEmpty && g3.questions.isEmpty)
        let no = Shop([HumanWaitLeaseTests.button(1, "Autoriser")])
        let g4 = VoiceGate([.access]); g4.answer = false
        #expect(await run(no, g4, .click("Autoriser")) != nil && no.pressed.isEmpty)
    }

    @Test("testD41 accord renforcé : l'empreinte en plus du « oui » pour payer ; éteint, le « oui » suffit")
    func strong() async {
        await withCeiling(50, strong: true) {
            let shop = Shop([HumanWaitLeaseTests.button(1, "Payer"), Self.text(5, "Total 10,00 €")])
            let gate = VoiceGate([.pay])
            #expect(await run(shop, gate, .click("Payer")) == nil && gate.fingerprints == 1 && shop.pressed == ["Payer"])
        }
        await withCeiling(50, strong: false) {
            let shop2 = Shop([HumanWaitLeaseTests.button(1, "Payer"), Self.text(5, "Total 10,00 €")])
            let gate2 = VoiceGate([.pay])
            #expect(await run(shop2, gate2, .click("Payer")) == nil && gate2.fingerprints == 0)
        }
    }

    @Test("testD41 Ana ne tape jamais une carte, un code ni un mot de passe")
    func neverTypesCards() async {
        let field = DesktopControl(id: 3, role: "AXTextField", label: "Numéro de carte", value: "", actions: [], editable: true, enabled: true,
                                   frame: CGRect(x: 100, y: 200, width: 300, height: 30))
        let other = DesktopControl(id: 4, role: "AXTextField", label: "Commentaire", value: "", actions: [], editable: true, enabled: true,
                                   frame: CGRect(x: 100, y: 260, width: 300, height: 30))
        let shop = Shop([field, other])
        var typed: [String] = []
        let m = ApplicationMission(sceneProvider: { _ in shop.scene() }, controlActivator: { _, _ in }, fieldFocuser: { _, _ in },
                                   textWriter: { text, _, _ in typed.append(text) })
        m.protectedGate = VoiceGate(Set(ProtectedFamily.allCases)); m.assistantDriven = true
        for (label, text) in [("Numéro de carte", "4970 1012 3456 7890"), ("Commentaire", "4970101234567890")] {
            do { _ = try await m.run(.init(app: .chatGPT, operation: .fill(label: label, text: text)), progress: { _ in }); Issue.record("écrit : \(label)") }
            catch { #expect(error.localizedDescription.contains("c'est à toi de le taper"), "\(label) : \(error.localizedDescription)") }
        }
        #expect(typed.isEmpty)   // rien n'a été tapé
    }
}

/// Une garde neutre, remplacée aussitôt dans les tests D41.
@MainActor enum WaitingGateAdapter { static let dummy = HumanWaitLeaseTests.WaitingGate() }

/// D41 (11/12/2026) : joindre un document à un message ; tous les dossiers personnels sauf le système ; jamais un secret.
@MainActor @Suite("AttachmentFinder : joindre un document", .serialized)
struct AttachmentFinderTests {
    /// Un faux dossier personnel ; la recherche Spotlight est remplacée par un parcours du dossier.
    static func home() throws -> URL {
        let h = FileManager.default.temporaryDirectory.appending(path: "maison-\(UUID().uuidString)")
        for (dir, name) in [("Documents", "devis-mars.pdf"), ("Documents", "devis-avril.pdf"), ("Library", "devis-mars.pdf"),
                            ("Documents", "mots-de-passe.txt"), ("Desktop", "photo plage.jpg"), ("Documents", "cle.pem"),
                            (".cache", "devis-mars.pdf"), ("Downloads", "facture.pdf"), ("Documents", "id_rsa"), ("Documents", "notes-serveur.txt")] {
            let d = h.appending(path: dir)
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            try Data((name == "notes-serveur.txt" ? "-----BEGIN OPENSSH PRIVATE KEY-----\nabc" : "essai").utf8).write(to: d.appending(path: name))
        }
        return h
    }
    static func finder(_ home: URL) -> AttachmentFinder {
        var f = AttachmentFinder()
        f.home = home
        f.spotlight = { text, root in
            let all = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
            return all.filter { $0.lastPathComponent.lowercased().contains(text.lowercased()) }
        }
        return f
    }

    @Test("AttachmentFinder : le bon fichier ; ni Bibliothèque, ni dossier caché, ni secret ; plusieurs = nommés")
    func find() throws {
        let h = try Self.home(); defer { try? FileManager.default.removeItem(at: h) }
        let f = Self.finder(h)
        func one(_ o: AttachmentFinder.Outcome) -> String? { if case .one(let u) = o { return u.pathComponents.suffix(2).joined(separator: "/") }; return nil }
        #expect(one(f.find("le devis de mars")) == "Documents/devis-mars.pdf")
        if case .several(let urls) = f.find("devis") { #expect(urls.count == 2 && urls.allSatisfy { $0.path.contains("/Documents/") }) }
        else { Issue.record("deux devis : il fallait les nommer") }
        #expect(f.find("mots de passe") == .none && f.find("cle") == .none)
        #expect(f.find("id rsa") == .none && f.find("notes serveur") == .none)   // une clé : par son nom découpé, ou par son contenu
        #expect(one(f.find("la photo plage")) == "Desktop/photo plage.jpg")
        #expect(one(f.find("facture")) == "Downloads/facture.pdf")
        // chacune des deux barrières, seule : la liste des dossiers fouillés, et le refus fichier par fichier
        #expect(!f.roots().contains { $0.lastPathComponent == "Library" || $0.lastPathComponent.hasPrefix(".") })
        #expect(!f.allowed(h.appending(path: "Library/devis-mars.pdf")) && !f.allowed(h.appending(path: ".cache/devis-mars.pdf")))
        #expect(f.allowed(h.appending(path: "Documents/devis-mars.pdf")))
    }

    @Test("AttachCommand : « joins … », « joindre le fichier … au message » ; jamais un ajout au panier")
    func phrases() {
        func op(_ s: String) -> ApplicationOperation? { ApplicationCommandParser.parse(s, current: nil)?.operation }
        #expect(op("Dans WhatsApp, joins le devis de mars") == .attach("devis de mars"))
        #expect(op("Dans Chrome, joindre le fichier facture.pdf au message") == .attach("facture.pdf"))
        #expect(op("Dans WhatsApp, ajoute la photo plage") == .attach("plage"))
        #expect(op("Dans Chrome, ajoute la gourde au panier") == .click("Ajouter au panier"))
        #expect(AttachCommand.parse("joins l'appel") == nil && AttachCommand.parse("joindre le groupe") == nil)   // rejoindre, pas joindre
        #expect(AttachCommand.parse("joins le fichier compte rendu de la réunion") == "compte rendu de la réunion")
    }

    @Test("AttachmentFinder au geste : collé dans le champ du message, prouvé par son nom à l'écran, retenu pour la relecture de l'envoi")
    func attach() async throws {
        let h = try Self.home(); defer { try? FileManager.default.removeItem(at: h) }
        var controls = [DesktopControl(id: 3, role: "AXTextArea", label: "Écrire un message", value: "", actions: [], editable: true, enabled: true,
                                       frame: CGRect(x: 100, y: 700, width: 500, height: 40))]
        var pasted: [String] = []
        func scene() -> DesktopScene {
            DesktopScene(revision: UUID(), bundleID: SupportedApplication.whatsapp.bundleID, windowTitle: "WhatsApp", controls: controls,
                         windowFrame: CGRect(x: 0, y: 0, width: 900, height: 800), windowIdentity: "w", documentIdentity: "", focusedControlID: nil)
        }
        let m = ApplicationMission(sceneProvider: { _ in scene() }, controlActivator: { _, _ in }, fieldFocuser: { _, _ in }, textWriter: { _, _, _ in })
        m.attachmentFinder = Self.finder(h)
        #expect(!AttachmentFinder.messagingPlace(app: .chrome, host: "www.boutique-piege.fr") && AttachmentFinder.messagingPlace(app: .chrome, host: "mail.google.com"))
        m.fileAttacher = { url, field, _ in
            pasted.append("\(url.lastPathComponent)→\(field.label)")
            controls.append(DesktopControl(id: 9, role: "AXStaticText", label: url.lastPathComponent, value: "", actions: [], editable: false, enabled: true,
                                           frame: CGRect(x: 100, y: 600, width: 200, height: 20)))
        }
        do { _ = try await m.run(.init(app: .whatsapp, operation: .attach("devis de mars")), progress: { _ in }) }
        catch { Issue.record("non joint : \(error.localizedDescription)") }
        #expect(pasted == ["devis-mars.pdf→Écrire un message"] && m.attachedFiles == ["devis-mars.pdf"])
        // plusieurs candidats : rien n'est collé, les noms sont dits
        do { _ = try await m.run(.init(app: .whatsapp, operation: .attach("devis")), progress: { _ in }); Issue.record("joint sans choisir") }
        catch { #expect(error.localizedDescription.contains("devis-avril.pdf") && error.localizedDescription.contains("devis-mars.pdf")) }
        #expect(pasted.count == 1)
        // demandé par Ana : le fichier et le lieu dits, puis le « oui » ; sans « oui », rien n'est collé
        let gate = D41Tests.VoiceGate([]); gate.answer = false
        m.protectedGate = gate; m.assistantDriven = true
        _ = try? await m.run(.init(app: .whatsapp, operation: .attach("facture")), progress: { _ in })
        #expect(gate.questions.first?.contains("facture.pdf") == true && pasted.count == 1)
    }
}

/// Captures des rubriques (11/12/2026, première passe sur les réglages) : dessinées HORS ÉCRAN, sans fenêtre montrée.
/// Sautées sans TEST_RUNNER_CAPTURE_REGLAGES (le dossier où écrire les images).
@MainActor @Suite("Captures des réglages")
struct SettingsCapture {
    @Test("Captures de chaque rubrique (si CAPTURE_REGLAGES)", .enabled(if: ProcessInfo.processInfo.environment["CAPTURE_REGLAGES"] != nil))
    func capture() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CAPTURE_REGLAGES"]!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let engine = ActionEngineStore(feedback: VoiceFeedbackService(output: { _ in }))
        let controller = SettingsWindowController(engine: engine, contacts: temporaryContacts())
        // une vraie fenêtre, jamais montrée (hors écran), au thème sombre du Mac d'Alex
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1060, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentViewController = controller
        func all<T: NSView>(_ type: T.Type, _ root: NSView) -> [T] { root.subviews.flatMap { sub in (sub as? T).map { [$0] + all(type, sub) } ?? all(type, sub) } }
        for (i, section) in SettingsSection.allCases.enumerated() {
            controller.show(section)
            window.setContentSize(NSSize(width: 1060, height: 800))
            controller.view.layoutSubtreeIfNeeded()
            // la page entière de la rubrique : sa colonne qui défile, dessinée sur toute sa hauteur
            guard let scroll = all(NSScrollView.self, controller.view).max(by: { $0.frame.width < $1.frame.width }), let page = scroll.documentView else { continue }
            let height = max(page.fittingSize.height, page.frame.height)
            page.setFrameSize(NSSize(width: scroll.contentSize.width, height: height))
            page.layoutSubtreeIfNeeded()
            // toute la fenêtre à la hauteur de la page, puis ses calques dessinés (cartes, textes, fonds)
            window.setContentSize(NSSize(width: 1060, height: min(4000, height + 160)))
            controller.view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            var png: Data?
            NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
                let root = window.contentView!
                root.wantsLayer = true
                root.display()
                let scale: CGFloat = 2
                let size = root.bounds.size
                guard let layer = root.layer, let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
                ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
                ctx.scaleBy(x: scale, y: scale)
                if root.isFlipped { ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1) }
                layer.render(in: ctx)
                if let image = ctx.makeImage() { png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) }
            }
            let name = String(format: "%02d-%@.png", i + 1, section.title.replacingOccurrences(of: " ", with: "-"))
            try png?.write(to: folder.appending(path: name))
        }
        window.contentViewController = nil
    }
}

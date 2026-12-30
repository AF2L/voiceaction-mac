import Foundation
import Testing
@testable import VoiceAction

/// Commande FR sur écran EN, commande EN sur écran FR.
@Suite("Multilingue : commandes et écrans FR ↔ EN")
struct MultilingualTests {
    private func plan(_ spoken: String, _ current: SupportedApplication? = .chrome) -> [ApplicationCommand]? {
        ApplicationCommandParser.plan(EnglishCommand.toFrench(spoken), current: current)
    }
    private func one(_ spoken: String, _ current: SupportedApplication? = .chrome) -> ApplicationOperation? {
        let p = plan(spoken, current)
        return p?.count == 1 ? p?.first?.operation : nil
    }

    @Test("Les commandes anglaises donnent les mêmes gestes que les françaises")
    func englishCommands() {
        #expect(one("Click on Drafts") == .click("Drafts"))
        #expect(one("click Brouillons") == .click("Brouillons"))
        #expect(one("Please tap on Settings") == .click("Settings"))
        #expect(one("Go to Drafts") == .click("Drafts"))
        #expect(one("click on New Tab") == .click("New Tab"))
        #expect(one("Search for accessibility macOS") == .search("accessibility macOS"))
        #expect(one("Scroll down") == .scrollDown)
        #expect(one("Go back") == .back)
        #expect(one("Open a new tab") == .newTab)
        #expect(one("Close the app") == .close)
        #expect(one("Fill Name with Alex") == .fill(label: "Name", text: "Alex"))
        #expect(one("Check Remember me") == .setChecked(label: "Remember me", checked: true))
        #expect(one("Uncheck Remember me") == .setChecked(label: "Remember me", checked: false))
        #expect(one("Choose France in Country") == .choose(option: "France", field: "Country"))
        #expect(one("Open the third email") == .openMail(3))
        #expect(one("Open email number 2") == .openMail(2))
        #expect(one("Type Hello, see you tomorrow") == .draft("Hello, see you tomorrow"))
        #expect(one("click the small button at the top right") == .click("le petit bouton en haut a droite"))
        #expect(one("click the second link") == .click("le deuxieme lien"))
    }

    @Test("Applications, sites et enchaînements dits en anglais")
    func englishChains() {
        #expect(plan("Open Chrome on example.com", nil) == [.init(app: .chrome, operation: .navigate(URL(string: "https://example.com")!))])
        #expect(plan("Open Firefox, then search accessibility macOS", nil) == [.init(app: .firefox, operation: .open), .init(app: .firefox, operation: .search("accessibility macOS"))])
        #expect(plan("In WhatsApp, search Basile", nil) == [.init(app: .whatsapp, operation: .search("Basile"))])
        #expect(plan("Search Basile in WhatsApp", nil) == [.init(app: .whatsapp, operation: .search("Basile"))])
        #expect(plan("Open Gmail and click on Drafts", nil) == [.init(app: .chrome, operation: .navigate(URL(string: "https://mail.google.com")!)), .init(app: .chrome, operation: .click("Drafts"))])
        #expect(plan("Scroll down and then click on Drafts") == [.init(app: .chrome, operation: .scrollDown), .init(app: .chrome, operation: .click("Drafts"))])
    }

    @Test("Le texte dicté et les consignes françaises ne sont jamais traduits")
    func untouched() {
        for french in ["Ouvre Chrome puis clique sur Brouillons", "Dans WhatsApp, recherche Basile", "écris Merci, je confirme", "Clique sur Discussions"] {
            #expect(EnglishCommand.toFrench(french) == french)
        }
        // après « write », tout est dicté, comme après « écris »
        #expect(one("Write hello and then scroll down") == .draft("hello and then scroll down"))
        #expect(one("Write click on Send then open Gmail") == .draft("click on Send then open Gmail"))
        #expect(one("Type \"open Chrome then click Send\"") == .draft("open Chrome then click Send"))
    }

    @Test("Envoyer, supprimer, payer : refusés aussi en anglais")
    func protectedInEnglish() {
        for spoken in ["Send the email", "Delete this message", "Pay now", "Buy it", "Don't click on Drafts"] {
            guard case .unsupported? = one(spoken) else { Issue.record("non refusé : \(spoken)"); continue }
        }
        #expect(ApplicationTargetResolver.protected("Send"))
        #expect(ApplicationTargetResolver.protected("Envoyer"))
        #expect(ApplicationTargetResolver.protected("Démarrer l’appel vocal avec Adrien"))
        #expect(ApplicationTargetResolver.protected("Start video call"))
        #expect(!ApplicationTargetResolver.protected("Appels, 374"))
        #expect(!ApplicationTargetResolver.protected("Calls"))
        #expect(ApplicationTargetResolver.protected("Terminer le sprint"))
        #expect(ApplicationTargetResolver.protected("Complete sprint"))
        #expect(!ApplicationTargetResolver.protected("Informations sur le sprint"))
        func ctl(_ role: String, _ label: String) -> DesktopControl { DesktopControl(id: 1, role: role, label: label, value: "", actions: ["AXPress"], editable: false, enabled: true) }
        #expect(ApplicationTargetResolver.protectedControl(ctl("AXButton", "Corbeille")))          // Yukkai Settings : supprime
        #expect(ApplicationTargetResolver.protectedControl(ctl("AXButton", "Move to trash")))
        #expect(!ApplicationTargetResolver.protectedControl(ctl("AXLink", "Éléments placés dans la corbeille")))  // Drive : une page
        #expect(!ApplicationTargetResolver.protectedControl(ctl("AXLink", "Corbeille")))
    }

    // 28/11 : sur une fausse page, « Clique sur Partager » avait pressé le bouton (essai de Lia, projet echo vocal).
    @Test("Partager : refusé comme un envoi, en français et en anglais")
    @MainActor func shareIsProtected() {
        for spoken in ["Partage ce document avec Marie", "Partager le dossier", "Share this file"] {
            guard case .unsupported? = one(spoken) else { Issue.record("non refusé : \(spoken)"); continue }
        }
        // « Clique sur Partager » reste un clic : c'est le nom du bouton qui le fait refuser.
        #expect(ApplicationTargetResolver.protected("Partager"))
        #expect(ApplicationTargetResolver.protected("Share"))
        #expect(ApplicationTargetResolver.protected("Partager avec des personnes"))
        #expect(throws: ApplicationActionError.self) { try ApplicationSequence(commands: [.init(app: .chrome, operation: .click("Partager"))]) }
        // Une page, pas un geste : Drive « Partagés avec moi » / « Shared with me » reste ouvrable.
        #expect(!ApplicationTargetResolver.protected("Partagés avec moi"))
        #expect(!ApplicationTargetResolver.protected("Shared with me"))
    }

    @Test("Stop, reprise, validation et micro, en français comme en anglais")
    func controlWords() {
        #expect(VoiceControlCommand.parse("Stop") == .stop)
        #expect(VoiceControlCommand.parse("Please cancel") == .stop)
        #expect(VoiceControlCommand.parse("Resume") == .resume)
        #expect(VoiceControlCommand.parse("Keep going") == .resume)
        #expect(VoiceControlCommand.parse("I confirm") == .validate)
        #expect(VoiceControlCommand.parse("Yes, I approve") == .validate)
        #expect(VoiceControlCommand.parse("Mute the mic") == .mute)
        #expect(VoiceControlCommand.parse("Stop listening") == .mute)
        #expect(VoiceControlCommand.parse("Reprends") == .resume)
        #expect(InstructionFilter.isQuestion("What can you open"))
    }

    @Test("Cas du micro du 17/10 : Google Drive, app sans verbe, roue dentée, sigle épelé, refus")
    func micSession17() throws {
        let drive = URL(string: "https://drive.google.com")!
        #expect(ApplicationCommandParser.plan("Ouvre Chrome sur Google Drive", current: nil) == [.init(app: .chrome, operation: .navigate(drive))])
        #expect(ApplicationCommandParser.plan("Chrome, sur Drive", current: nil) == [.init(app: .chrome, operation: .navigate(drive))])
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        func control(_ id: Int, _ role: String, _ label: String, x: CGFloat) -> DesktopControl {
            var c = DesktopControl(id: id, role: role, label: label, value: "", actions: ["AXPress"], editable: false, enabled: true)
            c.frame = CGRect(x: x, y: 20, width: 40, height: 30); return c
        }
        let scene = DesktopScene(revision: UUID(), bundleID: "test", windowTitle: "Drive", controls: [
            control(1, "AXPopUpButton", "Paramètres", x: 900), control(2, "AXButton", "Compte Google Alex", x: 950),
            control(3, "AXButton", "AF2L", x: 100), control(4, "AXPopUpButton", "Type", x: 300)], windowFrame: frame)
        #expect(try ApplicationTargetResolver.clickCandidates("la roue dentée en haut à droite", scene: scene).map(\.label) == ["Paramètres"])
        #expect(try ApplicationTargetResolver.clickCandidates("l'engrenage", scene: scene).map(\.label) == ["Paramètres"])
        #expect(try ApplicationTargetResolver.named("le dossier A.F2 L", scene: scene).label == "AF2L")
        #expect(try ApplicationTargetResolver.named("type", scene: scene).label == "Type")
        let storage = DesktopScene(revision: UUID(), bundleID: "test", windowTitle: "Drive", controls: [
            control(5, "AXLink", "Augmenter l'espace de stockage", x: 100), control(6, "AXLink", "Espace de stockage", x: 200)], windowFrame: frame)
        #expect(try ApplicationTargetResolver.named("Stockage", scene: storage).label == "Espace de stockage")
        // le lien du menu latéral sans parenté de page, mais dans son cadre, reste candidat
        var page = DesktopControl(id: 9, role: "AXWebArea", label: "Drive", value: "", actions: [], editable: false, enabled: true, url: "https://drive.google.com/drive/my-drive")
        page.frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        var side = control(6, "AXLink", "Espace de stockage", x: 200); side.parentPath = nil
        var upsell = control(5, "AXLink", "Augmenter l'espace de stockage", x: 100); upsell.parentPath = [9]
        let real = DesktopScene(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "Drive", controls: [page, upsell, side], windowFrame: frame)
        #expect(try ApplicationTargetResolver.named("Stockage", scene: real).label == "Espace de stockage")
        #expect(ApplicationMemoryFeedback.parse("Non pas validé") == false)
        #expect(ApplicationMemoryFeedback.parse("C'est faux") == false)
    }
    @Test("Ouvrir un dossier ou un fichier Drive par son nom, en français ou en anglais")
    func openListItems() throws {
        #expect(one("Ouvre le dossier AF2L") == .openItem("AF2L"))
        #expect(one("Clique sur le dossier Photos famille") == .openItem("Photos famille"))
        #expect(one("Double-clique sur Plan jeu") == .openItem("Plan jeu"))
        #expect(one("Open the folder AF2L") == .openItem("AF2L"))
        #expect(one("Double click on Plan jeu") == .openItem("Plan jeu"))
        #expect(one("Ouvre le ticket ABC-123") == .click("ABC-123"))
        #expect(one("Open the issue ABC-123") == .click("ABC-123"))
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        func item(_ id: Int, _ role: String, _ label: String) -> DesktopControl {
            var c = DesktopControl(id: id, role: role, label: label, value: "", actions: ["AXScrollToVisible"], editable: false, enabled: true)
            c.frame = CGRect(x: 200, y: 100 + CGFloat(id) * 40, width: 600, height: 36); return c
        }
        let drive = DesktopScene(revision: UUID(), bundleID: "test", windowTitle: "Drive", controls: [
            item(1, "AXRow", "AF2L Dossier partagé Situé dans Partagés avec moi"), item(2, "AXCell", "AF2L Dossier partagé Situé dans Partagés avec moi"),
            item(3, "AXCell", "Plan jeu.docx Microsoft Word Situé dans Partagés avec moi"), item(4, "AXRow", "Accueil"),
            item(5, "AXCell", "AF2L-archive Dossier")], windowFrame: frame)
        #expect(ApplicationTargetResolver.itemCandidates("AF2L", scene: drive).map(\.id) == [2])          // la cellule, pas sa ligne ni « AF2L-archive »
        #expect(ApplicationTargetResolver.itemCandidates("le dossier A.F2 L", scene: drive).map(\.id) == [2])
        #expect(ApplicationTargetResolver.itemCandidates("Plan jeu.docx", scene: drive).map(\.id) == [3])
        #expect(ApplicationTargetResolver.itemCandidates("Inexistant", scene: drive).isEmpty)
    }
    @Test("Lia, 28/11 : ordres à la première personne ou adressés (« on recherche », « je cherche », « tu peux »)")
    func firstPersonOrders() {
        func p(_ text: String, _ current: SupportedApplication? = nil) -> [ApplicationCommand]? { ApplicationCommandParser.plan(text, current: current) }
        #expect(p("Dans Firefox, on recherche les horaires du loup") == [.init(app: .firefox, operation: .search("les horaires du loup"))])
        #expect(p("Dans Firefox, je cherche une recette de pâte taille") == [.init(app: .firefox, operation: .search("une recette de pâte taille"))])
        #expect(p("Dans WhatsApp, je veux chercher Grégoire") == [.init(app: .whatsapp, operation: .search("Grégoire"))])
        #expect(p("Dans WhatsApp, j'aimerais chercher Grégoire") == [.init(app: .whatsapp, operation: .search("Grégoire"))])
        #expect(p("Tu peux chercher Grégoire dans WhatsApp") == [.init(app: .whatsapp, operation: .search("Grégoire"))])
        #expect(p("Peux-tu cliquer sur Brouillons", .chrome) == [.init(app: .chrome, operation: .click("Brouillons"))])
        #expect(p("Je clique sur Brouillons", .chrome) == [.init(app: .chrome, operation: .click("Brouillons"))])
        #expect(p("On va sur example.com", .chrome) == [.init(app: .chrome, operation: .navigate(URL(string: "https://example.com")!))])
        #expect(p("Je vais sur example.com", .chrome) == [.init(app: .chrome, operation: .navigate(URL(string: "https://example.com")!))])
        #expect(p("J'ouvre WhatsApp") == [.init(app: .whatsapp, operation: .open)])
        #expect(p("Nous cherchons Grégoire", .whatsapp) == [.init(app: .whatsapp, operation: .search("Grégoire"))])
        // la dictée reste mot pour mot
        #expect(p("Écris on se voit demain", .whatsapp) == [.init(app: .whatsapp, operation: .draft("on se voit demain"))])
        // négations et gestes protégés : jamais exécutés, même à la première personne
        for text in ["On ne cherche pas Grégoire", "Je veux envoyer le message", "On envoie le message", "Tu peux supprimer ce mail", "On partage le document", "J'appelle Grégoire"] {
            guard case .unsupported? = p(text, .whatsapp)?.first?.operation else { Issue.record("exécuté : \(text)"); continue }
        }
    }

    @Test("Lia, 28/11 : adresses dites à voix haute, site sans extension = recherche")
    func spokenAddresses() {
        #expect(ApplicationCommandParser.url("exemple. Con")?.host == "exemple.com")
        #expect(ApplicationCommandParser.url("example point com")?.host == "example.com")
        #expect(ApplicationCommandParser.url("google point fr")?.host == "google.fr")
        #expect(ApplicationCommandParser.url("example dot org")?.host == "example.org")
        #expect(ApplicationCommandParser.url("le point commun") == nil)
        // redirection vers www. du même site admise (iana.org → www.iana.org), jamais vers un autre site
        func page(_ url: String) -> DesktopScene {
            .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "t", controls: [
                DesktopControl(id: 1, role: "AXWebArea", label: "t", value: "", actions: [], editable: false, enabled: true, url: url)])
        }
        #expect(ApplicationTargetResolver.navigationProof(page("https://www.iana.org/"), url: URL(string: "https://iana.org")!))
        #expect(!ApplicationTargetResolver.navigationProof(page("https://www.evil-iana.org/"), url: URL(string: "https://iana.org")!))
        #expect(!ApplicationTargetResolver.navigationProof(page("https://iana.org.evil.com/"), url: URL(string: "https://iana.org")!))
        #expect(ApplicationCommandParser.plan("Ouvre le site exemple. Con", current: nil) == [.init(app: .chrome, operation: .navigate(URL(string: "https://exemple.com")!))])
        #expect(ApplicationCommandParser.plan("Ouvre le site leboncoin", current: nil) == [.init(app: .chrome, operation: .search("leboncoin"))])
        #expect(ApplicationCommandParser.plan("Dans Firefox, va sur le site de la mairie", current: nil) == [.init(app: .firefox, operation: .search("la mairie"))])
    }

    @Test("Lia, 28/11 : une recherche dit combien de résultats sont visibles, ou aucun")
    func searchResultsSignal() {
        func c(_ id: Int, _ role: String, _ label: String, input: Bool = false) -> DesktopControl {
            DesktopControl(id: id, role: role, label: label, value: input ? "Grégoire" : "", actions: ["AXPress"], editable: input, enabled: true)
        }
        let found = DesktopScene(revision: UUID(), bundleID: "test", windowTitle: "WhatsApp", controls: [
            c(1, "AXTextField", "Rechercher", input: true), c(2, "AXButton", "Grégoire Lambert"), c(3, "AXButton", "Grégoire Martin"), c(4, "AXButton", "Julie")])
        #expect(ApplicationTargetResolver.searchResults("Grégoire", scene: found) == .init(visible: 2, noneShown: false))
        let none = DesktopScene(revision: UUID(), bundleID: "test", windowTitle: "WhatsApp", controls: [
            c(1, "AXTextField", "Rechercher", input: true), c(2, "AXStaticText", "Aucune discussion, aucun contact ni aucun message trouvé")])
        #expect(ApplicationTargetResolver.searchResults("Zorglub", scene: none) == .init(visible: 0, noneShown: true))
    }

    @Test("Noms d'interface : expressions et mot à mot, dans les deux sens")
    func vocabulary() {
        func same(_ label: String, _ name: String, contains: Bool = false) -> Bool {
            InterfaceVocabulary.matches(ApplicationTargetResolver.normalized(label), name: ApplicationTargetResolver.normalized(name), contains: contains)
        }
        #expect(same("Saved Messages", "messages enregistrés"))
        #expect(same("Messages enregistrés", "saved messages"))
        #expect(same("New Group", "nouveau groupe"))
        #expect(same("Nouveau groupe", "new group"))
        #expect(same("Settings", "paramètres"))
        #expect(same("Paramètres", "settings"))
        #expect(same("Account settings", "paramètres du compte"))
        #expect(same("My Drive", "mon drive"))
        #expect(same("Inbox", "boîte de réception"))
        #expect(same("Boîte de réception", "inbox"))
        #expect(same("Éléments récents", "recent", contains: true))
        #expect(same("Shared with me", "partagés avec moi"))
        #expect(same("Corbeille", "trash"))
        #expect(same("Communautés", "communities"))
        #expect(ApplicationTargetResolver.isMainMenu("menu principal") && ApplicationTargetResolver.isMainMenu("le menu principal") && ApplicationTargetResolver.isMainMenu("Main menu"))
        #expect(!ApplicationTargetResolver.isMainMenu("menu"))
        #expect(ApplicationTargetResolver.isYukkaiAdd("Add") && ApplicationTargetResolver.isYukkaiAdd("Ajouter"))
        #expect(same("Liste", "list view"))
        #expect(same("Type", "le filtre type"))
        #expect(same("Compte Google Alex Essai", "mon compte", contains: true))
        #expect(same("Applications Google", "grille d'applications"))
        #expect(!same("Type", "filtre"))
        #expect(same("Filtrer", "filter"))
        #expect(same("Groupe", "group by"))
        #expect(!same("New Group", "nouveau message"))
        #expect(!same("Newsletter", "nouveau", contains: true))
        #expect(!same("New Group", "nouveau"))
    }

    @Test("Commande française sur écran anglais, et l'inverse")
    func crossLanguageTargets() throws {
        func scene(_ labels: [String]) -> DesktopScene {
            DesktopScene(revision: UUID(), bundleID: "test", windowTitle: "test", controls: labels.enumerated().map {
                DesktopControl(id: $0.offset + 1, role: "AXLink", label: $0.element, value: "", actions: ["AXPress"], editable: false, enabled: true)
            })
        }
        let english = scene(["Inbox", "Drafts", "Sent", "Saved Messages", "New Group"])
        let french = scene(["Boîte de réception", "Brouillons", "Messages envoyés", "Messages enregistrés", "Nouveau groupe"])
        #expect(try ApplicationTargetResolver.named("brouillons", scene: english).label == "Drafts")
        #expect(try ApplicationTargetResolver.named("boîte de réception", scene: english).label == "Inbox")
        #expect(try ApplicationTargetResolver.named("messages enregistrés", scene: english).label == "Saved Messages")
        #expect(try ApplicationTargetResolver.named("nouveau groupe", scene: english).label == "New Group")
        #expect(try ApplicationTargetResolver.named("Drafts", scene: french).label == "Brouillons")
        #expect(try ApplicationTargetResolver.named("Inbox", scene: french).label == "Boîte de réception")
        #expect(try ApplicationTargetResolver.named("Sent", scene: french).label == "Messages envoyés")
        #expect(try ApplicationTargetResolver.named("Saved Messages", scene: french).label == "Messages enregistrés")
        #expect(try ApplicationTargetResolver.named("New Group", scene: french).label == "Nouveau groupe")
        // 17/10, Drive en français : l'onglet Chrome « Starred - Gmail » ne doit pas passer avant la page
        let pageArea = DesktopControl(id: 10, role: "AXWebArea", label: "Drive", value: "", actions: [], editable: false, enabled: true, url: "https://drive.google.com/drive/my-drive")
        let browserTab = DesktopControl(id: 11, role: "AXTab", label: "Starred - alex.exemple@example.com - Gmail", value: "", actions: ["AXPress"], editable: false, enabled: true)
        var followed = DesktopControl(id: 12, role: "AXLink", label: "Éléments suivis", value: "", actions: ["AXPress"], editable: false, enabled: true)
        followed.parentPath = [10]
        let drive = DesktopScene(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "Mon Drive", controls: [pageArea, browserTab, followed])
        #expect(try ApplicationTargetResolver.named("Starred", scene: drive).label == "Éléments suivis")
        // condition d'effet de la passerelle IA
        #expect(AssistantCondition.nameMatches(CompactScene.norm("Messages enregistrés"), CompactScene.norm("Saved Messages")))
    }
}

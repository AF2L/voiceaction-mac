import Foundation
import Testing
@testable import VoiceAction

/// Défauts des bras trouvés par le vrai banc d'Ana le 01/12/2026 (phrase 6/20, boucle 15/20) :
/// accueil redirigé refusé, recherche partie sur Google au lieu du site, défilement en pause humaine,
/// « écris X dans le champ Y » dicté ailleurs.
@Suite("Bras : défauts du banc réel du 01/12")
struct ArmsBenchTests {
    private func page(_ url: String, title: String = "Page", controls: [DesktopControl] = []) -> DesktopScene {
        var web = DesktopControl(id: 99, role: "AXWebArea", label: title, value: "", actions: [], editable: false, enabled: true, frame: CGRect(x: 0, y: 80, width: 1200, height: 800))
        web.url = url
        return .init(revision: UUID(), bundleID: "org.mozilla.firefox", windowTitle: title, controls: [web] + controls, windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900))
    }
    private func ops(_ text: String) -> [ApplicationOperation]? { ApplicationCommandParser.plan(text, current: nil)?.map(\.operation) }

    @Test("Un accueil demandé sans chemin accepte la page d'accueil du même site, si l'adresse a changé depuis l'avant-geste")
    func rootRedirect() {
        let wiki = URL(string: "https://fr.wikipedia.org/")!
        let home = page("https://fr.wikipedia.org/wiki/Wikip%C3%A9dia:Accueil_principal")
        #expect(ApplicationTargetResolver.homeRedirectProof(home, url: wiki, previous: "https://example.com/"))
        #expect(ApplicationTargetResolver.homeRedirectProof(page("https://calendar.google.com/calendar/u/0/r"), url: URL(string: "https://calendar.google.com/")!, previous: nil))
        // une ancienne page du même site, restée là, ne prouve rien
        #expect(!ApplicationTargetResolver.homeRedirectProof(home, url: wiki, previous: "https://fr.wikipedia.org/wiki/Wikip%C3%A9dia:Accueil_principal"))
        // un autre hôte (page de connexion) n'est pas le site demandé
        #expect(!ApplicationTargetResolver.homeRedirectProof(page("https://accounts.google.com/signin"), url: URL(string: "https://calendar.google.com/")!, previous: nil))
        // une adresse précise n'est jamais élargie
        #expect(!ApplicationTargetResolver.homeRedirectProof(page("https://fr.wikipedia.org/wiki/Paris"), url: URL(string: "https://fr.wikipedia.org/wiki/Tour_Eiffel")!, previous: nil))
        #expect(!ApplicationTargetResolver.homeRedirectProof(page("http://fr.wikipedia.org/wiki/Accueil"), url: wiki, previous: nil))
    }

    @Test("Ana, 02/12 : une adresse avec chemin renvoyée ailleurs sur le même site est une arrivée, si la page a changé")
    func sameSiteRedirect() {
        let asked = URL(string: "https://fr.wikipedia.org/w/index.php?search=Louvre")!
        let landed = page("https://fr.wikipedia.org/wiki/Louvre")
        #expect(ApplicationTargetResolver.sameSiteRedirect(landed, url: asked, previous: "https://fr.wikipedia.org/wiki/Paris", previousDocument: nil)?.path == "/wiki/Louvre")
        // l'adresse exacte n'est toujours pas « prouvée » : c'est une redirection, dite comme telle
        #expect(!ApplicationTargetResolver.navigationProof(landed, url: asked))
        // une ancienne page restée là (même adresse, même document) ne prouve rien
        #expect(ApplicationTargetResolver.sameSiteRedirect(landed, url: asked, previous: "https://fr.wikipedia.org/wiki/Louvre", previousDocument: nil) == nil)
        // un autre site (page de connexion, publicité) n'est jamais une arrivée
        #expect(ApplicationTargetResolver.sameSiteRedirect(page("https://accounts.google.com/signin"), url: URL(string: "https://mail.google.com/mail/u/0/#inbox")!, previous: nil, previousDocument: nil) == nil)
        #expect(ApplicationTargetResolver.sameSiteRedirect(page("http://fr.wikipedia.org/wiki/Louvre"), url: asked, previous: nil, previousDocument: nil) == nil)
    }

    @Test("« cherche X sur Wikipédia / YouTube / la carte » vise le champ de recherche de la page")
    func siteSearchSentences() {
        #expect(ops("Dans Firefox, cherche Tour Eiffel sur Wikipédia.") == [.searchPage("Tour Eiffel")])
        #expect(ops("Dans Chrome, recherche jazz sur YouTube.") == [.searchPage("jazz")])
        #expect(ops("Dans Firefox, cherche Annecy sur la carte.") == [.searchPage("Annecy")])
        #expect(ops("Dans Firefox, cherche une boulangerie dans cette page.") == [.searchPage("une boulangerie")])
        // le point final de la phrase ne fait pas partie d'une adresse
        #expect(ops("Dans Firefox, va sur fr.wikipedia.org.") == [.navigate(URL(string: "https://fr.wikipedia.org")!)])
        // sans site nommé : la recherche Web, comme avant
        #expect(ops("Dans Firefox, recherche les horaires du Louvre.") == [.search("les horaires du Louvre")])
        // hors navigateur : la recherche de l'app, comme avant
        #expect(ops("Dans WhatsApp, recherche Grégoire.") == [.search("Grégoire")])
    }

    @Test("Le champ de recherche de la page n'est ni la barre d'adresse ni une zone de message")
    func pageSearchField() {
        func input(_ id: Int, _ role: String, _ label: String, y: Double, inPage: Bool = true) -> DesktopControl {
            .init(id: id, role: role, label: label, value: "", actions: ["AXPress"], editable: true, enabled: true,
                  frame: CGRect(x: 100, y: y, width: 300, height: 24), parentPath: inPage ? [99] : [1])
        }
        let address = input(10, "AXComboBox", "Rechercher avec Google ou saisir une adresse", y: 40, inPage: false)
        let search = input(20, "AXTextField", "Rechercher sur Wikipédia", y: 100)
        let lower = input(30, "AXComboBox", "Search", y: 400)
        let message = input(40, "AXTextArea", "Rechercher un message", y: 200)
        let name = input(50, "AXTextField", "Customer name", y: 150)
        let scene = page("https://fr.wikipedia.org/wiki/Accueil", controls: [address, lower, search, message, name])
        #expect(ApplicationTargetResolver.pageSearchField(scene)?.id == 20)
        #expect(ApplicationTargetResolver.pageSearchField(page("https://example.com/", controls: [address, name, message])) == nil)
        #expect(!ApplicationTargetResolver.isSearchField(message) && !ApplicationTargetResolver.isSearchField(name))
        // YouTube dans Chrome : un seul champ à suggestions, sans nom, en haut de la page
        let unnamed = input(60, "AXComboBox", "", y: 96)
        #expect(ApplicationTargetResolver.pageSearchField(page("https://www.youtube.com/", controls: [address, unnamed]))?.id == 60)
        // deux champs sans nom, ou un champ sans nom au milieu de la page : on ne devine pas
        #expect(ApplicationTargetResolver.pageSearchField(page("https://example.com/", controls: [unnamed, input(61, "AXComboBox", "", y: 110)])) == nil)
        #expect(ApplicationTargetResolver.pageSearchField(page("https://example.com/", controls: [input(62, "AXComboBox", "", y: 500)])) == nil)
    }

    @Test("« écris X dans le champ Y » remplit Y avec X ; deux champs dits en une fois font deux saisies")
    func writeIntoNamedField() {
        #expect(ops("Dans Firefox, écris Alex dans le champ Customer name.") == [.fill(label: "Customer name", text: "Alex")])
        #expect(ops("Dans Firefox, écris Alex dans le champ du nom, sans envoyer.") == [.fill(label: "nom", text: "Alex")])
        #expect(ops("Dans Firefox, écris Alex dans le champ du nom et essai dans les commentaires, sans envoyer.")
                == [.fill(label: "nom", text: "Alex"), .fill(label: "commentaires", text: "essai")])
        // l'ancienne forme et la dictée simple ne changent pas
        #expect(ops("Dans Chrome, écris dans le champ Nom : Alex") == [.fill(label: "le champ Nom", text: "Alex")])
        #expect(ops("Dans Chrome, écris Bonjour à tous.") == [.draft("Bonjour à tous.")])
    }

    @Test("Un défilement se prouve par la hauteur des éléments, que l'empreinte des clics ignore")
    func scrollProof() {
        func link(_ y: Double) -> DesktopControl {
            .init(id: 5, role: "AXLink", label: "Histoire", value: "", actions: ["AXPress", "AXScrollToVisible"], editable: false, enabled: true,
                  frame: CGRect(x: 100, y: y, width: 200, height: 20), parentPath: [99])
        }
        let before = page("https://fr.wikipedia.org/wiki/Tour_Eiffel", controls: [link(700)])
        let after = page("https://fr.wikipedia.org/wiki/Tour_Eiffel", controls: [link(120)])
        #expect(ApplicationTargetResolver.fingerprint(before) == ApplicationTargetResolver.fingerprint(after))
        #expect(ApplicationTargetResolver.scrollFingerprint(before) != ApplicationTargetResolver.scrollFingerprint(after))
        #expect(ApplicationTargetResolver.scrollFingerprint(before) == ApplicationTargetResolver.scrollFingerprint(before))
    }

    @Test("Défiler n'attend plus de validation humaine ; les gestes à effet restent non répétables")
    func scrollIsHarmless() {
        #expect(ApplicationCommand(app: .chrome, operation: .scrollDown).repeatSafe)
        #expect(ApplicationCommand(app: .chrome, operation: .scrollUp).repeatSafe)
        #expect(!ApplicationCommand(app: .chrome, operation: .click("Suivant")).repeatSafe)
        #expect(!ApplicationCommand(app: .chrome, operation: .searchPage("jazz")).repeatSafe)
        #expect(ApplicationCommand(app: .chrome, operation: .searchPage("jazz")).title == "Chrome : rechercher dans la page")
    }
}

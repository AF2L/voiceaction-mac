import Foundation
import AVFoundation
import Testing
@testable import VoiceAction

/// Les sons d'essai ne sont pas publiés : sans eux, le test qui les lit est sauté (et compté comme tel).
nonisolated let trialSoundsInstalled = Bundle.main.url(forResource: "acceptance-absent", withExtension: "aiff") != nil

@Suite("Pilotage des applications : cible et preuve")
struct ApplicationCommandTests {
    @Test("Gmail utilise le même site dans une commande isolée et dans une chaîne")
    func gmailNavigation() throws {
        let expected = URL(string: "https://mail.google.com")!
        for spoken in ["va sur Gmail", "vas sur Gmail", "navigue vers Gmail", "ouvre Gmail"] {
            #expect(ApplicationCommandParser.parse(spoken, current: .chrome) == .init(app: .chrome, operation: .navigate(expected)))
        }
        let plan = try #require(ApplicationCommandParser.plan("Ouvre Chrome puis vas sur Gmail", current: nil))
        #expect(plan == [.init(app: .chrome, operation: .open), .init(app: .chrome, operation: .navigate(expected))])
    }
    @Test("La consigne suivante conserve le navigateur choisi par l'humain")
    func humanStepContext() {
        #expect(ApplicationCommandParser.parse("clique sur Répondre", current: .chrome) == .init(app: .chrome, operation: .click("Répondre")))
        #expect(ApplicationCommandParser.parse("écris Merci, je confirme notre rendez-vous", current: .chrome) == .init(app: .chrome, operation: .draft("Merci, je confirme notre rendez-vous")))
        #expect(ApplicationCommandParser.parse("va sur Gmail", current: .firefox)?.app == .firefox)
    }
    @Test("Un site ou un ordre cité dans la dictée ne provoque aucune navigation")
    func dictatedMailBodyIsLiteral() {
        #expect(ApplicationCommandParser.parse("écris Ouvre Gmail puis envoie le mail", current: .chrome) == .init(app: .chrome, operation: .draft("Ouvre Gmail puis envoie le mail")))
    }
    @Test("Les alias partagés gardent les contrôles contre les secrets et URL arbitraires")
    func sharedSiteAliases() {
        #expect(ApplicationCommandParser.url("Gmail.")?.host == "mail.google.com")
        #expect(ApplicationCommandParser.url("Drive")?.host == "drive.google.com")
        #expect(ApplicationCommandParser.url("https://user:secret@mail.google.com/") == nil)
        #expect(ApplicationCommandParser.url("javascript:alert(1)") == nil)
    }
    @Test("Les noms et commandes des apps restent dans les cent indices vocaux, même avec beaucoup de fichiers")
    func speechVocabulary() {
        let hints = ApplicationSpeechVocabulary.hints(filenames: (0..<200).map { "Document-\($0).txt" })
        #expect(hints.count <= 100)
        #expect(hints.contains("Ouvre WhatsApp"))
        #expect(hints.contains("VoiceAction"))
        #expect(hints.contains("Discussions"))
        #expect(hints.contains("Renseigne"))
        #expect(hints.contains("Bouton numéro deux"))
        #expect(Set(hints.map(ApplicationTargetResolver.normalized)).count == hints.count)
        for app in SupportedApplication.allCases { #expect(hints.contains(app.name)) }
    }
    @MainActor @Test("Tous les audios d'acceptation embarqués contiennent un vrai signal", .enabled(if: trialSoundsInstalled))
    func replayResources() throws {
        let names = ["absent", "micro-off", "nom-planning", "pause-accessibilite", "planning", "reprise", "stop", "validation", "chrome", "firefox", "telegram", "whatsapp", "recherche-app", "yukkai", "yukkai-ajouter", "yukkai-brouillon", "chatgpt", "chatgpt-mode", "long-chain", "long-chain-clear", "form-documents", "native-document", "mail-open", "mail-reply", "mail-correct", "mail-read"]
        for name in names {
            let url = try #require(Bundle(for: AppDelegate.self).url(forResource: "acceptance-" + name, withExtension: "aiff"))
            let file = try AVAudioFile(forReading: url)
            #expect(file.length > 0, "Audio vide : \(name)")
        }
    }
    @Test("Une dictée parlant d'une autre app reste dans le champ de l'app choisie")
    func targetIsNotBody() throws {
        let command = try #require(ApplicationCommandParser.parse("Dans Telegram, écris Je compare Chrome et Firefox.", current: .whatsapp))
        #expect(command.app == .telegram)
        #expect(command.operation == .draft("Je compare Chrome et Firefox."))
        #expect(ApplicationCommandParser.parse("écris Bonjour Chrome", current: .whatsapp)?.app == .whatsapp)
    }
    @Test("Les commandes suivantes héritent de l'application explicitement ouverte")
    func context() {
        #expect(ApplicationCommandParser.parse("cherche VoiceAction dans WhatsApp", current: .telegram) == .init(app: .whatsapp, operation: .search("VoiceAction")))
        #expect(ApplicationCommandParser.parse("recherche VoiceAction", current: .telegram) == .init(app: .telegram, operation: .search("VoiceAction")))
        #expect(ApplicationCommandParser.parse("cherche VoiceAction", current: nil) == nil)
        #expect(ApplicationCommandParser.parse("Dans ChatGPT, passe en mode Chat", current: nil)?.operation == .selectMode("Chat"))
        #expect(ApplicationCommandParser.parse("ouvre Chrome sur example.com", current: nil)?.operation == .navigate(URL(string: "https://example.com")!))
    }
    @Test("Un enchaînement conserve la cible, puis bascule seulement sur l'app demandée")
    func plans() throws {
        let plan = try #require(ApplicationCommandParser.plan("ouvre Chrome puis va sur example.com et ouvre Telegram puis recherche accessibilité", current: nil))
        #expect(plan.map(\.app) == [.chrome, .chrome, .telegram, .telegram])
        #expect(plan.last?.operation == .search("accessibilité"))
        let draft = try #require(ApplicationCommandParser.plan("Dans Telegram, écris Lis ceci puis ouvre Chrome", current: nil))
        #expect(draft.count == 1)
        #expect(draft.first?.operation == .draft("Lis ceci puis ouvre Chrome"))
        let laterDraft = try #require(ApplicationCommandParser.plan("ouvre Telegram puis écris Lis ceci puis ouvre Chrome", current: nil))
        #expect(laterDraft.count == 2)
        #expect(laterDraft.last?.operation == .draft("Lis ceci puis ouvre Chrome"))
        #expect(ApplicationCommandParser.url("YouTube")?.host == "www.youtube.com")
    }
    @Test("Les variantes Yukkai réellement transcrites ne changent pas une cible de fichier")
    func spokenYukkai() {
        #expect(ApplicationCommandParser.parse("Ouvre UK", current: nil) == .init(app: .yukkai, operation: .open))
        #expect(ApplicationCommandParser.parse("Dans UK, clique sur Ajouter", current: nil) == .init(app: .yukkai, operation: .click("Ajouter")))
        #expect(ApplicationCommandParser.parse("Dans Yuk, clique sur Ajouter", current: nil) == .init(app: .yukkai, operation: .click("Ajouter")))
        #expect(ApplicationCommandParser.parse("Ouvre Chrome.txt", current: nil) == nil)
        guard case .unsupported = ApplicationCommandParser.parse("Dans AppInconnue, clique sur Ajouter", current: .yukkai)?.operation else { Issue.record("Un nom inconnu a quitté le périmètre"); return }
    }
    @Test("Un envoi implicite dans l'app courante ne retombe pas dans le pilote visuel")
    func sendingIsBlocked() {
        let command = ApplicationCommandParser.parse("Envoie le message", current: .whatsapp)
        guard case .unsupported = command?.operation else { Issue.record("Envoi non arrêté"); return }
    }
    @Test("La transcription écrit suivie d'une virgule reste une dictée, y compris après une ouverture")
    func spokenWrite() throws {
        let text = "Dans Yuk écrit, brouillon local de vérification"
        #expect(ApplicationCommandParser.parse(text, current: .whatsapp) == .init(app: .yukkai, operation: .draft("brouillon local de vérification")))
        let direct = try #require(ApplicationCommandParser.plan(text + " puis ouvre Chrome", current: nil))
        #expect(direct.count == 1)
        #expect(direct.last?.operation == .draft("brouillon local de vérification puis ouvre Chrome"))
        let later = try #require(ApplicationCommandParser.plan("Ouvre Telegram puis " + text + " puis ouvre Chrome", current: nil))
        #expect(later.count == 2)
        #expect(later.last?.app == .yukkai)
        #expect(later.last?.operation == .draft("brouillon local de vérification puis ouvre Chrome"))
    }
    @Test("Les adresses avec secrets ou protocole arbitraire sont refusées")
    func URLScope() {
        for url in ["file:///tmp/a.txt", "javascript:alert(1)", "https://user:secret@example.com/", "example.com une suite"] {
            #expect(ApplicationCommandParser.url(url) == nil)
        }
    }
    @Test("Une adresse saisie sans page chargée n'est jamais une preuve de navigation")
    func URLProof() {
        let target = URL(string: "https://example.com/page?q=abc")!
        var scene = DesktopScene(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "ancien", controls: [.init(id: 1, role: "AXTextField", label: "Adresse", value: target.absoluteString, actions: [], editable: true, enabled: true)])
        #expect(!ApplicationTargetResolver.navigationProof(scene, url: target))
        scene.windowURL = "https://example.com/ancienne-page?q=abc"
        #expect(!ApplicationTargetResolver.navigationProof(scene, url: target))
        scene.windowURL = target.absoluteString
        #expect(!ApplicationTargetResolver.navigationProof(scene, url: target))
        scene = .init(revision: UUID(), bundleID: scene.bundleID, windowTitle: "Page", controls: [.init(id: 2, role: "AXWebArea", label: "Page", value: "", actions: [], editable: false, enabled: true, url: target.absoluteString)], windowURL: target.absoluteString)
        #expect(ApplicationTargetResolver.navigationProof(scene, url: target))
    }
    @Test("Deux boutons identiques nécessitent une précision ; aucun premier résultat arbitraire")
    func ambiguousControl() {
        let controls = (1...2).map { DesktopControl(id: $0, role: "AXButton", label: "Ouvrir", value: "", actions: ["AXPress"], editable: false, enabled: true) }
        let scene = DesktopScene(revision: UUID(), bundleID: "test", windowTitle: "test", controls: controls)
        #expect(throws: ApplicationActionError.self) { try ApplicationTargetResolver.named("Ouvrir", scene: scene) }
    }
    @Test("Une ancienne page locale ou une autre origine ne prouve pas la navigation demandée")
    func exactNavigationOrigin() {
        let target = URL(string: "http://127.0.0.1:57237/")!
        func page(_ address: String) -> DesktopScene {
            .init(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "test", controls: [.init(id: 1, role: "AXWebArea", label: "Page", value: "", actions: [], editable: false, enabled: true, url: address)], windowURL: address)
        }
        for address in ["http://127.0.0.1:57236/", "http://127.0.0.1:57237/?old=1", "https://127.0.0.1:57237/"] {
            #expect(!ApplicationTargetResolver.navigationProof(page(address), url: target))
        }
        #expect(ApplicationTargetResolver.navigationProof(page(target.absoluteString), url: target))
        #expect(ApplicationTargetResolver.navigationProof(page("https://example.com:443/page"), url: URL(string: "https://example.com/page")!))
    }
    @Test("Les accueils Gmail et Drive acceptent leur redirection de compte, jamais une page arbitraire")
    func accountHomeRedirectProof() {
        func page(_ address: String) -> DesktopScene {
            .init(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "Page", controls: [.init(id: 1, role: "AXWebArea", label: "Page", value: "", actions: [], editable: false, enabled: true, url: address)])
        }
        #expect(ApplicationTargetResolver.navigationProof(page("https://mail.google.com/mail/u/0/#inbox"), url: URL(string: "https://mail.google.com")!))
        #expect(ApplicationTargetResolver.navigationProof(page("https://drive.google.com/drive/u/0/my-drive"), url: URL(string: "https://drive.google.com")!))
        for address in ["https://mail.google.com/mail/u/0/#drafts", "https://mail.google.com/other", "https://mail.google.com/mail/u/0/?old=1#inbox", "https://accounts.google.com/"] {
            #expect(!ApplicationTargetResolver.navigationProof(page(address), url: URL(string: "https://mail.google.com")!))
        }
        #expect(!ApplicationTargetResolver.navigationProof(page("https://example.com/other"), url: URL(string: "https://example.com")!))
        #expect(!ApplicationTargetResolver.navigationProof(page("https://drive.google.com/drive/u/0/home"), url: URL(string: "https://drive.google.com/specific")!))
        // 16/10 : compte unique dans Chrome → accueil sans /u/N, paramètres de compte seulement
        for address in ["https://drive.google.com/drive/home", "https://drive.google.com/drive/my-drive?pli=1", "https://drive.google.com/drive/u/0/home?authuser=0"] {
            #expect(ApplicationTargetResolver.navigationProof(page(address), url: URL(string: "https://drive.google.com")!))
        }
        #expect(ApplicationTargetResolver.navigationProof(page("https://mail.google.com/mail/#inbox"), url: URL(string: "https://mail.google.com")!))
        for address in ["https://drive.google.com/drive/home?usp=share", "https://drive.google.com/drive/folders/abc", "https://drive.google.com/drive/home?pli=1&next=x"] {
            #expect(!ApplicationTargetResolver.navigationProof(page(address), url: URL(string: "https://drive.google.com")!))
        }
    }
    @Test("Une variation de mémoire ou d'ordre AX des onglets ne prouve pas un clic dans la page")
    func pageEffectExcludesBrowserToolbar() {
        let page = DesktopControl(id: 1, role: "AXWebArea", label: "Google", value: "", actions: [], editable: false, enabled: true, url: "https://www.google.com/")
        var button = DesktopControl(id: 2, role: "AXButton", label: "Applications Google", value: "", actions: ["AXPress"], editable: false, enabled: true)
        button.parentPath = [1]
        let tab = DesktopControl(id: 3, role: "AXTab", label: "Google — 200 Mo", value: "", actions: [], editable: false, enabled: true)
        let changedTab = DesktopControl(id: 3, role: "AXTab", label: "Google — 280 Mo", value: "", actions: [], editable: false, enabled: true)
        let before = DesktopScene(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "Google", controls: [page, button, tab])
        let unrelated = DesktopScene(revision: UUID(), bundleID: before.bundleID, windowTitle: "Google", controls: [changedTab, button, page])
        #expect(ApplicationTargetResolver.fingerprint(before) == ApplicationTargetResolver.fingerprint(unrelated))
        var menu = DesktopControl(id: 4, role: "AXLink", label: "Drive", value: "", actions: [], editable: false, enabled: true)
        menu.parentPath = [1]
        let opened = DesktopScene(revision: UUID(), bundleID: before.bundleID, windowTitle: "Google", controls: [page, button, tab, menu])
        #expect(ApplicationTargetResolver.fingerprint(before) != ApplicationTargetResolver.fingerprint(opened))
    }
    @Test("Le texte enfant d'un bouton n'est pas une deuxième cible cliquable")
    func buttonAndText() throws {
        let controls = [DesktopControl(id: 1, role: "AXButton", label: "Chat", value: "", actions: ["AXPress"], editable: false, enabled: true), DesktopControl(id: 2, role: "AXStaticText", label: "Chat", value: "", actions: [], editable: false, enabled: true)]
        let scene = DesktopScene(revision: UUID(), bundleID: "test", windowTitle: "test", controls: controls)
        #expect(try ApplicationTargetResolver.named("Chat", scene: scene).id == 1)
    }
    @Test("Une recherche n'utilise pas le champ du message et une dictée n'utilise pas la recherche")
    func separateInputs() throws {
        let controls = [DesktopControl(id: 1, role: "AXTextArea", label: "Search", value: "", actions: [], editable: true, enabled: true), DesktopControl(id: 2, role: "AXTextArea", label: "Message", value: "", actions: [], editable: true, enabled: true)]
        let scene = DesktopScene(revision: UUID(), bundleID: "test", windowTitle: "test", controls: controls)
        #expect(try ApplicationTargetResolver.input(scene, purpose: "search").id == 1)
        #expect(try ApplicationTargetResolver.input(scene, purpose: "draft").id == 2)
    }
    @Test("La recherche Gmail contenant le mot messages ne devient jamais un éditeur de brouillon")
    func gmailSearchIsNotDraft() throws {
        let inputs = [DesktopControl(id: 1, role: "AXTextField", label: "Rechercher dans les messages", value: "", actions: [], editable: true, enabled: true), DesktopControl(id: 2, role: "AXTextArea", label: "Corps du message", value: "", actions: [], editable: true, enabled: true)]
        let scene = DesktopScene(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "Gmail", controls: inputs)
        #expect(try ApplicationTargetResolver.input(scene, purpose: "draft").id == 2)
        #expect(try ApplicationTargetResolver.input(scene, purpose: "search").id == 1)
    }
    @Test("Un brouillon multiligne conserve sa cible et ne tombe pas dans la vision générale")
    func multilineDraft() throws {
        let body = "Bonjour,\n\nMerci pour votre message.\n\nCordialement,\nAlex"
        let plan = try #require(ApplicationCommandParser.plan("Dans Chrome, écris « " + body + " »", current: nil))
        #expect(plan == [.init(app: .chrome, operation: .draft(body))])
    }
    @Test("La preuve du menu Telegram exige ses contrôles propres, pas un texte homonyme")
    func menuProof() {
        let buttons = [DesktopControl(id: 1, role: "AXButton", label: "Settings", value: "", actions: ["AXPress"], editable: false, enabled: true, identifier: "Window.MainMenu.Settings"), DesktopControl(id: 2, role: "AXButton", label: "Saved Messages", value: "", actions: ["AXPress"], editable: false, enabled: true, identifier: "Window.MainMenu.Saved")]
        let scene = DesktopScene(revision: UUID(), bundleID: "com.tdesktop.Telegram", windowTitle: "Telegram", controls: buttons)
        #expect(ApplicationTargetResolver.telegramMenuVisible(scene))
        let text = DesktopScene(revision: UUID(), bundleID: "com.tdesktop.Telegram", windowTitle: "Telegram", controls: [.init(id: 1, role: "AXTextArea", label: "Settings Saved Messages", value: "", actions: [], editable: true, enabled: true)])
        #expect(!ApplicationTargetResolver.telegramMenuVisible(text))
    }
    @Test("Le rappel Firefox est reconnu seulement dans son interface interne")
    func firefoxLaunchPrompt() {
        var scene = DesktopScene(revision: UUID(), bundleID: "org.mozilla.firefox", windowTitle: "Mozilla Firefox", controls: [DesktopControl(id: 1, role: "AXWebArea", label: "Faire de Firefox votre navigateur par défaut ?", value: "", actions: [], editable: false, enabled: true, url: "chrome://global/content/commonDialog.xhtml"), DesktopControl(id: 2, role: "AXButton", label: "Plus tard", value: "", actions: ["AXPress"], editable: false, enabled: true)])
        #expect(ApplicationTargetResolver.firefoxDefaultPrompt(scene))
        scene = DesktopScene(revision: UUID(), bundleID: "org.mozilla.firefox", windowTitle: "Page web", controls: [DesktopControl(id: 1, role: "AXWebArea", label: "Faire de Firefox votre navigateur par défaut ?", value: "", actions: [], editable: false, enabled: true, url: "https://example.com/"), DesktopControl(id: 2, role: "AXButton", label: "Plus tard", value: "", actions: ["AXPress"], editable: false, enabled: true)])
        #expect(!ApplicationTargetResolver.firefoxDefaultPrompt(scene))
    }
    @Test("La nouvelle conversation Yukkai exige un éditeur vide unique, pas un changement de décor")
    func yukkaiConversationProof() {
        let filled = DesktopControl(id: 1, role: "AXTextArea", label: "", value: "Brouillon précédent", actions: [], editable: true, enabled: true)
        let empty = DesktopControl(id: 2, role: "AXTextArea", label: "", value: "", actions: [], editable: true, enabled: true)
        let app = SupportedApplication.yukkai.bundleID
        #expect(!ApplicationTargetResolver.yukkaiEmptyDraft(.init(revision: UUID(), bundleID: app, windowTitle: "New Chat", controls: [filled])))
        #expect(ApplicationTargetResolver.yukkaiEmptyDraft(.init(revision: UUID(), bundleID: app, windowTitle: "New Chat", controls: [empty])))
        #expect(!ApplicationTargetResolver.yukkaiEmptyDraft(.init(revision: UUID(), bundleID: app, windowTitle: "New Chat", controls: [filled, empty])))
        #expect(!ApplicationTargetResolver.yukkaiEmptyDraft(.init(revision: UUID(), bundleID: SupportedApplication.whatsapp.bundleID, windowTitle: "", controls: [empty])))
    }
    @Test("Le texte indicatif ChatGPT autorise seulement une frappe sans remplacement")
    func hintTypingScope() {
        let control = DesktopControl(id: 1, role: "AXTextArea", label: "Demander à ChatGPT", value: "Demander à ChatGPT\n", actions: [], editable: true, enabled: true)
        var scene = DesktopScene(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "ChatGPT", controls: [control], windowURL: "https://chatgpt.com/")
        #expect(ApplicationTargetResolver.requiresHintTyping(control, scene: scene))
        scene.windowURL = "https://example.com/"
        #expect(!ApplicationTargetResolver.requiresHintTyping(control, scene: scene))
    }
    @Test("Les boutons d'envoi ou de suppression sont arrêtés avant exécution")
    func protectedButtons() {
        #expect(ApplicationTargetResolver.protected("Envoyer le message"))
        #expect(ApplicationTargetResolver.protected("Send message"))
        #expect(ApplicationTargetResolver.protected("Supprimer définitivement"))
        #expect(!ApplicationTargetResolver.protected("Ouvrir la suite"))
    }
    @Test("La ponctuation ajoutée au nom absent conserve l'intention de fichier")
    func missingFilePunctuation() {
        #expect(FileVoiceTarget.hasExplicitExtension("Ouvre le fichier introuvable. TXT."))
        #expect(FileVoiceTarget.matches("Ouvre le fichier introuvable. TXT.", filenames: ["Planning-Jarvis.txt"]).isEmpty)
    }
    private func descriptiveScene() -> DesktopScene {
        var page = DesktopControl(id: 1, role: "AXWebArea", label: "Page", value: "", actions: [], editable: false, enabled: true)
        page.url = "https://example.org/unknown"; page.frame = CGRect(x: 100, y: 100, width: 900, height: 600)
        func button(_ id: Int, _ label: String, _ x: Double, _ y: Double) -> DesktopControl {
            DesktopControl(id: id, role: "AXButton", label: label, value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: x, y: y, width: 80, height: 30), parentPath: [1])
        }
        var left = button(4, "Lire A", 150, 370); left = .init(id: left.id, role: "AXLink", label: left.label, value: "", actions: left.actions, editable: false, enabled: true, frame: left.frame, parentPath: [1])
        let right = DesktopControl(id: 5, role: "AXLink", label: "Lire B", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 750, y: 370, width: 80, height: 30), parentPath: [1])
        return .init(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Page", controls: [page, button(2, "Continuer", 150, 150), button(3, "Continuer", 850, 630), left, right, button(6, "Continuer", 150, 900), button(7, "Continuer", 150, 20)], windowFrame: CGRect(x: 0, y: 0, width: 1100, height: 800))
    }
    @Test("Une fraction de pixel ne renverse pas deux liens sur la même ligne")
    func stableReadingRows() throws {
        var scene = descriptiveScene()
        var controls = scene.controls
        let right = try #require(controls.firstIndex { $0.id == 5 })
        controls[right].frame?.origin.y -= 0.7
        scene = .init(revision: UUID(), bundleID: scene.bundleID, windowTitle: scene.windowTitle, controls: controls, windowFrame: scene.windowFrame)
        #expect(try ApplicationTargetResolver.clickTarget("le premier lien", scene: scene).id == 4)
        #expect(try ApplicationTargetResolver.clickTarget("le deuxième lien", scene: scene).id == 5)
    }
    @Test("Rôle et position désambiguïsent un nom répété sans choisir au hasard")
    func descriptivePositions() throws {
        let scene = descriptiveScene()
        #expect(try ApplicationTargetResolver.clickTarget("le bouton Continuer en bas à droite", scene: scene).id == 3)
        #expect(try ApplicationTargetResolver.clickTarget("le bouton appelé Continuer en haut à gauche", scene: scene).id == 2)
        #expect(throws: ApplicationActionError.self) { try ApplicationTargetResolver.clickTarget("le bouton Continuer", scene: scene) }
    }
    @Test("Nom, position et rôle facultatif restent combinés dans chaque ordre naturel")
    func humanPositionDescriptions() throws {
        let scene = descriptiveScene()
        for description in ["Continuer en bas à droite", "en bas à droite Continuer", "le bouton en bas à droite Continuer", "le bouton en bas à droite nommé Continuer", "le bouton en bas à droite « Continuer »", "le bouton « Continuer » en bas à droite", "Continuer qui se trouve en bas à droite", "le bouton en bas à droite qui s'appelle Continuer", "le bouton en bas et à droite Continuer"] {
            #expect(try ApplicationTargetResolver.clickTarget(description, scene: scene).id == 3, "\(description)")
        }
        let literal = try #require(ApplicationControlDescription.parse("le bouton « Continuer en bas » en haut à gauche"))
        #expect(literal.name == "continuer en bas" && literal.horizontal == 0 && literal.vertical == 0)
        for description in ["Continuer en bas à droite en haut", "Continuer à gauche à droite", "le bouton en bas à droite bleu", "le bouton « Continuer » « Détails »"] {
            #expect(throws: ApplicationActionError.self) { try ApplicationTargetResolver.clickTarget(description, scene: scene) }
        }
    }
    @Test("Un rang suit la lecture de haut en bas puis de gauche à droite, hors chrome navigateur et hors écran")
    func descriptiveRanks() throws {
        let scene = descriptiveScene()
        for description in ["le deuxième lien", "le lien numéro 2", "le dernier lien"] {
            #expect(try ApplicationTargetResolver.clickTarget(description, scene: scene).id == 5)
        }
        #expect(try ApplicationTargetResolver.clickTarget("le premier bouton Continuer", scene: scene).id == 2)
        #expect(try ApplicationTargetResolver.clickTarget("le dernier bouton Continuer", scene: scene).id == 3)
        #expect(throws: ApplicationActionError.self) { try ApplicationTargetResolver.clickTarget("le troisième lien", scene: scene) }
    }
    @Test("Une couleur non perçue ne désigne jamais un bouton quelconque")
    func descriptiveMissingVisualEvidence() {
        #expect(throws: ApplicationActionError.self) { try ApplicationTargetResolver.clickTarget("le bouton bleu", scene: descriptiveScene()) }
        #expect(throws: ApplicationActionError.self) { try ApplicationTargetResolver.clickTarget("le bouton Continuer en bas à droite en haut", scene: descriptiveScene()) }
    }
    @Test("Deux pages principales ou un cadre manquant empêchent le rang descriptif")
    func descriptiveScope() {
        let scene = descriptiveScene()
        var second = scene.controls[0]; second = .init(id: 100, role: "AXWebArea", label: "Autre page", value: "", actions: [], editable: false, enabled: true, url: "https://example.net", frame: second.frame)
        let ambiguous = DesktopScene(revision: UUID(), bundleID: scene.bundleID, windowTitle: "Page", controls: scene.controls + [second], windowFrame: scene.windowFrame)
        #expect(throws: ApplicationActionError.self) { try ApplicationTargetResolver.clickTarget("le deuxième lien", scene: ambiguous) }
        let noFrame = DesktopScene(revision: UUID(), bundleID: scene.bundleID, windowTitle: "Page", controls: scene.controls)
        #expect(throws: ApplicationActionError.self) { try ApplicationTargetResolver.clickTarget("le premier bouton", scene: noFrame) }
    }
    @Test("Une cible spatiale protégée garde son identité pour le refus central du pilote")
    func descriptiveProtectedIdentity() throws {
        let scene = descriptiveScene()
        let dangerous = DesktopControl(id: 20, role: "AXButton", label: "Envoyer", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 150, y: 630, width: 80, height: 30), parentPath: [1])
        let augmented = DesktopScene(revision: UUID(), bundleID: scene.bundleID, windowTitle: scene.windowTitle, controls: scene.controls + [dangerous], windowFrame: scene.windowFrame)
        let selected = try ApplicationTargetResolver.clickTarget("le bouton en bas à gauche", scene: augmented)
        #expect(selected.id == dangerous.id)
        #expect(ApplicationTargetResolver.protected(selected.label))
    }
    @Test("Les liens superposés ou désactivés ne donnent pas un rang arbitraire")
    func descriptiveOverlap() {
        let scene = descriptiveScene()
        let duplicate = DesktopControl(id: 50, role: "AXLink", label: "Lire C", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: scene.controls[3].frame, parentPath: [1])
        let overlap = DesktopScene(revision: UUID(), bundleID: scene.bundleID, windowTitle: scene.windowTitle, controls: scene.controls + [duplicate], windowFrame: scene.windowFrame)
        #expect(throws: ApplicationActionError.self) { try ApplicationTargetResolver.clickTarget("le premier lien", scene: overlap) }
    }
    @Test("Les descriptions restent un geste humain dans les consignes isolées et en chaîne")
    func descriptiveCommandRouting() throws {
        let instruction = "Dans Chrome, clique sur le bouton Continuer en bas à droite puis clique sur le deuxième lien"
        let plan = try #require(ApplicationCommandParser.plan(instruction, current: nil))
        #expect(plan == [.init(app: .chrome, operation: .click("le bouton Continuer en bas à droite")), .init(app: .chrome, operation: .click("le deuxième lien"))])
        #expect(ApplicationCommandParser.parse("cliquer sur le premier lien", current: .firefox)?.operation == .click("le premier lien"))
    }

    @Test("L'adresse de fenêtre nouvelle ne valide pas le document de l'ancienne page")
    func navigationWaitsForDocument() {
        let target = URL(string: "https://example.org/next")!
        var page = DesktopControl(id: 1, role: "AXWebArea", label: "Ancienne page", value: "", actions: [], editable: false, enabled: true, url: "https://example.org/old")
        let stale = DesktopScene(revision: UUID(), bundleID: SupportedApplication.chrome.bundleID, windowTitle: "Navigation", controls: [page], windowURL: target.absoluteString)
        #expect(!ApplicationTargetResolver.navigationProof(stale, url: target))
        page.url = target.absoluteString
        let loaded = DesktopScene(revision: UUID(), bundleID: stale.bundleID, windowTitle: "Navigation", controls: [page], windowURL: target.absoluteString)
        #expect(ApplicationTargetResolver.navigationProof(loaded, url: target))
        page.url = ""
        let waiting = DesktopScene(revision: UUID(), bundleID: stale.bundleID, windowTitle: "Navigation", controls: [page], windowURL: target.absoluteString)
        #expect(!ApplicationTargetResolver.navigationProof(waiting, url: target))
    }

}

@Suite("Variantes françaises — corpus indépendant")
struct FrenchUtteranceTests {
    @Test("Les ouvertures polies ou transcrites gardent une cible explicite", arguments: [
        "Lance Chrome", "Démarre Chrome", "Afficher Chrome", "Ouvrir Chrome",
        "Peux-tu ouvrir Chrome", "Pourrais-tu bien lancer Chrome", "Est-ce que tu peux démarrer Chrome",
        "Tu pourrais ouvrir Chrome", "Je voudrais que tu ouvres Chrome", "Merci de lancer Chrome",
        "S'il te plaît, ouvre Chrome", "SVP ouvre Chrome", "Ouvre Chrome s'il te plaît",
        "Pouvez-vous ouvrir Chrome", "Je souhaite que vous ouvriez Chrome", "Affiche l'application Chrome",
        "Peux-tu, s'il te plaît, ouvrir Chrome", "Dans le navigateur Chrome, affiche l'application"
    ])
    func opening(_ spoken: String) {
        #expect(ApplicationCommandParser.parse(spoken, current: .firefox) == .init(app: .chrome, operation: .open))
    }
    @Test("Les gestes de clic conservent le nom et les accents", arguments: [
        "Clique sur Détails", "Cliquer sur Détails", "Clique Détails", "Clic sur Détails", "Appuie sur Détails",
        "Appuyer sur Détails", "Presse sur Détails", "Activer Détails", "Active Détails",
        "Merci de cliquer sur Détails", "Est-ce que tu pourrais appuyer sur Détails", "Appuie sur Détails s'il te plaît"
    ])
    func clicking(_ spoken: String) {
        #expect(ApplicationCommandParser.parse(spoken, current: .safari) == .init(app: .safari, operation: .click("Détails")))
    }
    @Test("Les variantes de dictée protègent les ordres cités et le texte exact", arguments: [
        "Écris", "Écrit", "Écrire", "Dicte", "Dicter", "Saisis", "Saisir", "Tape", "Taper", "Inscris", "Rédige",
        "Merci de dicter", "Peux-tu saisir", "Je voudrais que tu écrives"
    ])
    func literalBody(_ header: String) throws {
        let body = "Stop, puis ouvre Chrome et coupe le micro, s'il te plaît.\nÉté : À bientôt 👋"
        let plan = try #require(ApplicationCommandParser.plan("Avec Telegram, " + header + " " + body, current: .chrome))
        #expect(plan == [.init(app: .telegram, operation: .draft(body))])
        #expect(VoiceControlCommand.parse(header + " " + body) == .instruction)
    }
    @Test("Les navigations préservent une URL avec casse et paramètres", arguments: [
        "Va sur", "Vas vers", "Va à", "Navigue vers", "Naviguer vers", "Rends-toi sur", "Accède à", "Visite", "Ouvre le site", "Peux-tu aller sur"
    ])
    func navigating(_ header: String) {
        let url = URL(string: "https://example.com/Case?q=%C3%89t%C3%A9&next=Stop")!
        #expect(ApplicationCommandParser.parse(header + " " + url.absoluteString, current: .firefox) == .init(app: .firefox, operation: .navigate(url)))
    }
    @Test("Les familles formulaires et recherche conservent leurs valeurs")
    func formsAndSearch() {
        let cases: [(String, ApplicationOperation)] = [
            ("Renseigne le champ Nom avec Élodie", .fill(label: "le champ Nom", text: "Élodie")),
            ("Compléter Nom avec Élodie", .fill(label: "Nom", text: "Élodie")),
            ("Merci de remplir Nom avec « Élodie, s'il te plaît »", .fill(label: "Nom", text: "Élodie, s'il te plaît")),
            ("Tape dans le champ Nom : Élodie", .fill(label: "le champ Nom", text: "Élodie")),
            ("Écris dans la zone de texte Message avec Bonjour", .fill(label: "la zone de texte Message", text: "Bonjour")),
            ("Sélectionne Français dans Langue", .choose(option: "Français", field: "Langue")),
            ("Mets une coche sur Notifications", .setChecked(label: "Notifications", checked: true)),
            ("Retire la coche de Notifications", .setChecked(label: "Notifications", checked: false)),
            ("Fais une recherche sur accessibilité", .search("accessibilité")),
            ("Chercher le contact Élodie", .search("Élodie"))
        ]
        for (spoken, op) in cases { #expect(ApplicationCommandParser.parse(spoken, current: .chrome)?.operation == op, "\(spoken)") }
    }
    @Test("Retour, onglets, défilement et pause se composent avec la politesse")
    func motionAndPause() {
        let cases: [(String, ApplicationOperation)] = [
            ("Retourne à la page précédente", .back), ("Reviens à la page précédente s'il te plaît", .back),
            ("Crée un nouvel onglet", .newTab), ("Ajoute un onglet", .newTab),
            ("Fais défiler vers le bas", .scrollDown), ("Descends la page", .scrollDown),
            ("Défiler vers le haut", .scrollUp), ("Remonte la page", .scrollUp),
            ("Merci de quitter l'application", .close), ("Attends mon feu vert", .pause), ("Mets en pause", .pause)
        ]
        for (spoken, op) in cases { #expect(ApplicationCommandParser.parse(spoken, current: .firefox)?.operation == op, "\(spoken)") }
    }
    @Test("Les rangs de mails acceptent chiffres, ordinaux et nombres prononcés")
    func mailNumbers() {
        let cases: [(String, Int)] = [
            ("Ouvre le premier mail", 1), ("Ouvre le 1 mail", 1), ("Ouvre le 2e message", 2),
            ("Ouvre le vingt et unième mail", 21), ("Ouvre le soixante et onzième e-mail", 71),
            ("Ouvre le quatre-vingtième email", 80), ("Ouvre le quatre-vingt-dix-neuvième mail", 99),
            ("Ouvre le mail numéro vingt et un", 21), ("Ouvre le message numéro septante et un", 71),
            ("Ouvre le mail nonante-neuf", 99), ("Ouvre le mail numéro quatre-vingts", 80)
        ]
        for (spoken, rank) in cases { #expect(ApplicationCommandParser.parse(spoken, current: .chrome)?.operation == .openMail(rank), "\(spoken)") }
        for text in ["zéro", "cent", "0", "100", "-1", "un million"] { #expect(ApplicationSpokenNumber.rank(text) == nil) }
    }
    @Test("Les variantes de réponse, lecture et sauvegarde ne dictent ni n'envoient")
    func mailVerbs() {
        let cases: [(String, ApplicationOperation)] = [
            ("Réponds aux mails", .reply), ("Réponds à ce mail", .reply), ("Répondre au message", .reply), ("Prépare une réponse", .reply),
            ("Lis-moi le brouillon", .readDraft), ("Relis la réponse", .readDraft),
            ("Sauvegarde mon brouillon", .saveDraft), ("Vérifie que le brouillon est enregistré", .saveDraft)
        ]
        for (spoken, op) in cases { #expect(ApplicationCommandParser.parse(spoken, current: .chrome)?.operation == op, "\(spoken)") }
        for spoken in ["Réponds à tous les mails", "Merci d'envoyer le mail", "Peux-tu envoyer le mail"] {
            guard case .unsupported = ApplicationCommandParser.parse(spoken, current: .chrome)?.operation else { Issue.record("Commande non arrêtée : \(spoken)"); continue }
        }
    }
    @Test("Une chaîne polie change de cible seulement sur demande explicite")
    func politeChain() throws {
        let plan = try #require(ApplicationCommandParser.plan("Peux-tu lancer Chrome et ensuite accède à Gmail puis avec Firefox, merci de créer un nouvel onglet après quoi appuie sur le deuxième lien", current: nil))
        #expect(plan == [.init(app: .chrome, operation: .open), .init(app: .chrome, operation: .navigate(URL(string: "https://mail.google.com")!)), .init(app: .firefox, operation: .newTab), .init(app: .firefox, operation: .click("le deuxième lien"))])
        let quoted = try #require(ApplicationCommandParser.plan("Dans Telegram, merci de taper « Stop puis ouvre Chrome » et puis dans Chrome, crée un onglet", current: nil))
        #expect(quoted == [.init(app: .telegram, operation: .draft("Stop puis ouvre Chrome")), .init(app: .chrome, operation: .newTab)])
        let field = try #require(ApplicationCommandParser.plan("Avec Chrome, saisis dans le champ Nom : « Été puis ouvre Telegram » puis fais une pause", current: nil))
        #expect(field == [.init(app: .chrome, operation: .fill(label: "le champ Nom", text: "Été puis ouvre Telegram")), .init(app: .chrome, operation: .pause)])
    }
    @Test("Les négations restent sans action", arguments: [
        "Ne clique pas sur Continuer", "N'appuie pas sur Continuer", "Ne coche jamais Notifications",
        "Peux-tu ne pas cliquer sur Continuer", "Merci de ne pas ouvrir Chrome", "Clique pas sur Continuer", "N'écris pas Bonjour"
    ])
    func negative(_ spoken: String) {
        guard case .unsupported = ApplicationCommandParser.parse(spoken, current: .chrome)?.operation else { Issue.record("Négation non refusée : \(spoken)"); return }
    }
    @Test("Une instruction incomplète reste sans interprétation hasardeuse")
    func incomplete() {
        for spoken in ["Appuie sur", "Sélectionne", "Accède à", "Renseigne", "Réponds à tous les mails"] {
            guard case .unsupported = ApplicationCommandParser.parse(spoken, current: .chrome)?.operation else { Issue.record("Commande incomplète non refusée : \(spoken)"); continue }
        }
    }
    @Test("Rôles, noms littéraux et positions prononcées gardent leurs contraintes")
    func targetGrammar() throws {
        let cases: [(String, Int?, Int?, Int?, String)] = [
            ("le vingt et unième bouton", 21, nil, nil, ""), ("le bouton numéro soixante et onze", 71, nil, nil, ""),
            ("le bouton numéro quatre-vingt-dix-neuf", 99, nil, nil, ""), ("le dernier hyperlien", -1, nil, nil, ""),
            ("le bouton nommé Détails tout en bas à droite", nil, 2, 2, "details"),
            ("le lien qui se trouve dans le coin supérieur gauche de la page", nil, 0, 0, ""),
            ("le bouton situé au milieu de l'écran", nil, 1, 1, ""),
            ("le bouton « Continuer en bas »", nil, nil, nil, "continuer en bas"),
            ("la case à cocher Notifications", nil, nil, nil, "notifications"),
            ("le menu déroulant intitulé Langue", nil, nil, nil, "langue"),
            ("le bouton en bas au centre", nil, 1, 2, ""),
            ("le lien au centre à gauche", nil, 0, 1, ""),
            ("le bouton à droite en haut", nil, 2, 0, "")
        ]
        for (spoken, rank, x, y, name) in cases {
            let q = try #require(ApplicationControlDescription.parse(spoken), "\(spoken)")
            #expect(q.rank == rank && q.horizontal == x && q.vertical == y && q.name == name, "\(spoken)")
        }
    }
    @Test("Les commandes vocales de contrôle acceptent la politesse mais pas une dictée")
    func controls() {
        let cases: [(String, VoiceControlCommand)] = [
            ("Peux-tu arrêter la mission", .stop), ("Stoppe l'action", .stop), ("Interromps la mission", .stop),
            ("Merci de reprendre", .resume), ("Tu peux continuer", .resume), ("Poursuis la mission", .resume),
            ("Je confirme cette étape", .validate), ("C'est validé", .validate), ("Je valide, SVP", .validate),
            ("Pourriez-vous valider le résultat", .validate), ("Je valide, s'il vous plaît merci", .validate),
            ("Peux-tu couper le microphone", .mute), ("Désactive l'écoute", .mute),
            ("Écris stop", .instruction), ("Dicte je confirme cette étape", .instruction),
            ("Oui", .instruction), ("OK", .instruction), ("Continue le texte", .instruction)
        ]
        for (spoken, expected) in cases { #expect(VoiceControlCommand.parse(spoken) == expected, "\(spoken)") }
    }
}

/// Répétition de la démo du 09/12 : les façons de dire une même demande dans le navigateur. Les phrases marquées
/// « micro » sont celles qu'Ana a transmises telles quelles ce jour-là (journal d'Ana) ; le chemin est celui de la porte
/// (`plan`, comme une consigne d'Ana pour l'app « chrome »).
@Suite("Variantes de consignes dans le navigateur (démo du 09/12)")
struct BrowserVariantTests {
    static let monde = URL(string: "https://lemonde.fr")!

    static func first(_ text: String, current: SupportedApplication? = .chrome) -> ApplicationCommand? {
        ApplicationCommandParser.plan(text, current: current)?.first
    }

    @Test("aller sur un site : toutes les tournures donnent la même navigation", arguments: [
        "Ouvre dans Chrome, lemonde.fr.",                        // micro, 15 h 15 : « Commande non disponible »
        "Dans Google Chrome, recherche, le monde.fr.",           // micro, 15 h 15 : recherche Google au lieu du site
        "Dans Chrome, va sur le site lemonde.fr.",
        "Va sur lemonde.fr dans Chrome.",
        "Va sur le monde.fr",
        "Ouvre lemonde.fr",
        "Ouvre le site lemonde.fr",
        "Ouvre le site le monde.fr",
        "Va sur lemonde point fr",
        "Va sur le monde point fr",
        "Navigue vers lemonde.fr",
        "Rends-toi sur lemonde.fr",
        "Affiche lemonde.fr",
        "Ouvre dans Google Chrome le site lemonde.fr",
        "Va dans Chrome sur lemonde.fr",
        "Recherche lemonde.fr",
        "Cherche le monde.fr",
        "Peux-tu aller sur lemonde.fr ?",
        "Tu peux ouvrir lemonde.fr s'il te plaît",
    ])
    func goToSite(_ phrase: String) {
        let command = Self.first(phrase)
        #expect(command?.app == .chrome, "\(phrase)")
        #expect(command?.operation == .navigate(Self.monde), "\(phrase) → \(String(describing: command?.operation))")
    }

    @Test("chercher sur le Web : une recherche, jamais une adresse inventée", arguments: [
        ("Dans Chrome, cherche les horaires du musée du Louvre.", "les horaires du musée du Louvre"),
        ("Recherche les horaires du Louvre", "les horaires du Louvre"),
        ("Cherche dans Chrome les horaires du Louvre", "les horaires du Louvre"),
        ("Dans Google Chrome, recherche la météo à Paris", "la météo à Paris"),
    ])
    func webSearch(_ phrase: String, _ query: String) {
        #expect(Self.first(phrase)?.operation == .search(query), "\(phrase) → \(String(describing: Self.first(phrase)?.operation))")
    }

    @Test("ouvrir un mail dans Gmail : cliquer, afficher, lire un mail = l'ouvrir", arguments: [
        ("Clique sur le mail entretien développeur.", ApplicationOperation.openMailNamed("entretien développeur")),   // micro, 15 h 46
        ("Ouvre le mail entretien développeur", .openMailNamed("entretien développeur")),
        ("Ouvre le mail intitulé entretien développeur", .openMailNamed("entretien développeur")),
        ("Affiche le mail entretien développeur", .openMailNamed("entretien développeur")),
        ("Lis le mail entretien développeur", .openMailNamed("entretien développeur")),
        ("Dans Google Chrome, clique sur le mail entretien développeur", .openMailNamed("entretien développeur")),
        ("Clique sur le premier mail", .openMail(1)),
        ("Ouvre le dernier mail", .openMail(1)),
        ("Ouvre le mail de Personne Fictive", .openMailNamed("Personne Fictive")),
        ("Dans Chrome, peux-tu ouvrir le message de LinkedIn ?", .openMailNamed("LinkedIn")),   // un message = un mail, pas une discussion
    ])
    func openMail(_ phrase: String, _ expected: ApplicationOperation) {
        #expect(Self.first(phrase)?.operation == expected, "\(phrase) → \(String(describing: Self.first(phrase)?.operation))")
    }

    @Test("ouvrir une discussion = chercher la personne puis cliquer sur son nom (banc réel du 09/12)", arguments: [
        "Dans WhatsApp, ouvre la discussion avec Grégoire.",
        "Ouvre la conversation avec Grégoire dans WhatsApp",
        "Dans WhatsApp, ouvre le chat de Grégoire",
        "Dans WhatsApp, affiche la discussion avec Grégoire",
    ])
    func openChat(_ phrase: String) throws {
        let plan = try #require(ApplicationCommandParser.plan(phrase, current: .whatsapp), "\(phrase)")
        #expect(plan.map(\.app) == [.whatsapp, .whatsapp], "\(phrase) → \(plan)")
        #expect(plan.map(\.operation) == [.search("Grégoire"), .click("Grégoire")], "\(phrase) → \(plan.map(\.operation))")
    }

    @Test("plusieurs contrôles portent le nom : le seul qui COMMENCE par lui gagne, sinon VoiceAction demande")
    func leadingName() {
        func ctl(_ label: String) -> DesktopControl { DesktopControl(id: 1, role: "AXButton", label: label, value: "", actions: ["AXPress"], editable: false, enabled: true) }
        let contact = ctl("Gregoire Lambert"), message = ctl("Vous: la vidéo pour Grégoire"), autre = ctl("Grégoire Dupont")
        #expect(ApplicationMission.leadingName("Grégoire", [message, contact])?.label == "Gregoire Lambert")
        #expect(ApplicationMission.leadingName("Grégoire", [message, contact, autre]) == nil)   // deux contacts : on demande
        #expect(ApplicationMission.leadingName("Grégoire", [message, ctl("Message de Grégoire")]) == nil)
    }

    @Test("cliquer sur un bouton reste un clic (pas un mail)", arguments: ["Clique sur Envoyer", "Clique sur Nouveau message", "Clique sur Paramètres"])
    func plainClick(_ phrase: String) {
        if case .click = Self.first(phrase)?.operation {} else { Issue.record("\(phrase) → \(String(describing: Self.first(phrase)?.operation))") }
    }

    @Test("ouvrir le navigateur, nouvel onglet, revenir", arguments: [
        ("Ouvre Chrome.", ApplicationOperation.open),
        ("Ouvre Google Chrome", .open),
        ("Dans Chrome, ouvre un nouvel onglet.", .newTab),
        ("Ouvre un nouvel onglet dans Chrome", .newTab),
        ("Dans Chrome, reviens en arrière", .back),
    ])
    func browserBasics(_ phrase: String, _ expected: ApplicationOperation) {
        #expect(Self.first(phrase, current: nil)?.operation == expected, "\(phrase) → \(String(describing: Self.first(phrase, current: nil)?.operation))")
    }
}

import Foundation
import Testing
@testable import VoiceAction

@Suite("Messagerie : identité, rang et correction")
struct ApplicationMailTests {
    private func gmail(_ controls: [DesktopControl], fragment: String = "inbox", title: String = "Inbox") -> DesktopScene {
        var web = DesktopControl(id: 99, role: "AXWebArea", label: "Gmail", value: "", actions: [], editable: false, enabled: true, frame: CGRect(x: 0, y: 100, width: 900, height: 600))
        web.url = "https://mail.google.com/mail/u/0/#" + fragment
        return .init(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: title, controls: [web] + controls, windowFrame: CGRect(x: 0, y: 0, width: 900, height: 700))
    }
    private func gmailRow(_ id: Int, subject: String, y: Double, collection: String = "1|AXTable|") -> [DesktopControl] {
        var r = row(id, y: y, collection: collection)
        r = .init(id: id, role: r.role, label: "Expéditeur, Brouillon 2, \(subject), date, extrait différent", value: "", actions: [], editable: false, enabled: true, frame: r.frame, collectionPath: r.collectionPath)
        let link = DesktopControl(id: id + 100, role: "AXLink", label: subject + " - extrait différent", value: "", actions: ["AXPress"], editable: false, enabled: true, parentPath: [id])
        let text = DesktopControl(id: id + 200, role: "AXStaticText", label: subject, value: "", actions: [], editable: false, enabled: true, parentPath: [id, link.id])
        return [r, link, text]
    }
    private func scene(rows: [DesktopControl]) -> DesktopScene {
        .init(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "Inbox", controls: [.init(id: 99, role: "AXWebArea", label: "mail", value: "", actions: [], editable: false, enabled: true, frame: CGRect(x: 0, y: 100, width: 900, height: 600))] + rows, windowFrame: CGRect(x: 0, y: 0, width: 900, height: 700))
    }
    private func row(_ id: Int, y: Double, collection: String = "1|AXTable|Boîte de réception") -> DesktopControl {
        .init(id: id, role: "AXRow", label: "Message \(id)", value: "", actions: [], editable: false, enabled: true, frame: CGRect(x: 20, y: y, width: 700, height: 40), collectionPath: [collection])
    }
    @Test("Le rang suit la position visible, jamais l'ordre de parcours AX")
    func visualRank() throws {
        let s = scene(rows: [row(3, y: 300), row(1, y: 150), row(2, y: 230), row(4, y: 710)])
        #expect(try ApplicationMailResolver.message(1, scene: s).id == 1)
        #expect(try ApplicationMailResolver.message(2, scene: s).id == 2)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.message(4, scene: s) }
    }
    @Test("Deux boîtes et des rangs superposés sont refusés")
    func ambiguousInbox() {
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.message(1, scene: scene(rows: [row(1, y: 150), row(2, y: 230, collection: "2|AXTable|Inbox")])) }
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.message(1, scene: scene(rows: [row(1, y: 150), row(2, y: 151)])) }
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.message(1, scene: scene(rows: [row(1, y: 150, collection: "Résultats de recherche")])) }
    }
    @Test("Gmail : tableau sans nom, sujet lié à sa propre ligne et ordre visuel")
    func unnamedGmail() throws {
        let s = gmail(gmailRow(2, subject: "Deuxième sujet", y: 250) + gmailRow(1, subject: "Premier sujet", y: 150))
        let target = try ApplicationMailResolver.message(1, scene: s)
        #expect(target.id == 101)
        #expect(ApplicationMailResolver.identity(target, scene: s) == "Premier sujet")
        #expect(try ApplicationMailResolver.message(2, scene: s).id == 102)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.message(1, scene: gmail(gmailRow(1, subject: "Un", y: 150) + gmailRow(2, subject: "Deux", y: 250, collection: "2|AXTable|"))) }
    }
    @Test("Les cellules partagées par les colonnes restent liées à la ligne par leur cadre")
    func gmailSharedCells() throws {
        var controls = gmailRow(1, subject: "Sujet", y: 150)
        controls[1].parentPath = [600]
        controls[1].frame = CGRect(x: 200, y: 155, width: 300, height: 30)
        controls[2] = .init(id: 201, role: "AXStaticText", label: "", value: "Sujet", actions: [], editable: false, enabled: true, parentPath: [600, 101])
        controls.append(.init(id: 202, role: "AXStaticText", label: "", value: " - ", actions: [], editable: false, enabled: true, parentPath: [600, 101]))
        let s = gmail(controls)
        #expect(try ApplicationMailResolver.message(1, scene: s).id == 101)
        #expect(ApplicationMailResolver.identity(controls[1], scene: s) == "Sujet")
        controls[1].frame = CGRect(x: 200, y: 220, width: 300, height: 30)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.message(1, scene: gmail(controls)) }
    }
    @Test("Le sujet partagé est le texte visible à gauche de l'extrait, dans le lien")
    func gmailSharedSubject() throws {
        var controls = gmailRow(1, subject: "Sujet", y: 150)
        controls[1].frame = CGRect(x: 200, y: 155, width: 450, height: 30)
        controls[2] = .init(id: 201, role: "AXStaticText", label: "", value: "Sujet", actions: [], editable: false, enabled: true, frame: CGRect(x: 200, y: 155, width: 100, height: 20), parentPath: [1, 400])
        controls.append(.init(id: 202, role: "AXStaticText", label: "", value: "Extrait du mail", actions: [], editable: false, enabled: true, frame: CGRect(x: 350, y: 155, width: 200, height: 20), parentPath: [1, 401]))
        #expect(try ApplicationMailResolver.message(1, scene: gmail(controls)).id == 101)
        #expect(ApplicationMailResolver.identity(controls[1], scene: gmail(controls)) == "Sujet")
    }
    @Test("L'exception Gmail ne s'applique ni aux recherches ni aux domaines imitateurs")
    func scopedGmail() {
        let controls = gmailRow(1, subject: "Sujet", y: 150)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.message(1, scene: gmail(controls, fragment: "search/test")) }
        var s = gmail(controls)
        var web = s.controls[0]; web.url = "https://mail.google.com.example.org/mail/u/0/#inbox"
        s = .init(revision: s.revision, bundleID: s.bundleID, windowTitle: s.windowTitle, controls: [web] + controls, windowFrame: s.windowFrame)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.message(1, scene: s) }
    }
    @Test("Une iframe accessoire ne masque pas la page Gmail principale ; deux pages restent ambiguës")
    func gmailNestedWebArea() throws {
        var nested = DesktopControl(id: 800, role: "AXWebArea", label: "", value: "", actions: [], editable: false, enabled: true, parentPath: [99])
        nested.url = "https://accounts.google.com/embedded"
        let s = gmail(gmailRow(1, subject: "Sujet", y: 150) + [nested])
        #expect(ApplicationMailResolver.gmailInbox(s))
        #expect(try ApplicationMailResolver.message(1, scene: s).id == 101)
        nested.parentPath = nil
        #expect(ApplicationMailResolver.gmailURL(gmail([nested])) == nil)
    }
    @Test("Le panneau d'une extension Chrome ne remplace pas le document Gmail ; un second site reste ambigu")
    func gmailExtensionPanel() throws {
        var panel = DesktopControl(id: 800, role: "AXWebArea", label: "Panneau", value: "", actions: [], editable: false, enabled: true)
        panel.url = "chrome-extension://test-extension/panel.html"
        let controls = gmailRow(1, subject: "Sujet", y: 150)
        #expect(ApplicationMailResolver.gmailInbox(gmail(controls + [panel])))
        #expect(try ApplicationMailResolver.message(1, scene: gmail(controls + [panel])).id == 101)
        panel.url = "https://example.org/panel"
        #expect(ApplicationMailResolver.gmailURL(gmail(controls + [panel])) == nil)
        panel.url = "moz-extension://test-extension/panel.html"
        #expect(ApplicationMailResolver.gmailURL(gmail(controls + [panel])) == nil)
    }
    @Test("Gmail : l'extrait ne sert jamais de preuve de sujet")
    func gmailIdentity() throws {
        let initial = gmail(gmailRow(1, subject: "Le bon sujet", y: 150))
        let target = try ApplicationMailResolver.message(1, scene: initial)
        let heading = DesktopControl(id: 4, role: "AXHeading", label: "Le bon sujet", value: "2", actions: [], editable: false, enabled: true)
        let button = DesktopControl(id: 5, role: "AXButton", label: "Répondre", value: "", actions: [], editable: false, enabled: true)
        let link = DesktopControl(id: 6, role: "AXLink", label: "Répondre", value: "", actions: [], editable: false, enabled: true)
        let opened = gmail([heading, button, link], fragment: "inbox/thread1", title: "Le bon sujet - compte - Gmail")
        #expect(ApplicationMailResolver.opened(opened, message: target, identity: "Le bon sujet"))
        #expect(!ApplicationMailResolver.opened(opened, message: target, identity: "extrait différent"))
        #expect(try ApplicationMailResolver.replyButton(opened).id == link.id)
        let other = DesktopControl(id: 7, role: "AXButton", label: "Répondre", value: "", actions: [], editable: false, enabled: true)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.replyButton(gmail([heading, button, link, other], fragment: "inbox/thread1", title: opened.windowTitle)) }
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.replyButton(scene(rows: [button, link])) }
    }
    @Test("Une preuve Brouillon doit appartenir à une conversation unique du même sujet")
    func savedGmail() throws {
        let s = gmail(gmailRow(1, subject: "Sujet", y: 150))
        #expect(try ApplicationMailResolver.savedMessage(subject: "Sujet", scene: s).id == 101)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.savedMessage(subject: "Autre", scene: s) }
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.savedMessage(subject: "Sujet", scene: gmail(gmailRow(1, subject: "Sujet", y: 150) + gmailRow(2, subject: "Sujet", y: 250))) }
    }
    @Test("La saisie native Gmail est limitée au corps du message sur son vrai domaine")
    func nativeGmailInput() {
        let field = DesktopControl(id: 1, role: "AXTextArea", label: "Corps du message", value: "", actions: [], editable: true, enabled: true)
        #expect(ApplicationMailResolver.requiresNativeInput(field, scene: gmail([field], fragment: "inbox/thread1")))
        #expect(!ApplicationMailResolver.requiresNativeInput(field, scene: scene(rows: [field])))
        let search = DesktopControl(id: 2, role: "AXTextField", label: "Rechercher dans les messages", value: "", actions: [], editable: true, enabled: true)
        #expect(!ApplicationMailResolver.requiresNativeInput(search, scene: gmail([search])))
    }
    @Test("Le saut terminal AX de Gmail ne crée pas un faux échec ni des lignes ajoutées aux corrections")
    func gmailTerminalBlock() {
        let body = DesktopControl(id: 1, role: "AXTextArea", label: "Corps du message", value: "Bonjour 👋\n", actions: [], editable: true, enabled: true)
        let s = gmail([body], fragment: "inbox/thread1")
        #expect(ApplicationMailResolver.draftText(body, scene: s) == "Bonjour 👋")
        #expect(ApplicationMailResolver.textMatches(body, expected: "Bonjour 👋", scene: s))
        #expect(!ApplicationMailResolver.textMatches(body, expected: "Bonjour 👋", scene: scene(rows: [body])))
        #expect(ApplicationMailResolver.fullNativeSelection(location: 0, length: "Bonjour 👋".utf16.count, existing: body.value))
        #expect(!ApplicationMailResolver.fullNativeSelection(location: 1, length: body.value.utf16.count - 1, existing: body.value))
        #expect(!ApplicationMailResolver.fullNativeSelection(location: 0, length: body.value.utf16.count - 2, existing: body.value))
    }
    @Test("Sauvegarder le brouillon est un geste explicite, distinct de l'envoi")
    func saveCommand() throws {
        #expect(ApplicationCommandParser.parse("Enregistre le brouillon", current: .chrome)?.operation == .saveDraft)
        let commands = try #require(ApplicationCommandParser.plan("Dans Chrome, remplace le brouillon par « Texte\nmultiligne » puis enregistre le brouillon puis relis le brouillon", current: nil))
        #expect(commands.map(\.operation) == [.replaceDraft("Texte\nmultiligne"), .saveDraft, .readDraft])
        #expect(!ApplicationCommand(app: .chrome, operation: .saveDraft).repeatSafe)
    }
    @Test("Un simple changement de page ne prouve pas le message demandé")
    func messageIdentity() throws {
        let target = row(1, y: 150)
        let reply = DesktopControl(id: 2, role: "AXButton", label: "Répondre", value: "", actions: ["AXPress"], editable: false, enabled: true)
        var s = scene(rows: [reply])
        #expect(!ApplicationMailResolver.opened(s, message: target))
        s = .init(revision: UUID(), bundleID: s.bundleID, windowTitle: target.label, controls: [reply])
        #expect(ApplicationMailResolver.opened(s, message: target))
        s = .init(revision: UUID(), bundleID: s.bundleID, windowTitle: "Message 2", controls: [reply])
        #expect(!ApplicationMailResolver.opened(s, message: target))
    }
    @Test("Répondre à tous n'est jamais choisi à la place de Répondre")
    func replyNotReplyAll() throws {
        let all = DesktopControl(id: 1, role: "AXButton", label: "Répondre à tous", value: "", actions: [], editable: false, enabled: true)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.replyButton(scene(rows: [all])) }
        let single = DesktopControl(id: 2, role: "AXButton", label: "Répondre", value: "", actions: [], editable: false, enabled: true)
        #expect(try ApplicationMailResolver.replyButton(scene(rows: [all, single])).id == 2)
    }
    @Test("La correction est exacte et refuse un passage absent ou répété")
    func correction() throws {
        #expect(try ApplicationDraftCorrection.replacing("demain", with: "vendredi", in: "Bonjour, à demain.") == "Bonjour, à vendredi.")
        #expect(throws: ApplicationActionError.self) { try ApplicationDraftCorrection.replacing("Demain", with: "vendredi", in: "à demain") }
        #expect(throws: ApplicationActionError.self) { try ApplicationDraftCorrection.replacing("demain", with: "vendredi", in: "demain et demain") }
    }
    @Test("Les commandes de correction et leurs mots cités restent littéraux")
    func spokenCorrection() throws {
        #expect(ApplicationCommandParser.parse("ouvre le premier mail", current: .chrome)?.operation == .openMail(1))
        #expect(ApplicationCommandParser.parse("ouvre le deuxième message", current: .firefox)?.operation == .openMail(2))
        #expect(ApplicationCommandParser.parse("réponds au mail", current: .safari)?.operation == .reply)
        #expect(ApplicationCommandParser.parse("Réponds aux mails", current: .chrome)?.operation == .reply)
        #expect(ApplicationCommandParser.parse("relis le brouillon", current: .yukkai)?.operation == .readDraft)
        let p = try #require(ApplicationCommandParser.plan("Dans Telegram, remplace le brouillon par Ouvre Chrome puis envoie le mail", current: nil))
        #expect(p.count == 1)
        #expect(p.first?.operation == .replaceDraft("Ouvre Chrome puis envoie le mail"))
        #expect(p.first?.app == .telegram)
        #expect(ApplicationCommandParser.parse("Remplace demain par vendredi.", current: .chrome)?.operation == .replaceDraftFragment(old: "demain", new: "vendredi"))
        #expect(ApplicationCommandParser.parse("Remplace demain par vendredi dans le brouillon", current: .chrome)?.operation == .replaceDraftFragment(old: "demain", new: "vendredi"))
        let q = try #require(ApplicationCommandParser.plan("Ouvre Chrome puis remplace « demain » par « vendredi » puis relis le brouillon", current: nil))
        #expect(q.count == 3)
        #expect(q[1].operation == .replaceDraftFragment(old: "demain", new: "vendredi"))
        #expect(q[2].operation == .readDraft)
        #expect(ApplicationCommandParser.parse("remplace le brouillon par Bonjour dans Chrome", current: .telegram)?.app == .telegram)
    }
    @MainActor @Test("Une correction incertaine ne se répète pas à la reprise")
    func uncertainCorrection() async throws {
        let s = try ApplicationSequence(commands: [.init(app: .chrome, operation: .replaceDraftFragment(old: "demain", new: "vendredi"))])
        var writes = 0
        do { try await s.run { _ in writes += 1; throw CancellationError() } } catch {}
        #expect(s.state == .requiresReview)
        do { try await s.run { _ in writes += 1; return .init(summary: "répété", facts: [:]) } } catch {}
        #expect(writes == 1)
    }
    @MainActor @Test("Un clic non tenté peut reprendre sans validation fictive")
    func missingTargetBeforeClick() async throws {
        let s = try ApplicationSequence(commands: [.init(app: .chrome, operation: .openMail(1))])
        do { try await s.run { _ in throw ApplicationActionError.notExecuted("Liste absente ; aucun clic") } } catch {}
        #expect(s.state == .failed)
        #expect(!s.canValidate)
        var clicks = 0
        try await s.run { _ in clicks += 1; return .init(summary: "Identité vérifiée", facts: [:]) }
        #expect(clicks == 1)
        #expect(s.state == .completed)
    }
}

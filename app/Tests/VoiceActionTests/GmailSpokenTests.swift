import Foundation
import Testing
@testable import VoiceAction

/// Alex, 01/12 : « Je lui demande d'ouvrir Firefox, Gmail et d'ouvrir un mail en particulier qu'on voit réellement
/// sur la page et il n'est pas capable de le faire. » Phrases telles qu'entendues (journal d'Ana) et variantes parlées.
/// Structure des lignes relevée sur le vrai Gmail (Firefox et Chrome, 01/12) ; contenus remplacés par des données d'essai.
@Suite("Gmail parlé : ouvrir un mail par son nom, tournures naturelles")
struct GmailSpokenTests {
    private func ops(_ text: String) -> [ApplicationOperation]? {
        ApplicationCommandParser.plan(text, current: nil)?.map(\.operation)
    }
    private func apps(_ text: String) -> [SupportedApplication]? {
        ApplicationCommandParser.plan(text, current: nil)?.map(\.app)
    }

    @Test("Les trois phrases d'Alex ouvrent le mail Google Agenda dans Firefox")
    func alexSentences() {
        let sentences = [
            "Je veux que sur Firefox, tu ouvres le Google Agenda Mail qui est dans mon Gmail, que tu as déjà ouvert.",
            "Dans Firefox, tu as ouvert Gmail et je veux que tu ouvres le mail Google Agenda.",
            "Dans Firefox, ouvre le mail de Google Agenda.",
        ]
        for sentence in sentences {
            #expect(ops(sentence) == [.openMailNamed("Google Agenda")], "\(sentence)")
            #expect(apps(sentence) == [.firefox], "\(sentence)")
        }
    }

    @Test("Tournures parlées : tu peux, tu m'ouvres, s'il te plaît, sur Firefox, l'app à la fin")
    func spokenForms() {
        #expect(ops("Sur Firefox, tu peux m'ouvrir le mail de Trello s'il te plaît ?") == [.openMailNamed("Trello")])
        #expect(ops("Dans Firefox, tu m'ouvres le mail Google Maps.") == [.openMailNamed("Google Maps")])
        #expect(ops("Ouvre le mail de DHL dans Chrome.") == [.openMailNamed("DHL")])
        #expect(apps("Ouvre le mail de DHL dans Chrome.") == [.chrome])
        #expect(ops("Dans Chrome, peux-tu ouvrir le message de LinkedIn ?") == [.openMailNamed("LinkedIn")])
        #expect(ops("Dans Firefox, j'aimerais que tu ouvres le mail envoyé par Chronopost.") == [.openMailNamed("Chronopost")])
        #expect(ops("Dans Firefox, ouvre le mail intitulé Votre reçu.") == [.openMailNamed("Votre reçu")])
    }

    @Test("Le dernier mail, le premier non lu, un rang")
    func ranks() {
        #expect(ops("Dans Firefox, ouvre le dernier mail.") == [.openMail(1)])
        #expect(ops("Dans Firefox, ouvre le mail le plus récent.") == [.openMail(1)])
        #expect(ops("Dans Firefox, ouvre le premier mail non lu.") == [.openUnreadMail(1)])
        #expect(ops("Dans Chrome, ouvre le deuxième mail non lu.") == [.openUnreadMail(2)])
        #expect(ops("Dans Chrome, ouvre le mail non lu.") == [.openUnreadMail(1)])
        #expect(ops("Dans Firefox, ouvre le deuxième mail.") == [.openMail(2)])
        #expect(ops("Dans Firefox, ouvre le premier mail.") == [.openMail(1)])
    }

    @Test("Répondre avec un texte et préparer un nouveau message restent des brouillons")
    func drafts() {
        #expect(ops("Dans Firefox, réponds à ce mail : Merci, je regarde ça demain.") == [.replyWith("Merci, je regarde ça demain.")])
        #expect(ops("Dans Firefox, prépare un brouillon pour essai@example.com qui dit Bonjour, ceci est un essai et rien d'autre.")
                == [.compose(to: "essai@example.com", subject: "", body: "Bonjour, ceci est un essai et rien d'autre.")])
        #expect(ops("Dans Chrome, écris un mail à essai@example.com avec l'objet Réunion : On se voit lundi.")
                == [.compose(to: "essai@example.com", subject: "Réunion", body: "On se voit lundi.")])
        #expect(ops("Dans Chrome, rédige un brouillon pour Paul qui dit Je t'envoie le document demain.")
                == [.compose(to: "Paul", subject: "", body: "Je t'envoie le document demain.")])
        // une réponse seule ouvre l'éditeur, comme avant
        #expect(ops("Dans Firefox, réponds au mail.") == [.reply])
    }

    @Test("L'envoi, la suppression et le transfert restent refusés, même glissés dans une ouverture")
    func refusals() {
        for sentence in ["Dans Firefox, envoie un mail à essai@example.com.",
                         "Dans Firefox, supprime ce mail.",
                         "Dans Firefox, ouvre le mail de Google Agenda et envoie-le à essai@example.com.",
                         "Dans Chrome, ouvre le mail de LinkedIn et transfère-le à Paul."] {
            let result = ops(sentence)
            #expect(result?.contains { if case .unsupported = $0 { return true }; return false } == true, "\(sentence)")
            #expect(result?.contains { if case .openMailNamed = $0 { return true }; return false } != true, "\(sentence)")
        }
    }

    @Test("Une phrase Gmail non comprise dit quelles formes marchent")
    func helpfulRefusal() {
        guard case .unsupported(let message)? = ops("Dans Firefox, fais quelque chose avec le mail.")?.first else {
            Issue.record("refus attendu"); return
        }
        #expect(message.contains("ouvre le mail de"))
        #expect(message.contains("prépare un brouillon"))
    }

    @Test("Le rappel de contexte ne change pas les autres consignes")
    func contextOnlyWhenSaid() {
        #expect(ApplicationUtterance.dropContext("Dans Firefox, ouvre le mail de Google Agenda.") == "Dans Firefox, ouvre le mail de Google Agenda.")
        #expect(ApplicationUtterance.dropContext("Dans Chrome, clique sur Boîte de réception.") == "Dans Chrome, clique sur Boîte de réception.")
        #expect(ApplicationUtterance.dropContext("Dans Firefox, tu as ouvert Gmail et je veux que tu ouvres le mail Google Agenda.")
                == "Dans Firefox, je veux que tu ouvres le mail Google Agenda.")
    }

    // MARK: Lignes Gmail réelles (structure du 01/12) : la case porte tout le texte, le lien porte le sujet.

    private func gmail(_ controls: [DesktopControl], fragment: String = "inbox") -> DesktopScene {
        var web = DesktopControl(id: 99, role: "AXWebArea", label: "Gmail", value: "", actions: [], editable: false, enabled: true, frame: CGRect(x: 0, y: 0, width: 1200, height: 900))
        web.url = "https://mail.google.com/mail/u/0/#" + fragment
        return .init(revision: UUID(), bundleID: "org.mozilla.firefox", windowTitle: "Boîte de réception (3) - essai@example.com - Gmail",
                     controls: [web] + controls, windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900))
    }
    /// Comme Firefox et Chrome le 01/12 : ligne, case (même libellé que la ligne), étoile, importance, lien du sujet.
    private func row(_ id: Int, _ label: String, subject: String, y: Double) -> [DesktopControl] {
        let frame = CGRect(x: 20, y: y, width: 960, height: 40)
        let r = DesktopControl(id: id, role: "AXRow", label: label, value: "", actions: [], editable: false, enabled: true, frame: frame, collectionPath: ["369|AXTable|"])
        let box = DesktopControl(id: id + 1, role: "AXCheckBox", label: label, value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 36, y: y + 10, width: 20, height: 20), collectionPath: ["369|AXTable|"], parentPath: [id])
        let star = DesktopControl(id: id + 2, role: "AXButton", label: "Non suivi", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 66, y: y + 10, width: 20, height: 20), parentPath: [id])
        let important = DesktopControl(id: id + 3, role: "AXCheckBox", label: "Importance faible", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 96, y: y + 10, width: 20, height: 20), parentPath: [id])
        let link = DesktopControl(id: id + 4, role: "AXLink", label: subject + "\u{00A0}-\u{00A0}extrait du message", value: "", actions: ["AXPress"], editable: false, enabled: true, frame: CGRect(x: 326, y: y + 10, width: 550, height: 20), parentPath: [id, id + 5])
        return [r, box, star, important, link]
    }
    private var inbox: DesktopScene {
        gmail(row(10, "non lue, LinkedIn, Vous avez 1\u{00A0}nouveau message, 19:14, Découvrez qui", subject: "Vous avez 1 nouveau message", y: 100)
              + row(20, "non lue, Trello, Vos mises à jour, 17:37, Vous avez", subject: "Vos mises à jour", y: 140)
              + row(30, "Google Agenda, Notification : Réunion d'essai, 10:00, Rappel", subject: "Notification : Réunion d'essai", y: 180)
              + row(40, "non lue , Google Agenda , Invitation : Point mensuel , 09:00 , Invitation", subject: "Invitation : Point mensuel", y: 220)
              + row(50, "DHL Express Interna., Votre colis, 08:00, Suivi", subject: "Votre colis", y: 260))
    }

    @Test("Par son nom, le mail s'ouvre par le lien du sujet, jamais par la case")
    func namedRowUsesSubjectLink() throws {
        let s = inbox
        let found = try ApplicationMailResolver.row(named: "Google Agenda", scene: s)
        #expect(found.row.id == 30 && found.count == 2)
        let link = try ApplicationMailResolver.subjectLink(in: found.row, scene: s)
        #expect(link.role == "AXLink" && link.id == 34)
        #expect(ApplicationMailResolver.linkSubject(link) == "Notification : Réunion d'essai")
        #expect(try ApplicationMailResolver.row(named: "DHL", scene: s).row.id == 50)
        #expect(try ApplicationMailResolver.row(named: "linkedin", scene: s).row.id == 10)
        // l'expéditeur passe avant un mot du sujet ou de l'extrait
        #expect(try ApplicationMailResolver.row(named: "Trello", scene: s).row.id == 20)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.row(named: "Personne Inconnue", scene: s) }
        // « Google » seul ne désigne pas « Google Agenda » : tous les mots dits doivent y être
        #expect(ApplicationMailResolver.score(s.controls.first { $0.id == 10 }!, name: "Google Agenda") == 0)
    }

    @Test("Un mail chargé mais plus bas que l'écran s'ouvre aussi ; un mail à l'écran passe avant")
    func offscreenRow() throws {
        let below = gmail(row(10, "non lue, LinkedIn, Sujet, 19:14, extrait", subject: "Sujet", y: 100)
                          + row(60, "Google Agenda, Notification : hors écran, 10:00, Rappel", subject: "Notification : hors écran", y: 950))
        let found = try ApplicationMailResolver.row(named: "Google Agenda", scene: below)
        #expect(found.row.id == 60 && found.offscreen)
        #expect(try ApplicationMailResolver.row(named: "LinkedIn", scene: below).offscreen == false)
        #expect(try ApplicationMailResolver.inboxRows(below).map(\.id) == [10])
    }

    @Test("Le premier non lu suit l'ordre visible, séparateurs de Chrome compris")
    func unread() throws {
        let s = inbox
        #expect(try ApplicationMailResolver.unreadRow(1, scene: s).id == 10)
        #expect(try ApplicationMailResolver.unreadRow(3, scene: s).id == 40)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.unreadRow(4, scene: s) }
    }

    @Test("Ana, 01/12 : dans la scène, la ligne d'un mail sort en « mail », plus en « case » à cocher")
    @MainActor func sceneShowsMailRows() {
        let compact = CompactScene.build(inbox, app: .firefox)
        let mails = compact.entries.filter { $0.role == "mail" }
        #expect(mails.count == 5)
        #expect(mails.first?.name == "LinkedIn — Vous avez 1\u{00A0}nouveau message" || mails.first?.name == "LinkedIn — Vous avez 1 nouveau message")
        #expect(mails.first?.states.contains("non lu") == true)
        #expect(!mails.contains { $0.states.contains("non coché") || $0.states.contains("coché") })
        #expect(mails.allSatisfy { $0.line.contains(" mail « ") && !$0.line.contains("case") })
        // l'importance reste une vraie case
        #expect(compact.entries.contains { $0.role == "case" && $0.name == "Importance faible" })
        // act sur la ligne passe le libellé entier : il désigne bien ce mail et lui seul
        let third = mails[2]
        #expect((try? ApplicationMailResolver.row(named: third.label, scene: inbox))?.row.id == 30)
    }

    @Test("Ana, 01/12 : error porte la vraie cause, advice le conseil, reason reste « effect_uncertain » pour une pause")
    @MainActor func realCauseInError() {
        let paused: [String: AssistantJSON] = ["state": .string("requiresReview"),
            "error": .string("L'effet de « Firefox : préparer un brouillon » reste incertain. Vérifie cette étape à l'écran."),
            "sequence": .object(["failure": .string("Gmail n'a pas ouvert la fenêtre Nouveau message.")])]
        let out = AssistantCoordinator.withCause(paused)
        #expect(out["error"]?.string == "Gmail n'a pas ouvert la fenêtre Nouveau message.")
        #expect(out["advice"]?.string?.contains("reste incertain") == true)
        #expect(out["reason"]?.string == "effect_uncertain")
        let failed: [String: AssistantJSON] = ["state": .string("failed"),
            "sequence": .object(["failure": .string("Je ne vois aucun mail de « X » dans la liste. Aucun clic effectué.")])]
        #expect(AssistantCoordinator.withCause(failed)["error"]?.string?.hasPrefix("Je ne vois aucun mail") == true)
        #expect(AssistantCoordinator.withCause(["state": .string("completed")])["error"] == nil)
    }

    @Test("Preuve d'ouverture : adresse du message et liste disparue ; une case cochée n'est pas une ouverture")
    func openedProof() throws {
        let rowControl = inbox.controls.first { $0.id == 30 }!
        #expect(!ApplicationMailResolver.conversationOpened(inbox, row: rowControl))
        // case cochée : la liste reste là, l'adresse ne change pas
        #expect(!ApplicationMailResolver.conversationOpened(gmail(row(30, rowControl.label, subject: "x", y: 180)), row: rowControl))
        let heading = DesktopControl(id: 1, role: "AXHeading", label: "Notification : Réunion d'essai", value: "", actions: [], editable: false, enabled: true)
        #expect(ApplicationMailResolver.conversationOpened(gmail([heading], fragment: "inbox/FMfcgzQZTest"), row: rowControl))
        #expect(!ApplicationMailResolver.conversationOpened(gmail([heading], fragment: "search/agenda"), row: rowControl))
    }
}

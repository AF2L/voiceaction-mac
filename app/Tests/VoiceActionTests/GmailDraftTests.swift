import Foundation
import Testing
@testable import VoiceAction

/// Alex, 01/12 : « on était même capable d'écrire des brouillons ». Nouveau message et réponse préparés en
/// brouillon dans Gmail, jamais envoyés. Structure de la fenêtre « Nouveau message » relevée sur le vrai Gmail
/// (Firefox et Chrome, 01/12) ; adresses et textes d'essai.
@Suite("Gmail : brouillons (nouveau message, réponse), sans envoi")
struct GmailDraftTests {
    private func gmail(_ controls: [DesktopControl], fragment: String = "inbox?compose=new", focus: Int? = nil) -> DesktopScene {
        var web = DesktopControl(id: 99, role: "AXWebArea", label: "Gmail", value: "", actions: [], editable: false, enabled: true, frame: CGRect(x: 0, y: 0, width: 1200, height: 900))
        web.url = "https://mail.google.com/mail/u/0/#" + fragment
        return .init(revision: UUID(), bundleID: "org.mozilla.firefox", windowTitle: "Boîte de réception - essai@example.com - Gmail",
                     controls: [web] + controls, windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 900), focusedControlID: focus)
    }
    private func field(_ id: Int, _ role: String, _ label: String, value: String = "", enabled: Bool = true) -> DesktopControl {
        .init(id: id, role: role, label: label, value: value, actions: ["AXPress"], editable: true, enabled: enabled, parentPath: [2])
    }
    private var search: DesktopControl { field(74, "AXTextField", "Rechercher dans les messages") }
    private var subject: DesktopControl { field(70, "AXTextField", "Objet") }
    private var body: DesktopControl { field(85, "AXTextArea", "Corps du message", value: "\n") }

    @Test("Nouveau message : destinataire par son nom (Firefox) ou par le focus, objet et corps reconnus")
    func composeFields() throws {
        let named = gmail([field(1, "AXComboBox", "Destinataires"), subject, body, search], focus: 1)
        let fields = try ApplicationMailResolver.composeFields(named)
        #expect(fields.to?.id == 1 && fields.subject?.id == 70 && fields.body.id == 85)
        // champ du destinataire sans nom : c'est le champ actif à l'ouverture du message
        let focused = gmail([field(5, "AXTextField", ""), subject, body, search], focus: 5)
        #expect(try ApplicationMailResolver.composeFields(focused).to?.id == 5)
        // le champ de recherche de Gmail n'est jamais pris pour le destinataire
        let wrong = gmail([subject, body, search], focus: 74)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.composeFields(wrong) }
        // une fois l'adresse saisie, le champ « À » n'est plus exigé
        #expect(try ApplicationMailResolver.composeFields(wrong, needsRecipient: false).body.id == 85)
        // sans corps de message, ce n'est pas un nouveau message
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.composeFields(gmail([subject, search]), needsRecipient: false) }
    }

    @Test("Le bouton Nouveau message est unique ; Envoyer n'est jamais une cible")
    func composeButton() throws {
        let button = DesktopControl(id: 113, role: "AXButton", label: "Nouveau message", value: "", actions: ["AXPress"], editable: false, enabled: true)
        let other = DesktopControl(id: 175, role: "AXButton", label: "Nouveau libellé", value: "", actions: ["AXPress"], editable: false, enabled: true)
        #expect(try ApplicationMailResolver.composeButton(gmail([button, other], fragment: "inbox")).id == 113)
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.composeButton(gmail([other], fragment: "inbox")) }
        #expect(ApplicationTargetResolver.protected("Envoyer"))
        #expect(ApplicationTargetResolver.protected("Send"))
    }

    @Test("Le destinataire est prouvé par son étiquette dans le message, pas par une ligne de mail")
    func recipientProof() {
        let chip = DesktopControl(id: 34, role: "AXStaticText", label: "", value: "essai@example.com", actions: [], editable: false, enabled: true, parentPath: [2])
        #expect(ApplicationMailResolver.recipientShown("essai@example.com", scene: gmail([chip, subject, body])))
        let row = DesktopControl(id: 300, role: "AXRow", label: "essai@example.com, Sujet, 10:00, extrait", value: "", actions: [], editable: false, enabled: true)
        #expect(!ApplicationMailResolver.recipientShown("essai@example.com", scene: gmail([row, subject, body])))
        #expect(!ApplicationMailResolver.recipientShown("essai@example.com", scene: gmail([subject, body])))
    }

    @Test("Un nouveau message ouvert ne cache ni la réception ni l'ouverture d'un mail")
    func composeOpenKeepsInbox() throws {
        func row(_ id: Int, _ label: String, y: Double, table: String) -> DesktopControl {
            .init(id: id, role: "AXRow", label: label, value: "", actions: [], editable: false, enabled: true,
                  frame: CGRect(x: 20, y: y, width: 900, height: 40), collectionPath: [table])
        }
        let mails = [row(10, "non lue, LinkedIn, Sujet un, 19:14, extrait", y: 100, table: "369|AXTable|"),
                     row(20, "Trello, Sujet deux, 17:37, extrait", y: 140, table: "369|AXTable|")]
        let layout = [row(500, "Mise en page du message", y: 500, table: "480|AXTable|")]
        let s = gmail(mails + layout + [subject, body])
        #expect(ApplicationMailResolver.gmailInbox(s))
        #expect(try ApplicationMailResolver.inboxRows(s).map(\.id) == [10, 20])
        // deux listes de même taille : on ne devine pas
        #expect(throws: ApplicationActionError.self) { try ApplicationMailResolver.inboxRows(gmail([mails[0]] + layout)) }
        // l'adresse d'un mail ouvert reste reconnue avec « ?compose=… »
        #expect(ApplicationMailResolver.conversationOpened(gmail([subject, body], fragment: "inbox/FMfcgzQZTest?compose=new"), row: mails[0]))
        #expect(!ApplicationMailResolver.conversationOpened(s, row: mails[0]))
    }

    @Test("Ana, 01/12 : la scène rend la valeur d'un champ seulement si on la demande")
    @MainActor func sceneFieldValues() {
        var name = field(70, "AXTextField", "Objet", value: "Réunion d'essai")
        name.frame = CGRect(x: 10, y: 10, width: 300, height: 20)
        let scene = gmail([name])
        #expect(CompactScene.build(scene, app: .firefox, includeValues: true).entries.first { $0.name == "Objet" }?.value == "Réunion d'essai")
        #expect(CompactScene.build(scene, app: .firefox).entries.first { $0.name == "Objet" }?.value == nil)
        #expect(CompactScene.build(scene, app: .firefox).entries.first { $0.name == "Objet" }?.states.contains("rempli") == true)
    }

    private func ops(_ text: String) -> [ApplicationOperation]? { ApplicationCommandParser.plan(text, current: nil)?.map(\.operation) }

    @Test("Phrases de brouillon : destinataire, objet, texte gardé entier ; l'ancienne dictée marche toujours")
    func draftSentences() {
        #expect(ops("Dans Firefox, prépare un brouillon pour essai@example.com qui dit Bonjour, on se voit lundi et mardi puis on décide.")
                == [.compose(to: "essai@example.com", subject: "", body: "Bonjour, on se voit lundi et mardi puis on décide.")])
        #expect(ops("Dans Chrome, prépare un mail pour essai@example.com, objet Devis, qui dit Voici le devis.")
                == [.compose(to: "essai@example.com", subject: "Devis", body: "Voici le devis.")])
        #expect(ops("Dans Firefox, tu peux préparer un brouillon pour essai@example.com qui dit Merci pour tout ?")
                == [.compose(to: "essai@example.com", subject: "", body: "Merci pour tout ?")])
        #expect(ops("Dans Firefox, réponds à ce mail : Merci, je regarde ça demain et je te redis.")
                == [.replyWith("Merci, je regarde ça demain et je te redis.")])
        #expect(ops("Dans Firefox, réponds au message : D'accord.") == [.replyWith("D'accord.")])
        #expect(ops("Dans Firefox, réponds en disant Merci beaucoup.") == [.replyWith("Merci beaucoup.")])
        // sans deux-points ni « en disant » : pas de texte deviné
        #expect(ops("Dans Firefox, réponds à tous les mails") != [.replyWith("à tous les mails")])
        #expect(ops("Dans Firefox, réponds à ce mail") == [.reply])
        // dictée dans le champ ouvert, comme avant
        #expect(ops("Dans Chrome, prépare un brouillon : Bonjour à tous.") == [.draft("Bonjour à tous.")])
        #expect(ops("Dans Chrome, écris Bonjour à tous.") == [.draft("Bonjour à tous.")])
    }

    @Test("Aucune phrase de brouillon n'envoie ; l'envoi demandé reste refusé")
    func neverSends() {
        for sentence in ["Dans Firefox, envoie un mail à essai@example.com qui dit Bonjour.",
                         "Dans Firefox, envoie le brouillon.",
                         "Dans Chrome, réponds à ce mail et envoie-le.",
                         "Dans Chrome, clique sur Envoyer."] {
            let plan = ApplicationCommandParser.plan(sentence, current: nil) ?? []
            let refused = plan.contains { if case .unsupported = $0.operation { return true }; return false }
            let clicksSend = plan.contains { if case .click(let label) = $0.operation { return ApplicationTargetResolver.protected(label) }; return false }
            #expect(refused || clicksSend, "\(sentence)")
            #expect(!plan.contains { if case .compose = $0.operation { return true }; return false }, "\(sentence)")
        }
        // les titres des nouveaux gestes disent « brouillon », jamais « envoyer »
        let titles = [ApplicationCommand(app: .firefox, operation: .compose(to: "essai@example.com", subject: "", body: "x")).title,
                      ApplicationCommand(app: .firefox, operation: .replyWith("x")).title]
        #expect(titles.allSatisfy { $0.contains("brouillon") && !$0.lowercased().contains("envoy") })
    }
}

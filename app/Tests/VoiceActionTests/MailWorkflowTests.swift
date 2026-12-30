//
//  MailWorkflowTests.swift
//  VoiceActionTests
//
//  Tests du parser d'intention e-mail : recipient + corps + flag d'envoi.
//  Le corps d'un message contient souvent des « et » — il ne doit JAMAIS
//  être découpé par le multi-étapes (d'où le playbook dédié).
//

import Testing
import Foundation
@testable import VoiceAction

@Suite("MailWorkflow — intention composer/send")
@MainActor
struct MailWorkflowTests {

    @Test("consigne complète avec envoi")
    func fullIntentWithSend() {
        let intent = MailWorkflowService.parseComposeIntent(
            "écris un mail pour alex@example.com disant hello ça va ? et envoie le direct"
        )
        #expect(intent != nil)
        #expect(intent?.recipient == "alex@example.com")
        #expect(intent?.body?.contains("hello") == true)
        #expect(intent?.shouldSend == true)
    }

    @Test("brouillon sans envoi")
    func draftOnly() {
        let intent = MailWorkflowService.parseComposeIntent(
            "écris un mail pour bob@test.fr disant coucou"
        )
        #expect(intent?.shouldSend == false)
        #expect(intent?.body == "coucou")
    }

    @Test("le « et » du corps n'est pas découpé")
    func bodyWithEt() {
        let intent = MailWorkflowService.parseComposeIntent(
            "écris un nouveau mail à alice@mail.com et lui disant hello et à demain et envoie"
        )
        #expect(intent?.recipient == "alice@mail.com")
        #expect(intent?.body?.contains("à demain") == true)
        #expect(intent?.shouldSend == true)
    }

    @Test("variantes verbales acceptées")
    func verbVariants() {
        #expect(MailWorkflowService.parseComposeIntent("compose un mail pour x@y.z disant salut") != nil)
        #expect(MailWorkflowService.parseComposeIntent("ouvre un nouveau mail pour x@y.z disant salut") != nil)
        #expect(MailWorkflowService.parseComposeIntent("nouveau mail pour x@y.z disant salut") != nil)
    }

    @Test("non-e-mails ignorés")
    func nonMailIgnored() {
        #expect(MailWorkflowService.parseComposeIntent("ouvre Mail") == nil)
        #expect(MailWorkflowService.parseComposeIntent("clique sur le bouton Envoyer") == nil)
        #expect(MailWorkflowService.parseComposeIntent("écris bonjour dans le champ") == nil)
    }

    @Test("adresses sans domaine tolérées (nom simple)")
    func plainName() {
        let intent = MailWorkflowService.parseComposeIntent(
            "écris un mail à Grégoire disant bonsoir"
        )
        #expect(intent?.recipient == "Grégoire")
    }

    // MARK: Génération AppleScript (bug 19/09 : segments collés sans \n)

    @Test("script générée : chaque tell a sa propre ligne")
    func scriptLinesAreSeparated() {
        let script = MailWorkflowService.appleScriptSource(
            recipient: "alex@example.com",
            body: "hello ça va ?"
        )
        let lines = script.components(separatedBy: "\n")
        // Aucune ligne ne doit contenir deux instructions (« tell » collé)
        for line in lines {
            let occurrences = line.components(separatedBy: "tell ").count - 1
            #expect(occurrences <= 1, "ligne avec plusieurs 'tell' : \(line)")
        }
        // Structure attendue
        #expect(script.hasPrefix("tell application \"Mail\"\n"))
        #expect(script.contains("make new outgoing message"))
        #expect(script.contains("alex@example.com"))
        #expect(script.contains("hello"))
        #expect(script.hasSuffix("\nend tell"))
    }

    @Test("script sans destinataire ni corps : visible seul, syntaxe valide")
    func scriptMinimal() {
        let script = MailWorkflowService.appleScriptSource(recipient: nil, body: nil)
        #expect(script.contains("{visible:true}"))
        #expect(script.hasSuffix("\nend tell"))
    }

    @Test("corps multi-lignes : linefeed encodé, pas de \\n brut dans le littéral")
    func scriptMultilineBody() {
        let script = MailWorkflowService.appleScriptSource(
            recipient: nil,
            body: "ligne 1\nligne 2"
        )
        #expect(script.contains("ligne 1\" & linefeed & \"ligne 2"))
    }
}

//
//  StepPlannerTests.swift
//  VoiceAction
//
//  Tests de la décomposition multi-étapes. La prudence du découpage est la
//  propriété critique : un fragment invalide = PAS de découpage.
//

import Testing
import Foundation
@testable import VoiceAction

@Suite("StepPlanner — décomposition multi-étapes")
struct StepPlannerTests {

    @Test("chaîne complète ouvre + clique est scindée en 2 étapes")
    func decomposesOpenAndClick() {
        let steps = StepPlanner.decompose("ouvre Notes et clique sur le bouton Nouvelle note")
        #expect(steps == ["ouvre Notes", "clique sur le bouton Nouvelle note"])
    }

    @Test("chaîne à 3 étapes avec « puis »")
    func decomposesThreeSteps() {
        let steps = StepPlanner.decompose("ouvre Safari, puis clique sur le champ de recherche et tape bonjour")
        #expect(steps == ["ouvre Safari", "clique sur le champ de recherche", "tape bonjour"])
    }

    @Test("consigne simple : aucun découpage")
    func keepsSimpleInstructionWhole() {
        #expect(StepPlanner.decompose("clique sur le bouton OK") == ["clique sur le bouton OK"])
        #expect(StepPlanner.decompose("ouvre Calculatrice") == ["ouvre Calculatrice"])
    }

    @Test("sécurité : « OK et Annuler » n'est PAS scindé (Annuler n'est pas un verbe d'action)")
    func doesNotSplitWhenSecondFragmentLacksVerb() {
        let steps = StepPlanner.decompose("clique sur le bouton OK et Annuler")
        #expect(steps.count == 1)
    }

    @Test("sécurité : fragment sans verbe → consigne entière en une étape")
    func doesNotSplitOnInvalidMiddleFragment() {
        // « safari » seul n'est pas une étape valide
        let steps = StepPlanner.decompose("ouvre Safari et le bouton bleu")
        #expect(steps.count == 1)
    }

    @Test("connecteur « et puis » prioritaire sur « et »")
    func longConnectorWins() {
        let steps = StepPlanner.decompose("ouvre Notes et puis clique sur OK")
        #expect(steps == ["ouvre Notes", "clique sur OK"])
    }

    @Test("verbes elidés reconnus (« vas-y » commence bien par un verbe)")
    func recognizesElidedVerbs() {
        #expect(StepPlanner.startsWithActionVerb("vas-y"))
        #expect(StepPlanner.startsWithActionVerb("ouvre-lui la fenêtre"))
        #expect(!StepPlanner.startsWithActionVerb("le bouton"))
    }

    @Test("chaîne vide ne plante pas")
    func handlesEmptyInput() {
        #expect(StepPlanner.decompose("   ") == [])
        #expect(StepPlanner.decompose("") == [])
    }

    // MARK: - Découpage « ouvre X sur Y » (site)

    @Test("ouvre X sur Y (site) → lancement + navigation")
    func openOnSiteSplitsIntoLaunchAndNavigate() {
        let steps = StepPlanner.decompose("ouvre Firefox sur Gmail")
        #expect(steps.count == 2)
        #expect(steps[0] == "ouvre Firefox")
        #expect(steps[1] == "va sur Gmail")
    }

    @Test("« clique sur le bouton OK » n'est jamais découpé comme un site")
    func openOnButtonDoesNotSplit() {
        let steps = StepPlanner.decompose("clique sur le bouton OK")
        #expect(steps.count == 1)
    }

    // MARK: - Navigation web

    @Test("alias Gmail résout vers mail.google.com")
    func gmailAliasResolvesToMailGoogle() async {
        let intent = await URLIntentService.parseNavigation("va sur Gmail")
        #expect(intent != nil)
        #expect(intent?.url.absoluteString == "https://mail.google.com")
    }

    @Test("schéma javascript rejeté")
    func javascriptSchemeRejected() async {
        #expect(URLIntentService.url(for: "javascript:alert(1)") == nil)
        #expect(await URLIntentService.parseNavigation("va sur javascript:alert(1)") == nil)
    }

    @Test("« ouvre example.com » traité comme un site")
    func openDotComTreatedAsSite() async {
        let intent = await URLIntentService.parseNavigation("ouvre example.com")
        #expect(intent != nil)
        #expect(intent?.url.absoluteString == "https://example.com")
    }

    // MARK: - Frappe clavier

    @Test("texte extrait des commandes de frappe")
    func typedTextExtractedFromCommand() {
        #expect(TypeExecutorService.parseTypedText("tape bonjour") == "bonjour")
        #expect(TypeExecutorService.parseTypedText("écris \"merci beaucoup\"") == "merci beaucoup")
        #expect(TypeExecutorService.parseTypedText("type hello world") == "hello world")
    }

    @Test("commandes non-frappe ignorées")
    func nonTypingCommandReturnsNil() {
        #expect(TypeExecutorService.parseTypedText("clique sur le bouton OK") == nil)
        #expect(TypeExecutorService.parseTypedText("ouvre Firefox") == nil)
    }

    // MARK: - Régression 19/09 : « ouvre Gmail » ne doit JAMAIS lancer Mail

    @Test("score : sous-mot interdit (gmail ≠ Mail), mot entier ok (chrome → Google Chrome)")
    func scoreWholeWordOnly() {
        #expect(AppLauncherService.score(name: "Mail", query: "gmail") == 0.0)
        #expect(AppLauncherService.score(name: "Google Chrome", query: "chrome") == 0.8)
        #expect(AppLauncherService.score(name: "Mail", query: "mail") == 1.0)
    }

    @Test("connecteurs « sur » et « avec » produisent 2 étapes avec navigation")
    func connectorsSplitBrowserAndSite() {
        #expect(StepPlanner.decompose("ouvre Firefox sur Gmail") == ["ouvre Firefox", "va sur Gmail"])
        #expect(StepPlanner.decompose("ouvre Chrome avec Gmail") == ["ouvre Chrome", "va sur Gmail"])
        #expect(StepPlanner.decompose("ouvre Notes") == ["ouvre Notes"]) // sans connecteur = 1 seule étape
    }
}

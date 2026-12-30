//
//  DynamicPageToleranceTests.swift
//  VoiceActionTests
//
//  Essai au micro du 16/10 : sur Drive/Gmail, « clique sur Récents » était refusé parce
//  que la page bouge en continu. La tolérance porte sur l'ÉTAT des boutons, jamais sur
//  leur identité ni leur position, ni sur l'état des cases et des champs.
//

import Testing
import Foundation
@testable import VoiceAction

private func control(_ role: String = "AXButton", label: String = "Récents", value: String = "",
                     selected: Bool = false, frame: CGRect = CGRect(x: 10, y: 200, width: 120, height: 32)) -> DesktopControl {
    var c = DesktopControl(id: 7, role: role, label: label, value: value, actions: ["AXPress"], editable: false, enabled: true)
    c.selected = selected
    c.frame = frame
    return c
}

@Test("Bouton : un changement de valeur ou de sélection garde la même cible")
func buttonStateChangeIsSameTarget() {
    #expect(DesktopRuntime.sameTarget(control(), control(value: "survol", selected: true)))
}

@Test("Bouton : un autre nom ou un autre cadre n'est plus la même cible")
func buttonIdentityAndGeometryStayStrict() {
    #expect(!DesktopRuntime.sameTarget(control(), control(label: "Partagés avec moi")))
    #expect(!DesktopRuntime.sameTarget(control(), control(frame: CGRect(x: 10, y: 240, width: 120, height: 32))))
}

@Test("Case à cocher et champ : tout changement d'état reste un refus")
func statefulControlsStayStrict() {
    #expect(!DesktopRuntime.sameTarget(control("AXCheckBox", value: "0"), control("AXCheckBox", value: "1")))
    #expect(!DesktopRuntime.sameTarget(control("AXTextField", value: ""), control("AXTextField", value: "brouillon")))
}

@Test("Seuls les refus levés avant l'envoi du clic sont rejouables")
@MainActor
func onlyPrePressRefusalsAreRetryable() {
    #expect(ApplicationMission.retryablePress(DesktopRuntimeError.changedTarget))
    #expect(ApplicationMission.retryablePress(ApplicationActionError.notExecuted("L'application ou le contrôle a changé : relire l'interface.")))
    #expect(!ApplicationMission.retryablePress(ApplicationActionError.noEvidence("Le clic a été tenté, mais son effet n'est pas observable.")))
    #expect(!ApplicationMission.retryablePress(ApplicationActionError.protectedAction))
}

// MARK: - Interface en anglais (16/10 : Gmail « Drafts » pour « clique sur brouillon »)

private func scene(_ labels: [String]) -> DesktopScene {
    let controls = labels.enumerated().map { DesktopControl(id: $0.offset + 1, role: "AXLink", label: $0.element, value: "", actions: ["AXPress"], editable: false, enabled: true) }
    return DesktopScene(revision: UUID(), bundleID: "com.google.Chrome", windowTitle: "Gmail", controls: controls)
}

@Test("« brouillon » trouve « Drafts » quand l'interface est en anglais")
func frenchNameFindsEnglishLabel() throws {
    let found = try ApplicationTargetResolver.namedCandidates("brouillon", scene: scene(["Inbox", "Starred", "Drafts", "Sent"]))
    #expect(found.map(\.label) == ["Drafts"])
    #expect(try ApplicationTargetResolver.namedCandidates("boîte de réception", scene: scene(["Inbox 12", "Drafts"])).map(\.label) == ["Inbox 12"])
}

@Test("Le nom français exact reste prioritaire sur la traduction")
func exactNameWinsOverTranslation() throws {
    #expect(try ApplicationTargetResolver.namedCandidates("brouillons", scene: scene(["Brouillons", "Drafts"])).map(\.label) == ["Brouillons"])
}

@Test("La traduction ne prend que des mots entiers")
func translationNeedsWholeWords() throws {
    #expect(try ApplicationTargetResolver.namedCandidates("corbeille", scene: scene(["Combine", "Bin"])).map(\.label) == ["Bin"])
    #expect(try ApplicationTargetResolver.namedCandidates("nouveau", scene: scene(["Newsletter"])).isEmpty)
}

// MARK: - Site sans application en cours (16/10 : « Ouvre Gmail… » juste après le lancement)

@Test("Un site sans application nommée ni en cours vise le navigateur par défaut")
func siteWithoutContextTargetsBrowser() throws {
    let commands = try #require(ApplicationCommandParser.plan("Ouvre Gmail et clique sur brouillon", current: nil))
    #expect(commands.map(\.app) == [.chrome, .chrome])
    guard case .navigate(let url) = commands[0].operation else { Issue.record("navigation attendue"); return }
    #expect(url.host == "mail.google.com")
    guard case .click(let label) = commands[1].operation else { Issue.record("clic attendu"); return }
    #expect(ApplicationTargetResolver.normalized(label) == "brouillon")
}

@Test("Sans site ni application, la consigne reste non reconnue")
func plainWordsWithoutContextStayUnparsed() {
    #expect(ApplicationCommandParser.plan("Clique sur brouillon", current: nil) == nil)
}

@Test("Redirection interne = même site ; autre hôte ou autre schéma = autre page")
func sameSiteRedirect() {
    #expect(ApplicationMission.sameSite("https://mail.google.com/", "https://mail.google.com/mail/u/0/#inbox"))
    #expect(!ApplicationMission.sameSite("https://mail.google.com/", "https://accounts.google.com/signin"))
    #expect(!ApplicationMission.sameSite("https://mail.google.com/", "http://mail.google.com/"))
    #expect(!ApplicationMission.sameSite(nil, "https://mail.google.com/"))
}

// MARK: - Voix courte (16/10 : « trop de texte, réduis à validé, action, erreur »)

@Test("La voix dit le verdict et l'objet, en quelques mots")
func spokenVerdictIsShort() {
    #expect(VoiceFeedbackService.brief("Vérifié : Mission terminée : 2/2 étapes vérifiées en 6.3 secondes. brouillon activé dans Chrome ; changement d'interface observé.") == "Fait, 2/2 étapes : brouillon dans Chrome.")
    #expect(VoiceFeedbackService.brief("Étape vérifiée : Page mail.google.com ouverte et adresse vérifiée dans Chrome.") == "Fait : Gmail ouvert.")
    #expect(VoiceFeedbackService.brief("L'effet de « Chrome : activer une box » reste incertain. Vérifie cette étape à l'écran et dis je valide si elle est faite.") == "À valider : une box.")
    #expect(VoiceFeedbackService.brief("Résultat validé. J'écoute ta prochaine demande.") == "Validé.")
    #expect(VoiceFeedbackService.brief("La page n'a pas pu être vérifiée dans Chrome. Tu peux dire reprends. [attendu drive.google.com, vu x]") == "Erreur : page non vérifiée dans Chrome.")
    #expect(VoiceFeedbackService.brief("Mission arrêtée. Tu peux dire reprends.") == "Arrêté. Dis reprends pour continuer.")
    #expect(VoiceFeedbackService.brief("Plusieurs contrôles correspondent. 1 : Continuer, en haut, à gauche; 2 : Continuer, en bas, à droite.") == "2 choix possibles. Lequel ? Dis le numéro, ou en haut, en bas.")
    #expect(VoiceFeedbackService.brief("Étape vérifiée : Recherche saisi et relu dans WhatsApp. Aucun envoi effectué.") == "Fait : texte saisi dans WhatsApp.")
}

@Test("Un contenu demandé est lu en entier")
func requestedContentIsRead() {
    #expect(VoiceFeedbackService.brief("Voici le brouillon : Bonjour Alex") == "Voici le brouillon : Bonjour Alex")
}

// MARK: - Bavardage et cible nue (16/10 23:11)

@Test("Une question n'est jamais exécutée, même avec « ouvrir » dedans")
func questionsAreNotCommands() {
    #expect(InstructionFilter.isQuestion("Parle-moi de tes consignes, dis-moi si t'arrives à ouvrir des trucs"))
    #expect(InstructionFilter.isQuestion("Est-ce que tu peux ouvrir Chrome ?"))
    #expect(!InstructionFilter.isQuestion("Ouvre Chrome et clique sur Récents"))
}

@Test("Lia, 28/11 : un ordre suivi d'un « ? » ajouté par la transcription reste une consigne")
func imperativeWithQuestionMark() {
    #expect(!InstructionFilter.isQuestion("Dans Firefox, recherche les horaires du loup ?"))
    #expect(!InstructionFilter.isQuestion("Recherche Grégoire dans WhatsApp ?"))
    #expect(!InstructionFilter.isQuestion("Dans WhatsApp, ouvre la discussion Test ?"))
    #expect(!InstructionFilter.isQuestion("Open Firefox?"))
    #expect(InstructionFilter.isQuestion("Quel temps fait-il ?"))
    #expect(InstructionFilter.isQuestion("Est-ce que tu peux ouvrir Chrome ?"))
    #expect(InstructionFilter.isQuestion("Dans Firefox, quelle page est ouverte ?"))
    // Alex, 01/12 : une demande polie « tu peux … ? » est une consigne ; « est-ce que tu peux … ? » reste une question
    #expect(!InstructionFilter.isQuestion("Tu peux ouvrir Chrome ?"))
    #expect(!InstructionFilter.isQuestion("Sur Firefox, tu peux m'ouvrir le mail de Trello s'il te plaît ?"))
    #expect(InstructionFilter.isQuestion("Tu peux me dire quelle heure il est ?"))
}

@Test("« Ouvre Gmail et Inbox » : un nom nu après « et » devient un clic")
func bareTargetAfterEtBecomesClick() throws {
    #expect(ApplicationCommandParser.completedBareTarget("Ouvre Gmail et Inbox") == "Ouvre Gmail et clique sur Inbox")
    #expect(ApplicationCommandParser.completedBareTarget("Ouvre WhatsApp et Telegram") == "Ouvre WhatsApp et ouvre Telegram")
    #expect(ApplicationCommandParser.completedBareTarget("Ouvre Gmail et clique sur Brouillons") == nil)
    let commands = try #require(ApplicationCommandParser.plan("Ouvre Gmail et Inbox", current: nil))
    #expect(commands.count == 2)
    guard case .click(let label) = commands[1].operation else { Issue.record("clic attendu"); return }
    #expect(label == "Inbox")
}

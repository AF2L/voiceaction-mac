//
//  AppLauncherServiceTests.swift
//  VoiceActionTests
//
//  Régression du crash du 19/09/2026 : « ouvre chrome » → SIGABRT
//  (Bundle(url:) sur URL Spotlight stale). Le matching doit trouver
//  Google Chrome depuis le filesystem sans jamais toucher à Bundle(url:).
//

import Testing
import Foundation
@testable import VoiceAction

// MARK: - Parser d'intention

@Test("parseOpenIntent extrait la cible des intentions d'ouverture")
func parseOpenIntent() {
    #expect(AppLauncherService.parseOpenIntent("ouvre chrome") == "chrome")
    #expect(AppLauncherService.parseOpenIntent("Ouvre Safari") == "Safari")
    #expect(AppLauncherService.parseOpenIntent("Ouvre-moi Safari") == "Safari")
    #expect(AppLauncherService.parseOpenIntent("lance Chrome") == "Chrome")
    #expect(AppLauncherService.parseOpenIntent("open Mail") == "Mail")
    #expect(AppLauncherService.parseOpenIntent("ouvre l'application Notes") == "Notes")
    #expect(AppLauncherService.parseOpenIntent("ouvre") == nil)
    #expect(AppLauncherService.parseOpenIntent("clique sur le bouton +") == nil)
    #expect(AppLauncherService.parseOpenIntent("ouvre Chrome et clique sur le bouton +") == "Chrome et clique sur le bouton +")
}

// MARK: - Parser d'intention de fermeture

@Test("parseCloseIntent extrait la cible des intentions de fermeture")
func parseCloseIntent() {
    #expect(AppLauncherService.parseCloseIntent("ferme Firefox") == "Firefox")
    #expect(AppLauncherService.parseCloseIntent("Fermer Chrome") == "Chrome")
    #expect(AppLauncherService.parseCloseIntent("quitte Firefox") == "Firefox")
    #expect(AppLauncherService.parseCloseIntent("quitter l'application Notes") == "Notes")
    #expect(AppLauncherService.parseCloseIntent("close Safari") == "Safari")
    #expect(AppLauncherService.parseCloseIntent("quit Notes") == "Notes")
    #expect(AppLauncherService.parseCloseIntent("ferme") == nil)
    #expect(AppLauncherService.parseCloseIntent("clique sur le bouton +") == nil)
    #expect(AppLauncherService.parseCloseIntent("ouvre Safari") == nil)
}

// MARK: - Score de matching

@Test("score : contient passe le seuil, exact vaut 1.0")
func score() {
    #expect(AppLauncherService.score(name: "Google Chrome", query: "chrome") == 0.8)
    #expect(AppLauncherService.score(name: "Chrome", query: "chrome") == 1.0)
    #expect(AppLauncherService.score(name: "Safari", query: "chrome") == 0.0)
    #expect(AppLauncherService.score(name: "Google Chrome", query: "chrome") >= AppLauncherService.confidenceThreshold)
}

// MARK: - Matching réel (filesystem, jamais de lancement)

@Test("bestMatch trouve Google Chrome pour « chrome » sans crash")
func bestMatchChrome() async {
    guard FileManager.default.fileExists(atPath: "/Applications/Google Chrome.app") else {
        return // machine sans Chrome : rien à prouver ici
    }
    let service = AppLauncherService()
    let match = await service.bestMatch(for: "chrome")
    #expect(match != nil)
    #expect(match?.name == "Google Chrome")
    #expect(match?.bundleURL.path.hasSuffix("Google Chrome.app") == true)
}

@Test("bestMatch retourne nil sous le seuil de confiance")
func bestMatchUnknown() async {
    let service = AppLauncherService()
    let match = await service.bestMatch(for: "application inexistante xyz123")
    #expect(match == nil)
}

//
//  ChainAndSearchTests.swift
//  VoiceActionTests
//
//  Chaînes longues (« ouvre Chrome sur youtube, puis cherche X dans youtube,
//  et lance la vidéo numéro 3 »), recherche avec moteur en « dans », et
//  ordinal de vidéo. Les garde-fous existants sont re-vérifiés à chaque passe.
//

import Testing
import Foundation
@testable import VoiceAction

@Suite("Chaînes longues + recherche « dans » + vidéo ordinale")
struct ChainAndSearchTests {

    @Test("chaîne complète YouTube = 4 étapes")
    func fullYouTubeChain() {
        let steps = StepPlanner.decompose(
            "ouvre Chrome sur youtube, puis cherche amixem dans youtube, et lance la vidéo numéro 3"
        )
        #expect(steps == [
            "ouvre Chrome",
            "va sur youtube",
            "cherche amixem dans youtube",
            "lance la vidéo numéro 3",
        ])
    }

    @Test("« cherche X dans youtube » → moteur YouTube, requête épurée")
    func searchDansYoutube() {
        let intent = WebSearchService.parseSearch("cherche amixem dans youtube")
        #expect(intent?.engine == "youtube")
        #expect(intent?.query == "amixem")
        #expect(intent?.url.absoluteString.contains("search_query=amixem") == true)
    }

    @Test("« dans » hors moteur conserve la requête entière sur Google")
    func dansNonMoteur() {
        let intent = WebSearchService.parseSearch("cherche hotel dans le marais")
        #expect(intent?.engine == "google")
        #expect(intent?.query == "hotel dans le marais")
    }

    @Test("ordinal vidéo : chiffres, mots, formes courtes ; refus sinon")
    func ordinalVideo() {
        #expect(MediaOrdinalService.parseOrdinalVideo("lance la vidéo numéro 3") == 3)
        #expect(MediaOrdinalService.parseOrdinalVideo("joue la troisième vidéo") == 3)
        #expect(MediaOrdinalService.parseOrdinalVideo("play video 7") == 7)
        #expect(MediaOrdinalService.parseOrdinalVideo("lance la 2e vidéo") == 2)
        #expect(MediaOrdinalService.parseOrdinalVideo("lance la vidéo") == nil)
        // « numéro + mot » : la formulation naturelle (bug 19/09 — 14 s de
        // recherche d'app puis clic flou au lieu du fast path).
        #expect(MediaOrdinalService.parseOrdinalVideo("lance la vidéo numéro trois") == 3)
        #expect(MediaOrdinalService.parseOrdinalVideo("lance la vidéo numéro un") == 1)
        #expect(MediaOrdinalService.parseOrdinalVideo("lance la vidéo numéro quinze") == nil)
        #expect(MediaOrdinalService.parseOrdinalVideo("ouvre la calculatrice") == nil)
    }

    @Test("moteur hérité du contexte de chaîne")
    func inheritedEngineFromChainContext() {
        // « va sur YouTube » à l'étape précédente → « cherche Amixem » hérite YouTube
        let inherited = WebSearchService.parseSearch("cherche amixem", inheritedEngine: "YouTube")
        #expect(inherited?.engine == "youtube")
        #expect(inherited?.query == "amixem")
        // Un moteur explicite dans la consigne GAGNE toujours
        let explicit = WebSearchService.parseSearch("cherche amixem sur google", inheritedEngine: "YouTube")
        #expect(explicit?.engine == "google")
        // Hors chaîne (héritage nil) → Google par défaut
        let standalone = WebSearchService.parseSearch("cherche amixem")
        #expect(standalone?.engine == "google")
    }

    @Test("« dedans » en fin de consigne orale retiré de la requête")
    func trailingDedansStripped() {
        let intent = WebSearchService.parseSearch("cherche Amixem dedans", inheritedEngine: "YouTube")
        #expect(intent?.query == "Amixem")
        #expect(intent?.engine == "youtube")
        // « dans » mid-phrase non terminal : conservé
        let keep = WebSearchService.parseSearch("cherche hotel dans le marais")
        #expect(keep?.query == "hotel dans le marais")
    }

    @Test("les garde-fous existants tiennent toujours")
    func guardsHold() {
        #expect(StepPlanner.decompose("clique sur le bouton OK et Annuler").count == 1)
        #expect(StepPlanner.decompose("ouvre Firefox sur Gmail") == ["ouvre Firefox", "va sur Gmail"])
        #expect(StepPlanner.decompose("ouvre Notes et clique sur le bouton Nouvelle note").count == 2)
    }
}

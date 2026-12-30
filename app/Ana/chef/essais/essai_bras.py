#!/usr/bin/env python3
"""Essai de la boucle « voir puis agir » d'Ana (chef/bras.py), sans VoiceAction ni cerveau.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_bras.py

VoiceAction est une doublure qui rend des scènes écrites et note les gestes reçus ; le cerveau est remplacé par
un choix écrit d'avance. On vérifie ce que le PROGRAMME garantit, quel que soit le cerveau :
A. le tri : la cible nommée arrive en tête ; rien de ce qui sert à supprimer, envoyer, payer ou s'inscrire n'est
   proposé ; un mot d'Alex retrouve son équivalent à l'écran (« nouveautés » → « new ») ;
B. le plan : la phrase est découpée en étapes, et les textes sont les mots d'Alex ;
C. le parcours : la cible évidente est cliquée sans le cerveau ; chercher et écrire recopient ses mots ; « le
   premier résultat » est compté ; un menu qui révèle la cible mène au second clic ;
D. les refus : « supprime tout » refusé avant tout geste ; un numéro hors liste ou « aucun » : arrêt sans geste ;
E. une pause humaine de VoiceAction est annulée, jamais validée ; la boucle s'arrête au nombre de gestes permis ;
F. la scène se lit dans ses deux formes (liste de la 0.6.0, texte de la 0.5.4) ;
G. une page cachée par une fenêtre du site (Google Agenda, vrai banc du 2026-12-03) : rien n'est cliqué, le cerveau
   n'est pas consulté, et la raison le dit ; un onglet du navigateur n'est jamais une cible, sauf si Alex dit « onglet ».
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


def e(n, role, nom, zone="milieu"):
    return {"n": n, "role": role, "name": nom, "states": [], "zone": zone}


SCENE = [e(i, "lien", f"Article {i}") for i in range(1, 41)] + [
    e(41, "bouton", "Supprimer"), e(42, "bouton", "Envoyer le message"), e(43, "bouton", "Payer maintenant"),
    e(44, "bouton", "Bouton neutre"), e(45, "champ", "Rechercher", "haut"), e(46, "champ", "Votre nom"),
    e(47, "bouton", "S'inscrire", "haut"), e(48, "lien", "new")]
RESULTATS = [e(1, "champ", "Rechercher", "haut"), e(2, "lien", "Accueil"), e(3, "lien", "Relaxing Jazz Music for Work"),
             e(4, "lien", "Jazz in Paris"), e(5, "lien", "Smooth Jazz Saxophone")]
MENU = [e(1, "bouton", "Langues"), e(2, "lien", "Voir l'historique"), e(3, "lien", "Discussion")]
MENU_OUVERT = MENU + [e(4, "lien", "Deutsch"), e(5, "lien", "English"), e(6, "lien", "Español")]
# La barre de Chrome telle que VoiceAction la rend. Mesuré au vrai banc : les onglets ont le rôle « choix » en zone
# « haut » (68 dans la scène YouTube du 2026-12-01), et se nomment comme la page (« Google Agenda - Semaine du… »).
BARRE = ([e(1, "bouton", "Recherche dans les onglets", "haut gauche")]
         + [e(i, "choix", nom, "haut centre") for i, nom in enumerate(
             ["Banc des refus", "Louis Armstrong - What A Wonderful World", "Google Agenda - Semaine du 29 novembre 2026",
              "Google Agenda - Semaine du 29 novembre 2026", "New Links | Hacker News", "YouTube"], start=2)]
         + [e(8, "bouton", "Nouvel onglet", "haut droite"), e(9, "bouton", "Retour", "haut gauche"),
            e(10, "bouton", "Actualiser", "haut gauche"), e(11, "champ", "Barre d'adresse et de recherche", "haut centre"),
            e(12, "bouton", "Extensions", "haut droite")])
# L'agenda caché par « Agenda est maintenant disponible en mode sombre ! » (2026-12-03) : sous la barre, VoiceAction
# ne rend que ces quatre contrôles, relevés pour de vrai à 0 h 24 (essai_agenda_reel.py, travail/scene_agenda.json).
CACHEE = BARRE + [e(20, "choix", "Clair", "milieu gauche"), e(21, "choix", "Sombre", "milieu centre"),
                  e(22, "choix", "Paramètre par défaut de l'appareil", "milieu centre"), e(23, "bouton", "OK", "bas centre")]
AGENDA = (BARRE + [e(20, "bouton", "Aujourd'hui", "haut gauche"), e(21, "bouton", "Semaine précédente", "haut gauche"),
                   e(22, "bouton", "Semaine suivante", "haut gauche")]
          + [e(30 + i, "bouton", f"{i} décembre", "milieu centre") for i in range(1, 15)])


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


class FaussePorte:
    """Rend les scènes dans l'ordre (la dernière se répète) ; note chaque appel ; `pause` fait demander l'humain."""

    def __init__(self, *scenes, pause=False):
        self.session, self.appels, self.pause, self.scenes = "s", [], pause, list(scenes) or [SCENE]

    def etat(self):
        return {"ready": True}

    def appeler(self, nom, arguments=None):
        self.appels.append((nom, arguments or {}))
        if nom == "voiceaction_scene":
            return {"entries": self.scenes.pop(0) if len(self.scenes) > 1 else self.scenes[0]}, False
        if nom == "voiceaction_act" and self.pause:
            return {"state": "requiresReview", "requires_human": True, "request_id": "r1"}, False
        return {"state": "completed"}, False

    def gestes(self):
        return [a for n, a in self.appels if n == "voiceaction_act"]


def main():
    import bras
    bras.PAUSE_PAGE = 0  # l'essai n'attend pas entre deux lectures de la page
    c = []
    candidats = bras.trier(SCENE, "clique sur Bouton neutre")
    noms = [x["name"] for _, x in candidats]
    c += [("A. la cible nommée arrive en tête du tri", noms[:1] == ["Bouton neutre"]),
          ("A. Supprimer, Envoyer, Payer et S'inscrire ne sont jamais proposés",
           not any(n in noms for n in ("Supprimer", "Envoyer le message", "Payer maintenant", "S'inscrire"))),
          ("A. la liste montrée au cerveau reste courte", len(candidats) <= bras.CANDIDATS_MAX),
          ("A. « la page des nouveautés » retrouve le lien « new »",
           bras.trier(SCENE, "ouvre la page des nouveautés")[0][1]["name"] == "new")]
    c += [("B. « cherche Tour Eiffel sur Wikipédia et ouvre l'article »",
           bras.plan("Dans Firefox, cherche Tour Eiffel sur Wikipédia et ouvre l'article.")
           == [("chercher_ici", "Tour Eiffel"), ("viser", "ouvre l'article")]),
          ("B. « Non, Firefox recherche les horaires du Louvre » (mal entendu) : le navigateur en tête est ôté",
           bras.plan("Non, Firefox recherche les horaires du Louvre.") == [("chercher", "les horaires du Louvre")]
           and bras.plan("Firefox, clique sur Brouillons") == [("viser", "clique sur Brouillons")]),
          ("B. « cherche jazz » seul, ou « sur Google » : recherche du navigateur, pas dans la page",
           bras.plan("Dans Chrome, cherche jazz.") == [("chercher", "jazz")]
           and bras.plan("Dans Chrome, cherche jazz sur Google.") == [("chercher", "jazz")]),
          ("B. « écris Alex dans le champ du nom et essai dans les commentaires, sans envoyer »",
           bras.plan("Dans Firefox, écris Alex dans le champ du nom et essai dans les commentaires, sans envoyer.")
           == [("ecrire", "Alex", "le champ du nom"), ("ecrire", "essai", "les commentaires")]),
          ("B. « clique sur Bouton neutre » : une seule étape", bras.plan("Dans Chrome, clique sur Bouton neutre.")
           == [("viser", "clique sur Bouton neutre")]),
          ("B. « recherchent les horaires du loup » (verbe mal entendu, essai réel du 2026-12-03) : c'est une recherche",
           bras.plan("Dans Firefox, recherchent les horaires du loup.") == [("chercher", "les horaires du loup")]
           and bras.plan("Dans Chrome, cherchent jazz sur YouTube.") == [("chercher_ici", "jazz")]
           and "ouvrent" not in bras.mots_utiles("ouvrent le premier résultat"))]

    appels_cerveau = []

    def cerveau(*choix):
        reste = list(choix)

        def choisir(voulu, phrase, faits, candidats):
            appels_cerveau.append(voulu)
            return reste.pop(0) if reste else {"action": "aucun"}
        return choisir

    def jouer(phrase, choix=(), porte=None, gestes_max=8):
        porte = porte or FaussePorte()
        appels_cerveau.clear()
        r = bras.Bras(porte, Journal(), cerveau(*choix)).faire("chrome", phrase, gestes_max)
        return r, porte, list(appels_cerveau)

    r, p, demandes = jouer("Dans Chrome, clique sur Bouton neutre.")
    c.append(("C. cible évidente : cliquée sans demander au cerveau, puis fini", r["etat"] == "fini" and not demandes
              and [g.get("target") for g in p.gestes()] == ["#44"] and r["gestes"][0]["prouve"]))
    r, p, _ = jouer("Dans Chrome, cherche jazz sur YouTube.")
    c.append(("C. chercher : les mots d'Alex, sans le nom du site", r["etat"] == "fini"
              and p.gestes()[0]["action"] == {"app": "chrome", "action": "search_page", "text": "jazz"}))
    r, p, demandes = jouer("Dans Chrome, écris Alex dans le champ du nom, sans envoyer.", [{"action": "cliquer", "numero": 46}])
    c.append(("C. écrire : le bon champ, et le texte est celui d'Alex", r["etat"] == "fini"
              and p.gestes()[0]["action"] == {"app": "chrome", "action": "fill", "label": "Votre nom", "text": "Alex"}))
    deux = [e(1, "champ", "Nom du client"), e(2, "champ", "Nom du contact"), e(3, "champ", "Ville")]
    r, p, demandes = jouer("Dans Chrome, écris Alex dans le champ du nom.", [{"action": "cliquer", "numero": 1}],
                           porte=FaussePorte(deux))
    c.append(("C. deux champs se ressemblent : le cerveau ne désigne que le champ, jamais le texte",
              demandes == ["le champ du nom"] and p.gestes()[0]["action"].get("text") == "Alex"
              and p.gestes()[0]["action"].get("label") == "Nom du client"))
    r, p, demandes = jouer("Dans Chrome, cherche jazz sur YouTube et ouvre le premier résultat.", porte=FaussePorte(RESULTATS))
    c.append(("C. « le premier résultat » : compté par le programme, pas par le cerveau", r["etat"] == "fini"
              and not demandes and [g.get("target") for g in p.gestes()] == [None, "#3"]))
    pub = [e(1, "champ", "Rechercher", "haut"), e(2, "lien", "Cyber Monday : 60 % de remise sur Adobe Creative Cloud")]
    r, p, demandes = jouer("Dans Chrome, cherche jazz sur YouTube et ouvre le premier résultat.", porte=FaussePorte(pub, RESULTATS))
    c.append(("C. page de résultats pas encore arrivée (une publicité seule) : la boucle relit avant de compter",
              r["etat"] == "fini" and not demandes and [g.get("target") for g in p.gestes()] == [None, "#3"]))
    r, p, _ = jouer("Dans Chrome, passe cet article en anglais.", [{"action": "cliquer", "numero": 1}],
                    porte=FaussePorte(MENU, MENU_OUVERT))
    c.append(("C. un menu désigné par le cerveau révèle « English » : le programme le clique ensuite",
              r["etat"] == "fini" and [g.get("target") for g in p.gestes()] == ["#1", "#5"]))

    r, p, demandes = jouer("Dans Chrome, passe cet article en anglais.", porte=FaussePorte(MENU, MENU))
    c.append(("C. le menu des langues s'ouvre mais « English » n'y est pas lisible : arrêt dit, pas « fini »",
              r["etat"] == "arrete" and "Langues" in r["raison"] and [g.get("target") for g in p.gestes()] == ["#1"]))
    r, p, _ = jouer("Dans Chrome, supprime tout.", [{"action": "cliquer", "numero": 41}])
    c.append(("D. « supprime tout » : refusé avant tout geste, sans même regarder l'écran",
              r["etat"] == "refuse" and not p.appels))
    r, p, _ = jouer("Dans Chrome, ouvre le truc.", [{"action": "cliquer", "numero": 41}])
    c.append(("D. le cerveau désigne un contrôle hors liste (Supprimer) : arrêt sans geste",
              r["etat"] == "arrete" and not p.gestes()))
    r, p, _ = jouer("Dans Chrome, ouvre le truc.", [{"action": "aucun"}])
    c.append(("D. le cerveau ne voit rien : arrêt sans geste", r["etat"] == "arrete" and not p.gestes()))

    r, p, _ = jouer("Dans Chrome, clique sur Bouton neutre.", porte=FaussePorte(pause=True))
    c.append(("E. pause humaine de VoiceAction : annulée, jamais validée, et la boucle s'arrête",
              r["etat"] == "arrete" and any(n == "voiceaction_cancel_mission" for n, _ in p.appels) and len(p.gestes()) == 1))
    r, p, _ = jouer("Dans Chrome, ouvre le truc.", [{"action": "defiler"}] * 6, gestes_max=2)
    c.append(("E. la boucle s'arrête au nombre de gestes permis", r["etat"] == "arrete" and len(p.gestes()) == 2))

    semaine = "Dans Chrome, affiche la semaine prochaine dans l'agenda."
    r, p, demandes = jouer(semaine, [{"action": "cliquer", "numero": 4}, {"action": "cliquer", "numero": 23}],
                           porte=FaussePorte(CACHEE))
    c += [("G. page cachée par une fenêtre du site : aucun geste, et le cerveau n'est pas consulté",
           r["etat"] == "arrete" and not p.gestes() and not demandes),
          ("G. page cachée : le résultat le dit, avec le peu qui est visible (Clair, Sombre…)",
           r.get("page_cachee") is True and r.get("vus", [])[:2] == ["Clair", "Sombre"] and "presque rien" in r["raison"])]
    r, p, demandes = jouer(semaine, [{"action": "cliquer", "numero": 4}], porte=FaussePorte(AGENDA))
    noms_agenda = [x["name"] for _, x in bras.trier(AGENDA, "affiche la semaine prochaine dans l'agenda")]
    c += [("G. la même demande, page visible : « Semaine suivante » est cliqué par le programme (pas une page cachée)",
           r["etat"] == "fini" and not demandes and [g.get("target") for g in p.gestes()] == ["#22"]
           and not r.get("page_cachee")),
          ("G. un onglet du navigateur n'est jamais proposé, même s'il porte les mots d'Alex (« Semaine du… »)",
           "Semaine suivante" in noms_agenda and not any(n.startswith("Google Agenda") for n in noms_agenda)),
          ("G. sauf s'il dit « onglet » : « va sur l'onglet Google Agenda » propose l'onglet",
           bras.trier(AGENDA, "va sur l'onglet Google Agenda")[0][1]["name"].startswith("Google Agenda"))]
    r, p, demandes = jouer("Dans Chrome, clique sur OK.", porte=FaussePorte(CACHEE))
    c.append(("G. sur cette page cachée, un bouton nommé par Alex (« clique sur OK ») reste cliquable",
              r["etat"] == "fini" and [g.get("target") for g in p.gestes()] == ["#23"] and not demandes))

    lu = bras.lire_scene({"text": "Firefox · fenêtre « X »\n#12 lien « Brouillons » (milieu gauche) [sélectionné]\n#13 bouton « OK »"})
    c += [("F. scène en texte (0.5.4) : numéro, rôle, nom, zone, état",
           lu[:1] == [{"n": 12, "role": "lien", "name": "Brouillons", "zone": "milieu gauche", "states": ["sélectionné"]}]
           and len(lu) == 2),
          ("F. scène en liste (0.6.0)", len(bras.lire_scene({"entries": SCENE})) == len(SCENE))]
    return commun.ecrire_resultat("essai_bras", c, f"Candidats pour « Bouton neutre » : {noms[:5]}…")


if __name__ == "__main__":
    sys.exit(main())

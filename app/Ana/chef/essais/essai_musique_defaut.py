#!/usr/bin/env python3
"""Essai : la musique n'est plus le geste par défaut du petit cerveau (chef/outils.py), sans Spotify ni cerveau.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_musique_defaut.py

Essai d'Alex à la vraie voix, le 2026-12-02 à 16 h 13 : trois mauvais gestes passaient par la musique.
- « On reprend la vidéo. » → Spotify est reparti au lieu de la vidéo ;
- « Tricks sur Bouillon. » (il disait « Clique sur Brouillons »), 33 secondes après une pause de musique → Spotify a
  joué « Bouillon » ;
- « Met la musique en positif. » (il disait « en pause ») → volume monté à 84 %.
Spotify est une doublure qui note les gestes reçus ; les gestes « proposés par le cerveau » sont écrits d'avance.
A. Le menu : une phrase qui dit « vidéo » sans nommer la musique n'a pas l'outil de musique ; après une recherche de
   nom, un nom dit seul le garde trois minutes (« Måneskin pour voir si ça marche ») ; une pause referme cette fenêtre.
B. La garde : même proposé par le cerveau, un geste de musique qui ne va pas avec la phrase n'est pas fait, et Ana fait
   répéter ; monter ou baisser le volume exige un mot de volume.
C. Les demandes ordinaires passent toujours.
Limite connue, écrite dans les contrôles : juste après une recherche de musique, un nom mal entendu peut encore être cherché.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


def main():
    import outils
    from outils import Boite, Minuteurs, Tour

    recus = []

    def neuve():
        boite = Boite(Journal(), Minuteurs(Journal(), lambda *_: None))
        boite.outils["musique"].faire = lambda a: recus.append((a.get("action"), a.get("recherche", ""))) or {
            "action": a.get("action"), "etat": "playing", "volume": "50"}
        return boite

    def montre(boite, phrase):
        return "musique" in [o["function"]["name"] for o in boite.schemas(entendu=phrase)]

    def proposer(boite, phrase, tour=None, **geste):
        recus.clear()
        r = boite.executer("musique", geste, tour or Tour(entendu=phrase))
        return r, list(recus)


    c = []
    # A. Le menu
    boite = neuve()
    videos = ["On reprend la vidéo.", "Arrête la vidéo.", "Reprends la vidéo.", "Mets la vidéo en pause.",
              "Remets la vidéo YouTube.", "Joue la vidéo suivante."]
    musiques = ["Reprends la musique.", "Mets pause.", "Mets du Daft Punk.", "Joue la chanson de la vidéo.",
                "Mets la musique de la vidéo.", "Monte le son.", "Suivant."]
    c += [("A. une phrase qui dit « vidéo » sans nommer la musique : l'outil de musique n'est pas montré"
           + f" — montré pour : {[p for p in videos if montre(boite, p)]}", not any(montre(boite, p) for p in videos)),
          ("A. une phrase de musique le montre toujours, même avec le mot « vidéo » à côté de « musique » ou « chanson »"
           + f" — caché pour : {[p for p in musiques if not montre(boite, p)]}", all(montre(boite, p) for p in musiques)),
          ("A. sans musique avant, « Tricks sur Bouillon. » et « Måneskin pour voir si ça marche. » ne le montrent pas",
           not montre(boite, "Tricks sur Bouillon.") and not montre(boite, "Måneskin pour voir si ça marche."))]
    r, _ = proposer(boite, "Mets du Daft Punk.", action="jouer_artiste", recherche="Daft Punk")
    c.append(("A. après « Mets du Daft Punk. », « Måneskin pour voir si ça marche. » montre la musique (comme avant)",
              r.sorte == "fait" and montre(boite, "Måneskin pour voir si ça marche.")))
    r, _ = proposer(boite, "Mets la musique en pause.", action="pause")
    c.append(("A. puis une pause de musique : « Tricks sur Bouillon. » ne montre plus la musique (le cas de 16 h 18)",
              r.sorte == "fait" and not montre(boite, "Tricks sur Bouillon.")
              and not montre(boite, "Måneskin pour voir si ça marche.")))
    outils.MUSIQUE_RECENTE, garde = -1, outils.MUSIQUE_RECENTE
    proposer(boite, "Mets du Daft Punk.", action="jouer_artiste", recherche="Daft Punk")
    c.append(("A. la fenêtre passée (trois minutes), un nom dit seul ne montre plus la musique",
              not montre(boite, "Måneskin pour voir si ça marche.")))
    outils.MUSIQUE_RECENTE = garde

    # B. La garde
    boite = neuve()
    r, g = proposer(boite, "Met la musique en positif.", action="volume_plus")
    c.append(("B. « Met la musique en positif. » + volume monté proposé : rien n'est fait, Ana fait répéter",
              r.sorte == "refus" and not g and r.phrase == outils.PAS_COMPRIS))
    r, g = proposer(boite, "On reprend la vidéo.", action="reprendre")
    c.append(("B. « On reprend la vidéo. » + reprise de la musique proposée : rien n'est fait", r.sorte == "refus" and not g))
    proposer(boite, "Mets du Daft Punk.", action="jouer_artiste", recherche="Daft Punk")
    hasard = [proposer(boite, "Tricks sur Bouillon.", action=a) for a in ("pause", "reprendre", "suivant", "volume_plus", "quoi")]
    tour = Tour(entendu="Måneskin pour voir si ça marche.")
    r1, g1 = proposer(boite, tour.entendu, tour, action="reprendre")
    r2, g2 = proposer(boite, tour.entendu, tour, action="rechercher", recherche="Måneskin")
    proposer(boite, "Mets du Daft Punk.", action="jouer_artiste", recherche="Daft Punk")
    r, g = proposer(boite, "Tricks sur Bouillon.", action="rechercher", recherche="Bouillon")
    c += [("B. juste après une recherche, « Tricks sur Bouillon. » + pause, reprise, suivant, volume ou « quoi » : rien "
           "n'est fait, Ana fait répéter", all(x.sorte == "refus" and not y and x.phrase == outils.PAS_COMPRIS for x, y in hasard)),
          ("B. « Måneskin pour voir si ça marche. » + « reprendre » (4 fois sur 20 avec le vrai cerveau) : pas de reprise de "
           "l'ancienne musique, Ana fait répéter ; avec la recherche de Måneskin, la musique part",
           r1.sorte == "refus" and not g1 and r2.sorte == "fait" and g2 == [("rechercher", "Måneskin")]),
          ("B. LIMITE CONNUE : juste après une recherche, « Tricks sur Bouillon. » + recherche de « Bouillon » passe encore",
           r.sorte == "fait" and g == [("rechercher", "Bouillon")]),
          ("B. chaque geste écarté est noté au journal avec sa raison",
           sum(1 for e in boite.journal.evenements if e["type"] == "outil_refuse" and e["nom"] == "musique") == 8)]

    # C. Les demandes ordinaires
    boite = neuve()
    ordinaires = [("Monte le son.", "volume_plus"), ("Moins fort.", "volume_moins"), ("Baisse un peu la musique.", "volume_moins"),
                  ("Mets la musique plus fort.", "volume_plus"), ("Un peu moins fort.", "volume_moins"),
                  ("Mets la musique à fond.", "volume_plus"), ("Mets pause.", "pause"), ("Mets la musique en pause.", "pause"),
                  ("Reprends la musique.", "reprendre"), ("Suivant.", "suivant"), ("Qu'est-ce qui joue ?", "quoi"),
                  ("Arrête la musique.", "pause")]
    rates = [p for p, a in ordinaires if proposer(boite, p, action=a)[0].sorte != "fait"]
    r, g = proposer(boite, "Mets du Måneskin.", action="jouer_artiste", recherche="Måneskin")
    c += [(f"C. {len(ordinaires)} demandes ordinaires (volume, pause, reprise, suivant) passent" + (f" — refusées : {rates}" if rates else ""),
           not rates),
          ("C. « Mets du Måneskin. » passe, avec le nom", r.sorte == "fait" and g == [("jouer_artiste", "Måneskin")])]
    return commun.ecrire_resultat("essai_musique_defaut", c, "Pas essayé ici : ce que choisit le vrai cerveau (épreuve d'aiguillage).")


if __name__ == "__main__":
    sys.exit(main())

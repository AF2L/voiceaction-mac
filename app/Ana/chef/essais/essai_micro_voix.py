#!/usr/bin/env python3
"""Essai : « coupe le micro » à la voix (route directe de chef/carnet.py), sans le Mac ni le vrai micro.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_micro_voix.py

Bug dicté par Alex le 2026-12-02 : « si je lui dis "coupe le micro", elle doit être capable de le couper ». Le vrai
geste (lia.py, session écran) est remplacé par une doublure posée dans boite.gestes["micro"]. Les phrases viennent des
mesures de la session écran et du journal.
1. sept façons de le demander coupent le micro (le geste reçoit False), et Ana dit comment le rallumer ;
2. sept phrases qui parlent du micro sans le demander ne font rien, dont la dictée d'Alex de 12 h 18 ;
3. sans mot de réveil (pas de geste posé), Ana dit qu'elle ne peut pas, sans prétendre l'avoir coupé.
L'essai de la voix jusqu'au menu est dans essai_fond (session écran), à jouer Ana fermée.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))

COUPENT = ["Coupe le micro.", "Ana, coupe ton micro.", "Tu peux éteindre le micro s'il te plaît ?", "Désactive le micro.",
           "Non mais éteins ton micro.", "Tu coupes le micro ?", "Arrête de m'écouter."]
RIEN = ["Le micro du Mac marche bien ?", "Tu as coupé le micro ?", "Le micro est allumé ?", "Mon micro grésille un peu.",
        "Tu as entendu ce que j'ai dit dans le micro ?", "Le micro doit être...",
        "Coupable à la voix, si je le dis, coupe le micro, elle doit être capable de le couper."]


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


class Boite:
    def __init__(self, avec_geste=True):
        self.recus, self.appels = [], []
        self.gestes = {"micro": self.recus.append} if avec_geste else {}

    def executer(self, nom, args, tour=None, annoncer=None):
        self.appels.append(nom)


def main():
    import carnet

    def apprenti(boite):
        journal = Journal()
        return carnet.Apprentissage(carnet.Carnet(journal, commun.TRAVAIL / "carnet-micro-essai.json"), boite, journal, None, None)

    c, rates = [], []
    for phrase in COUPENT:
        boite = Boite()
        r = apprenti(boite).traiter(phrase, None)
        if boite.recus != [False] or not r or "Je coupe mon micro" not in r[0] or "menu de la silhouette" not in r[0]:
            rates.append(phrase)
    c.append((f"1. {len(COUPENT)} façons de le demander coupent le micro, et Ana dit comment le rallumer"
              + (f" — ratées : {rates}" if rates else ""), not rates))
    faux = []
    for phrase in RIEN:
        boite = Boite()
        apprenti(boite).traiter(phrase, None)
        if boite.recus:
            faux.append(phrase)
    c.append((f"2. {len(RIEN)} phrases qui parlent du micro sans le demander ne le coupent pas"
              + (f" — coupé à tort : {faux}" if faux else ""), not faux))
    boite = Boite(avec_geste=False)
    r = apprenti(boite).traiter("Coupe le micro.", None)
    c.append(("3. sans geste posé (pas de mot de réveil) : « Je ne peux pas couper mon micro ici. »",
              r == ["Je ne peux pas couper mon micro ici."] and not boite.recus))
    return commun.ecrire_resultat("essai_micro_voix", c, f"Dernière réponse : {r}")


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Essai : plusieurs questions dans une seule phrase, comme Alex l'a fait en direct le 2026-11-27.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_plusieurs_questions.py

En direct, pour « Salut ça va ? Combien de jours avant Noël ? Il est quelle heure ? Combien font… »,
le cerveau n'avait appelé aucun outil et avait tout inventé (« vingt-cinq jours », « dix heures seize
du matin »). Ici, cinq phrases à plusieurs questions, dans une même conversation qui démarre à froid
comme en direct. Pour chacune : chaque fait doit venir d'un outil du programme, et la réponse doit
donner la bonne valeur. Les valeurs attendues viennent du calendrier et de l'horloge du Mac.
"""
import datetime
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
from essai_voix_a_voix import heures_possibles  # noqa: E402


def formes_nombre(n, mot=""):
    try:
        from nombres import en_lettres
    except ImportError:
        return [f"{n}{mot}"]
    return [commun.simplifier(en_lettres(n) + mot), f"{n}{mot}"]


def jours_avant(jour, mois):
    formes = []
    for decalage in (0, 1):  # l'essai peut chevaucher minuit
        aujourdhui = datetime.date.today() + datetime.timedelta(days=decalage)
        cible = datetime.date(aujourdhui.year, mois, jour)
        if cible < aujourdhui:
            cible = cible.replace(year=aujourdhui.year + 1)
        formes += formes_nombre((cible - aujourdhui).days, " jour")
        # « il y en a encore vingt-six avant Noël » est juste aussi (raté à tort les 2026-11-28 et 29)
        formes += formes_nombre((cible - aujourdhui).days, " avant")
    return formes


JOURS = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"]

# (phrase dite, outils qui doivent être lancés, liste de faits : chaque fait = formes acceptées)
CAS = [
    ("Salut ça va ? Combien de jours avant Noël ? Il est quelle heure ? Combien font quinze pour cent "
     "de deux mille quatre cents ?", ["jours_avant", "date_et_heure", "calculer"],
     lambda: [jours_avant(25, 12), heures_possibles(), formes_nombre(360)]),
    ("On est quel jour aujourd'hui, et il reste combien de jours avant le premier janvier ?",
     ["date_et_heure", "jours_avant"],
     lambda: [[JOURS[datetime.date.today().weekday()], JOURS[(datetime.date.today().weekday() + 1) % 7]],
              jours_avant(1, 1)]),
    ("Il est quelle heure, et combien font trois cent douze divisé par quatre ?", ["date_et_heure", "calculer"],
     lambda: [heures_possibles(), formes_nombre(78)]),
    ("Bonsoir Ana ! Combien de jours avant le quatorze février, et quel jour on est ?",
     ["jours_avant", "date_et_heure"],
     lambda: [jours_avant(14, 2),
              [JOURS[datetime.date.today().weekday()], JOURS[(datetime.date.today().weekday() + 1) % 7]]]),
    ("Dis-moi l'heure et lance un minuteur de cinq secondes.", ["date_et_heure", "creer_minuteur"],
     lambda: [heures_possibles()]),
]


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    entrees = []
    for i, (phrase, _, _) in enumerate(CAS, 1):
        f = commun.TRAVAIL / f"plusieurs-questions-{i}.wav"
        commun.fabriquer_phrase(phrase, f)
        entrees.append(f)
    sortie = commun.TRAVAIL / "reponse-plusieurs-questions.wav"
    resultat = commun.TRAVAIL / "resultat-plusieurs-questions.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)

    debut = time.time()
    r, erreur = commun.lancer_lia(entrees, sortie, resultat)
    if r is None:
        return commun.ecrire_resultat("essai_plusieurs_questions", [("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    controles = [("les cinq phrases ont été comprises", len(r["tours"]) == len(CAS))]
    details = [f"Durée de l'essai : {time.time() - debut:.0f} s"]
    for (phrase, outils_attendus, faits), tour in zip(CAS, r["tours"]):
        lances = [o["nom"] for o in tour["outils_executes"]]
        dit = commun.simplifier(" ".join(tour.get("dit_a_voix_haute") or [tour["reponse"]]))
        manquants = [o for o in outils_attendus if o not in lances]
        faux = [formes for formes in faits() if not any(f in dit for f in formes)]
        controles.append((f"« {phrase[:45]}… » : faits pris aux outils et justes", not manquants and not faux))
        details.append(f"\n{tour['entendu']}\n  outils : {lances}" + (f" (manquent : {manquants})" if manquants else "")
                       + f"\n  dit : {dit}" + (f"\n  faits absents ou faux, attendus : {faux}" if faux else "")
                       + f"\n  délais : {tour['delais']}")
    return commun.ecrire_resultat("essai_plusieurs_questions", controles, "\n".join(details))


if __name__ == "__main__":
    sys.exit(main())

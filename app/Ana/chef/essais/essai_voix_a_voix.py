#!/usr/bin/env python3
"""Essai de la voix à la voix : une demande ordinaire menée jusqu'à son effet réel.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_voix_a_voix.py

Deux phrases dites, dans la même conversation :
1. « Lia, il est quelle heure ? » : la réponse entendue doit donner la vraie heure du Mac,
   donnée par le programme (pas inventée par le cerveau).
2. « Lance un minuteur de trois secondes. » : le minuteur doit être réellement lancé, sonner
   au bout de trois secondes, et la fin du minuteur doit être dite.
Le résultat attendu vient de la demande et de l'horloge du Mac, pas de ce que le programme affiche.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


def heures_possibles():
    """Les façons d'entendre l'heure actuelle, à une heure près, avant ou après : la vérification se fait après les
    réponses, et l'essai peut chevaucher l'heure pile (22 h 59 dit, vérifié à 23 h 00 : raté à tort le 2026-11-28)."""
    try:
        from nombres import en_lettres
    except ImportError:  # le programme n'existe pas encore : l'essai doit rater
        return []
    maintenant = time.localtime()
    formes = []
    for h in ((maintenant.tm_hour - 1) % 24, maintenant.tm_hour, (maintenant.tm_hour + 1) % 24):
        mot = "minuit" if h == 0 else "midi" if h == 12 else en_lettres(h, feminin=True) + " heure"
        formes += [commun.simplifier(mot), f"{h} h", f"{h}h", f"{h}:"]
    return formes


def minutes_possibles():
    """Les minutes de l'heure actuelle, à deux minutes près, en lettres ou en chiffres."""
    try:
        from nombres import en_lettres
    except ImportError:
        return []
    m = time.localtime().tm_min
    formes = []
    for x in {(m + d) % 60 for d in (-2, -1, 0, 1, 2)} - {0}:
        formes += [commun.simplifier(en_lettres(x, feminin=True)), f"{x:02d}", f" {x}"]
    return formes


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    heure = commun.TRAVAIL / "heure.wav"
    minuteur = commun.TRAVAIL / "minuteur.wav"
    commun.fabriquer_phrase("Ana, il est quelle heure ?", heure)
    commun.fabriquer_phrase("Lance un minuteur de trois secondes.", minuteur)
    sortie = commun.TRAVAIL / "reponse-voix-a-voix.wav"
    resultat = commun.TRAVAIL / "resultat-voix-a-voix.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)

    debut = time.time()
    r, erreur = commun.lancer_lia([heure, minuteur], sortie, resultat)
    if r is None:
        return commun.ecrire_resultat("essai_voix_a_voix", [("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    entendu = commun.simplifier(commun.reecouter(sortie)) if sortie.exists() else ""
    executes = [o["nom"] for t in r["tours"] for o in t["outils_executes"]]
    minuteurs = [o for t in r["tours"] for o in t["outils_executes"] if o["nom"] == "creer_minuteur"]
    fin = [e for e in r["evenements"] if e["type"] == "minuteur_fini"]
    formes = heures_possibles()
    dit = commun.simplifier(" ".join(r.get("dit") or []))
    controles = [
        ("les deux phrases ont été comprises", len(r["tours"]) == 2),
        ("l'heure vient de l'outil du programme (date_et_heure)", "date_et_heure" in executes),
        # Ce que la voix a dit (texte envoyé à la voix) doit donner la vraie heure ; à la réécoute, Whisper
        # confond « minuit » et « minute » : on vérifie alors que les minutes se réentendent.
        ("la réponse dite donne la vraie heure du Mac", any(f in dit for f in formes)),
        ("la réponse se réentend : les minutes y sont", any(f in entendu for f in minutes_possibles())),
        ("un minuteur de trois secondes a été lancé", any(o["arguments"].get("secondes") == 3 for o in minuteurs)),
        ("le minuteur a sonné entre trois et dix secondes après son lancement",
         bool(fin) and all(3 <= e["apres_secondes"] <= 10 for e in fin)),
        # Whisper réentend parfois « moniteur » pour « minuteur » : on vérifie l'annonce de fin elle-même.
        ("la fin du minuteur a été dite", "terminé" in entendu),
        ("le délai avant le premier son est mesuré", all(t["delais"].get("premier_son") for t in r["tours"])),
    ]
    details = (f"Durée de l'essai : {time.time() - debut:.0f} s\n"
               f"Phrases comprises : {[t['entendu'] for t in r['tours']]}\n"
               f"Outils lancés : {executes}\n"
               f"Réponse entendue (réécoutée par Whisper) : {entendu}\n"
               f"Formes de l'heure acceptées : {formes}\n"
               f"Délais : {[t['delais'] for t in r['tours']]}")
    return commun.ecrire_resultat("essai_voix_a_voix", controles, details)


if __name__ == "__main__":
    sys.exit(main())

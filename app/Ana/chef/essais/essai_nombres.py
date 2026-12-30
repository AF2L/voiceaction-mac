#!/usr/bin/env python3
"""Essai du contrôle des nombres (chef/nombres.py, nombres_dits), sans la voix.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_nombres.py

Le cerveau ne peut dire un nombre que s'il vient d'un outil, de la question d'Alex, ou d'un fait donné par le
programme : c'est nombres_dits qui repère les nombres d'une phrase. Le 2026-11-29, « il reste un jour avant Noël »,
inventé par le cerveau, était passé sans contrôle, car « un » était toujours pris pour un article.
Ce qui doit être vu comme un nombre : « un jour », « un an », « une heure dix », « vingt et un jours ».
Ce qui doit rester une tournure : « une minute », « une fois », « un devis », « un minuteur ».
Chemin de l'Echo (porte_cerveau) : une phrase refusée, citée dans notre correction, ne doit pas rendre ses
nombres permis (« 10 jours avant Noël » est passé au second essai, le 2026-11-29 à 18:14).
Calculs : un calcul fait avec des nombres que personne n'a dits est refusé (« 31 - 25 » pour les jours avant
Noël, puis « six jours » dit avec assurance, le 2026-12-01).
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))

CAS = {
    "Il reste un jour avant Noël.": {1},
    "Il y a un an.": {1},
    "Il est une heure dix.": {1, 10},
    "Il reste vingt et un jours.": {21},
    "Il reste 26 jours avant Noël.": {26},
    "Je lance un minuteur de cinq secondes.": {5},
    "Attends une minute, je regarde.": set(),
    "Il était une fois.": set(),
    "Tu as un devis en attente.": set(),
}


def main():
    try:
        from nombres import nombres_dits
    except ImportError as e:
        return commun.ecrire_resultat("essai_nombres", [("le contrôle des nombres existe", False)], str(e))
    controles = [(f"« {phrase} » → {sorted(attendu) or 'aucun nombre'}", nombres_dits(phrase) == attendu)
                 for phrase, attendu in CAS.items()]
    import outils
    calculs = [("31 - 25", "Combien de jours avant Noël ?", True), ("0.15 * 2400", "Combien font 15% de 2400 ?", False),
               ("312 / 4", "Combien font 312 divisé par 4 ?", False), ("2400 / 2", "La moitié de 2400 ?", False),
               ("3 * 12.5", "Combien font 3 fois 12,5 ?", False)]
    controles += [(f"calcul « {e} » pour « {q} » : {'refusé (nombres inventés)' if refus else 'accepté'}",
                   bool(outils.nombres_inventes(e, q, set())) == refus) for e, q, refus in calculs]
    controles.append(("calcul avec un nombre donné par un outil de la même demande : accepté",
                      not outils.nombres_inventes("26 * 24", "Ça fait combien d'heures ?", {26, 24})))
    import porte_cerveau
    question = {"role": "user", "content": "Combien de jours avant Noël ?"}
    correction = {"role": "user", "content": "[Message du programme, pas d'Alex] Ta phrase « Il reste encore 10 "
                  "jours avant Noël ! » n'a pas été dite : un de ses nombres ne vient d'aucun outil."}
    outil = {"role": "tool", "content": '{"jours": 26}'}
    permis = porte_cerveau._nombres_permis([question, correction, outil], [])
    controles += [("Echo : le 10 de la phrase refusée reste interdit", 10 not in permis),
                  ("Echo : le 26 donné par l'outil reste permis (le contrôle ne refuse pas tout)", 26 in permis)]
    details = "\n".join(f"{p} → {sorted(nombres_dits(p))}" for p in CAS)
    return commun.ecrire_resultat("essai_nombres", controles, details)


if __name__ == "__main__":
    sys.exit(main())

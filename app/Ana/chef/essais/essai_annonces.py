#!/usr/bin/env python3
"""Essai du contrôle des actions annoncées (chef/cerveau.py, ANNONCE_ACTION et Parleur), sans la voix.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_annonces.py

Le 2026-11-29, le cerveau avait dit « Je lance la musique pour toi ! » et « Je lance la recherche de… sur Spotify »
sans rien lancer. Une phrase qui annonce une action n'est maintenant dite que si un outil a agi dans la demande.
Ce qui doit être retenu sans outil : « je lance… », « c'est noté », « le minuteur a été lancé », « la musique est
lancée ». Ce qui doit passer : « il est deux heures sept », « je ne peux pas lancer la musique ». Et une annonce
passe quand un outil a vraiment agi.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))

ANNONCES = ["Je lance la musique pour toi !", "Je lance la recherche de Jum & Neskin sur Spotify.",
            "C’est noté, je te le rappelle demain.", "Le minuteur de cinq secondes a été lancé.",
            "La musique est lancée.", "Je m’en occupe."]
NORMALES = ["Il est deux heures sept.", "Je ne peux pas lancer la musique.", "Il reste vingt-six jours avant Noël.",
            "La météo n'est pas encore branchée : je ne peux pas encore le faire."]


def dite(phrase, outil_a_agi):
    from cerveau import ANNONCE_ACTION, Parleur, Retenue, _simple
    dit = []
    p = Parleur(dit.append, lambda _: True, lambda x: outil_a_agi or not ANNONCE_ACTION.search(_simple(x)))
    try:
        p.ajouter(phrase + " ")
        p.finir()
    except Retenue as e:
        return f"retenue ({e.raison})"
    return "dite" if dit else "rien"


def main():
    try:
        import cerveau  # noqa: F401
    except ImportError as e:
        return commun.ecrire_resultat("essai_annonces", [("le contrôle existe", False)], str(e))
    controles = [(f"sans outil, « {a} » est retenue", dite(a, False) == "retenue (action)") for a in ANNONCES]
    controles += [(f"sans outil, « {n} » est dite", dite(n, False) == "dite") for n in NORMALES]
    controles += [(f"après un outil qui a agi, « {a} » est dite", dite(a, True) == "dite") for a in ANNONCES[:2]]
    return commun.ecrire_resultat("essai_annonces", controles, "Contrôle de la voix seule, sans le cerveau.")


if __name__ == "__main__":
    sys.exit(main())

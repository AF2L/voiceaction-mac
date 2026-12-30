#!/usr/bin/env python3
"""Essai : un site web n'est pas pris pour une app du Mac (chef/apps.py).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_sites.py

Le 2026-12-01 à 20 h 21, « Tu m'ouvres le mail de Google Agenda ? » a fait ouvrir l'app Mail d'Apple : le cerveau
avait demandé d'ouvrir « Gmail », et ce nom ressemble à « Mail ». Sans rien ouvrir (la recherche seule) :
1. « Gmail » n'est aucune app ; Ana dit que c'est un site et comment le demander ;
2. témoin : « Mail », « Firefox » et « la calculette » sont toujours trouvées.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


class Journal:
    def ecrire(self, *_, **__):
        pass


def main():
    import apps
    a = apps.Apps(Journal())
    r = a.ouvrir({"nom": "Gmail"})  # ne peut rien ouvrir : aucune app trouvée
    trouvees = {nom: (a.trouver(nom) or [None])[0] for nom in ("Mail", "Firefox", "la calculette")}
    controles = [
        ("1. « Gmail » n'est pris pour aucune app (surtout pas Mail)", a.trouver("Gmail") is None and a.trouver("YouTube") is None),
        ("1. Ana dit que Gmail est un site, et comment le demander", "site" in r.get("a_dire", "") and "Firefox" in r.get("a_dire", "")),
        ("2. témoin : Mail, Firefox et la calculette sont toujours trouvées",
         trouvees == {"Mail": "Mail", "Firefox": "Firefox", "la calculette": "Calculatrice"}),
    ]
    return commun.ecrire_resultat("essai_sites", controles, f"Réponse pour Gmail : {r.get('a_dire')}\nTrouvées : {trouvees}")


if __name__ == "__main__":
    sys.exit(main())

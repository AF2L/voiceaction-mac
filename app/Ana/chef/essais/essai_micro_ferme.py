#!/usr/bin/env python3
"""Essai : quand Ana est arrêtée pendant qu'elle écoute, l'enregistrement du micro s'arrête aussi (services.py).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_micro_ferme.py

Le 2026-12-01, après un arrêt d'Ana par l'icône, un programme d'enregistrement (ffmpeg) est resté 19 minutes à
enregistrer la pièce dans un fichier temporaire. Sans micro ni vraie Ana : l'enregistreur est une doublure.
1. Ana arrêtée pendant l'écoute : l'enregistreur est coupé, et l'arrêt continue normalement ;
2. témoin : une phrase finie par Entrée ferme l'enregistreur proprement, sans le couper de force.
"""
import builtins
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


class FauxEnregistreur:
    def __init__(self, *_, **__):
        self.coupe, self.ferme = False, False

    def kill(self):
        self.coupe = True

    def communicate(self, entree=None, timeout=None):
        self.ferme = entree == b"q"
        return b"", b""


def main():
    import services
    vrais = services.subprocess.Popen, builtins.input
    crees = []
    services.subprocess.Popen = lambda *a, **k: crees.append(FauxEnregistreur()) or crees[-1]
    try:
        def arret():
            raise KeyboardInterrupt
        builtins.input = arret
        try:
            services.enregistrer(Path("/dev/null"), "0")
            remonte = False
        except KeyboardInterrupt:
            remonte = True
        builtins.input = lambda: ""
        services.enregistrer(Path("/dev/null"), "0")
    finally:
        services.subprocess.Popen, builtins.input = vrais
    controles = [
        ("1. Ana arrêtée pendant l'écoute : l'enregistreur du micro est coupé", crees[0].coupe),
        ("1. et l'arrêt d'Ana continue normalement", remonte),
        ("2. témoin : une phrase finie par Entrée ferme l'enregistreur proprement", crees[1].ferme and not crees[1].coupe),
    ]
    return commun.ecrire_resultat("essai_micro_ferme", controles, "")


if __name__ == "__main__":
    sys.exit(main())

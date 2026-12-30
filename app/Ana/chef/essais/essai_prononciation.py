#!/usr/bin/env python3
"""Essai : la voix de Lia reçoit une écriture de « Alex » qu'elle dit bien (reglages.PRONONCIATIONS).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_prononciation.py

La voix disait « Alexa » (demande d'Alex, 2026-11-29). Cet essai vérifie le texte donné à la voix, pas le son :
le son se juge à l'oreille (outils/voix/prenom/ecoute-prenom.wav).
1. « Alex » est remplacé pour la voix, y compris après une apostrophe et avant une virgule ;
2. un autre mot qui commence pareil (« Alexa », « Alexandrie ») n'est pas touché ;
3. les trois endroits qui fabriquent la voix (Mac, téléphone, Echo) passent par ce remplacement ;
4. le texte gardé pour l'écran et le journal (pour_l_oreille) garde « Alex ».
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


def main():
    import nombres
    import reglages
    ecrit = reglages.PRONONCIATIONS.get("Alex", "")
    sources = {f: (commun.CHEF / f).read_text(encoding="utf-8") for f in ("voix.py", "parole.py", "wyoming.py")}
    controles = [
        ("1. « Bonsoir Alex. » est donné à la voix avec l'autre écriture",
         bool(ecrit) and ecrit != "Alex" and nombres.prononcer("Bonsoir Alex.") == f"Bonsoir {ecrit}."),
        ("1. aussi dans « l'ami d'Alex, c'est noté »",
         nombres.prononcer("L'ami d'Alex, c'est noté.") == f"L'ami d'{ecrit}, c'est noté."),
        ("2. « Alexa » et « Alexandrie » ne sont pas touchés",
         nombres.prononcer("Alexa part en Alexandrie.") == "Alexa part en Alexandrie."),
        *[(f"3. {f} passe par ce remplacement", "nombres.prononcer(" in s) for f, s in sources.items()],
        ("4. le texte pour l'écran et le journal garde « Alex »", nombres.pour_l_oreille("Bonsoir Alex.") == "Bonsoir Alex."),
    ]
    return commun.ecrire_resultat("essai_prononciation", controles, f"Écriture donnée à la voix : {ecrit}")


if __name__ == "__main__":
    sys.exit(main())

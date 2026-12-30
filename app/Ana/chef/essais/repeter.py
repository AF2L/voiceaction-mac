#!/usr/bin/env python3
"""Fait passer un essai plusieurs fois et note son vrai taux de réussite, sans choisir le bon passage.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/repeter.py essai_plusieurs_questions 5

Le cerveau ne répond pas deux fois pareil : un essai qui dépend de lui se juge sur plusieurs passages.
Écrit resultats/<essai>-repete.txt : la première ligne dit combien de passages ont réussi, puis le détail
de chaque passage raté (ses contrôles « NON »).
"""
import subprocess
import sys
import time
from pathlib import Path

ICI = Path(__file__).resolve().parent
PYTHON = Path.home() / ".local" / "share" / "echo-vocal" / "voix-pocket" / "bin" / "python"


def main():
    essai, n = sys.argv[1], int(sys.argv[2])
    reussis, details = 0, []
    for i in range(1, n + 1):
        subprocess.run([str(PYTHON), "-I", str(ICI / f"{essai}.py")], capture_output=True, timeout=900)
        texte = (ICI / "resultats" / f"{essai}.txt").read_text(encoding="utf-8")
        ok = texte.startswith("RÉUSSI")
        reussis += ok
        rates = [ligne for ligne in texte.splitlines() if ligne.startswith("- NON")]
        details.append(f"Passage {i} : {'réussi' if ok else 'raté'}" + "".join(f"\n  {r}" for r in rates))
        print(details[-1], flush=True)
    lignes = [f"{reussis} RÉUSSIS SUR {n} — {time.strftime('%Y-%m-%d %H:%M:%S')}", "", *details, ""]
    (ICI / "resultats" / f"{essai}-repete.txt").write_text("\n".join(lignes), encoding="utf-8")
    print(lignes[0])


if __name__ == "__main__":
    main()

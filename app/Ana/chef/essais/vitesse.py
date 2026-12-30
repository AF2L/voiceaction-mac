#!/usr/bin/env python3
"""Vitesse du programme complet sur les dix phrases dictées par Alex, passées deux fois.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/vitesse.py
Écrit chef/essais/resultats/vitesse.md. Les délais partent de la fin de la phrase enregistrée ;
en vrai, il faut y ajouter le temps de détecter qu'Alex a fini de parler (ici, il appuie sur Entrée).
"""
import re
import statistics
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

PHRASES = sorted((commun.CHEF.parent / "essais-transcription" / "enregistrements-alex").glob("phrase-*.wav"))
PASSAGES = 2


def memoire_libre():
    m = re.search(r"free percentage:\s*(\d+)%", subprocess.run(["memory_pressure"], capture_output=True,
                                                                text=True).stdout)
    return int(m.group(1)) if m else None


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    resultat = commun.TRAVAIL / "resultat-vitesse.json"
    resultat.unlink(missing_ok=True)
    libre_avant = memoire_libre()
    debut = time.time()
    r, erreur = commun.lancer_lia(PHRASES * PASSAGES, commun.TRAVAIL / "reponse-vitesse.wav", resultat)
    if r is None:
        sys.exit(f"Le programme n'a pas tourné :\n{erreur}")
    tours = r["tours"]

    def med(cle):
        valeurs = [t["delais"][cle] for t in tours if t["delais"].get(cle) is not None]
        return statistics.median(valeurs), max(valeurs)

    lignes = [
        "# Vitesse du chef d'orchestre minimal",
        "",
        f"Mesuré le {time.strftime('%Y-%m-%d à %H:%M')} sur le MacBook Air M5 de 16 Go, avec tes apps ouvertes "
        f"(mémoire libre avant : {libre_avant} %). Tes dix phrases dictées, passées {PASSAGES} fois dans la même "
        f"conversation : {len(tours)} demandes en {time.time() - debut:.0f} secondes, démarrage compris.",
        "Délais comptés depuis la fin de ta phrase. En vrai, il faudra ajouter le temps de détecter que tu as "
        "fini de parler (ici, tu appuies sur Entrée, donc rien à ajouter).",
        "",
        "| | Écoute (Whisper) | Cerveau, jusqu'à la première phrase | Premier son |",
        "|---|---|---|---|",
    ]
    for nom, i in (("Médiane", 0), ("Pire", 1)):
        lignes.append(f"| {nom} | " + " | ".join(f"{med(c)[i]:.2f} s" for c in
                                                 ("ecoute", "cerveau_premiere_phrase", "premier_son")) + " |")
    premiere = tours[0]["delais"]  # la première demande après le démarrage : celle qui était lente en direct
    lignes.append("| Première demande | " + " | ".join(f"{premiere[c]:.2f} s" for c in
                                                     ("ecoute", "cerveau_premiere_phrase", "premier_son")) + " |")
    lignes += ["", "| Tu as dit | Outils | Réponse | Premier son |", "|---|---|---|---|"]
    for t in tours:
        outils = [o["nom"] for o in t["outils_executes"]] + [f"{o['nom']} (pas branché)" for o in t["pannes"]] \
            + [f"{o['nom']} (bloqué)" for o in t["outils_refuses"]] \
            + [f"phrase retenue : « {p} »" for p in t.get("retenues", [])]
        lignes.append(f"| {t['entendu']} | {', '.join(outils) or 'aucun'} | {t['reponse']} | "
                      f"{t['delais']['premier_son']} s |")
    sortie = commun.RESULTATS / "vitesse.md"
    commun.RESULTATS.mkdir(exist_ok=True)
    sortie.write_text("\n".join(lignes) + "\n", encoding="utf-8")
    print("\n".join(lignes[:11]))


if __name__ == "__main__":
    main()

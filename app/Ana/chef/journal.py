"""Journal de chaque demande, aiguillage, action et refus, avec l'heure (garde-fou, partie 8).

Une ligne par événement, dans ~/.local/share/echo-vocal/journal/AAAA-MM-JJ.jsonl, lisible par Alex seul.
Aucune clé, aucun mot de passe n'y est jamais écrit.
"""
import json
import os
import threading
import time

import reglages


class Journal:
    def __init__(self):
        reglages.JOURNAL.mkdir(parents=True, exist_ok=True)
        os.chmod(reglages.JOURNAL, 0o700)
        self.evenements = []
        self._verrou = threading.Lock()
        self.ecouteurs = []  # appelés à chaque événement (l'écran de Lia, ecran.py) ; une panne n'arrête rien

    def ecrire(self, type_, **details):
        evenement = {"heure": time.strftime("%Y-%m-%dT%H:%M:%S"), "type": type_, **details}
        with self._verrou:
            self.evenements.append(evenement)
            fichier = reglages.JOURNAL / f"{time.strftime('%Y-%m-%d')}.jsonl"
            neuf = not fichier.exists()
            with open(fichier, "a", encoding="utf-8") as f:
                f.write(json.dumps(evenement, ensure_ascii=False) + "\n")
            if neuf:
                os.chmod(fichier, 0o600)
        for ecouteur in self.ecouteurs:
            try:
                ecouteur(evenement)
            except Exception:  # noqa: BLE001 - l'écran ne doit jamais gêner Lia
                pass
        return evenement

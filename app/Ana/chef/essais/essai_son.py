#!/usr/bin/env python3
"""Essai du son réel : la voix sort-elle vraiment du Mac, même après un silence ?

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_son.py

Les autres essais écrivent la réponse dans un fichier : ils n'avaient pas vu que, en direct, plus
aucun son ne sortait (2026-11-27). Ici, la voix joue pour de vrai vers la sortie virtuelle
« Microsoft Teams Audio », qui renvoie le son vers une entrée : on l'enregistre, puis Whisper
réécoute. Deux phrases, séparées de trois secondes de silence, comme entre deux échanges.
Ce que l'essai ne couvre pas : le haut-parleur physique lui-même (seule ton oreille le vérifie).
"""
import re
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
import reglages  # noqa: E402
from voix import Voix  # noqa: E402

BOUCLE = "Microsoft Teams Audio"


def index_sortie():
    texte = subprocess.run(["ffmpeg", "-hide_banner", "-f", "lavfi", "-i", "anullsrc", "-t", "0.05", "-f", "audiotoolbox",
                            "-list_devices", "true", "-"], capture_output=True, text=True).stderr
    m = re.search(r"\[(\d+)\]\s+" + re.escape(BOUCLE), texte)
    return int(m.group(1)) if m else None


def index_entree():
    texte = subprocess.run(["ffmpeg", "-hide_banner", "-f", "avfoundation", "-list_devices", "true", "-i", ""],
                           capture_output=True, text=True).stderr
    audio = texte[texte.find("audio devices"):]
    m = re.search(r"\[(\d+)\]\s+" + re.escape(BOUCLE), audio)
    return m.group(1) if m else None


def main():
    sortie, entree = index_sortie(), index_entree()
    if sortie is None or entree is None:
        return commun.ecrire_resultat("essai_son", [("la sortie de réécoute existe", False)],
                                      f"Sortie virtuelle « {BOUCLE} » introuvable : l'essai ne peut pas réécouter.")
    reglages.SORTIE_SON = sortie
    voix = Voix(vers_fichier=False)
    commun.TRAVAIL.mkdir(exist_ok=True)
    enregistrement = commun.TRAVAIL / "son-reel.wav"
    enregistreur = subprocess.Popen(["ffmpeg", "-loglevel", "error", "-y", "-f", "avfoundation", "-i", f":{entree}",
                                     "-ac", "1", "-ar", "16000", str(enregistrement)], stdin=subprocess.PIPE)
    time.sleep(2.5)  # l'enregistreur met un moment à démarrer
    voix.dire("Première phrase de l'essai du son.")
    voix.attendre()
    time.sleep(3.0)  # le silence qui coupait l'ancien lecteur
    voix.dire("Deuxième phrase, après un silence.")
    voix.attendre()
    time.sleep(1.5)
    voix.fermer()
    enregistreur.communicate(b"q", timeout=10)
    entendu = commun.simplifier(commun.reecouter(enregistrement))
    controles = [
        ("la première phrase est sortie du Mac", "première" in entendu),
        ("la deuxième phrase, après trois secondes de silence, est sortie aussi", "deuxième" in entendu),
    ]
    return commun.ecrire_resultat("essai_son", controles, f"Réécouté par Whisper : {entendu}")


if __name__ == "__main__":
    sys.exit(main())

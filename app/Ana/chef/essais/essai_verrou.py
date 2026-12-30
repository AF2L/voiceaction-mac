#!/usr/bin/env python3
"""Essai : Mac verrouillé, Lia le dit clairement pour Yukkai et VoiceAction (sans prendre l'écran).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_verrou.py

Le 2026-11-29 à 18:26, l'écran du Mac était verrouillé : macOS ne montrait plus aucune fenêtre, et Lia répondait
« Je n'ai pas réussi à ouvrir Yukkai », ce qui est faux et ne dit pas quoi faire. Ici, le verrouillage est simulé :
1. Yukkai : Lia dit que le Mac est verrouillé, sans rien essayer d'autre ;
2. VoiceAction : pareil ;
2 bis. Spotify (chercher un artiste) : pareil ;
3. témoin : Mac non verrouillé, une demande d'envoi est refusée par le garde-fou, et non par le verrouillage
   (le contrôle ne refuse pas tout) ;
4. la lecture réelle du verrouillage répond oui ou non.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


def main():
    import musique
    import services
    import voiceaction
    import yukkai
    vrai = services.ecran_verrouille
    reel = vrai()
    try:
        services.ecran_verrouille = lambda: True
        y = yukkai.Yukkai(Journal()).demander({"question": "Où en sont mes devis ?"})
        v = voiceaction.AgirDansApp(Journal()).faire({"app": "whatsapp", "phrase": "Dans WhatsApp, recherche Grégoire."})
        s = musique.Musique(Journal()).faire({"action": "jouer_artiste", "recherche": "Måneskin", "phrase": "Mets Måneskin."})
        services.ecran_verrouille = lambda: False
        t = voiceaction.AgirDansApp(Journal()).faire({"app": "whatsapp", "phrase": "Dans WhatsApp, envoie un message à Grégoire."})
    finally:
        services.ecran_verrouille = vrai
    controles = [
        ("1. Yukkai, Mac verrouillé : Lia dit de le déverrouiller", "verrouillé" in y.get("a_dire", "")),
        ("2. VoiceAction, Mac verrouillé : pareil", "verrouillé" in v.get("a_dire", "")),
        ("2 bis. Spotify, Mac verrouillé : pareil", "verrouillé" in s.get("a_dire", "")),
        ("3. témoin, Mac déverrouillé : l'envoi est refusé par le garde-fou, pas par le verrouillage",
         "verrouillé" not in t.get("a_dire", "") and "envoyer" in t.get("a_dire", "")),
        ("4. la lecture réelle du verrouillage répond oui ou non", isinstance(reel, bool)),
    ]
    details = (f"Yukkai : {y.get('a_dire')}\nVoiceAction : {v.get('a_dire')}\nSpotify : {s.get('a_dire')}\nTémoin : {t.get('a_dire')}\n"
               f"Mac verrouillé au moment de l'essai : {'oui' if reel else 'non'}")
    return commun.ecrire_resultat("essai_verrou", controles, details)


if __name__ == "__main__":
    sys.exit(main())

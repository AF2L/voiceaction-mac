#!/usr/bin/env python3
"""Essai : « un site nommé suffit », de la voix au geste réel (chef/sites.py, route directe de chef/carnet.py).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_site_voix.py
L'essai prend l'écran une minute. Il ouvre VoiceAction et Chrome s'ils sont fermés, et les referme à la fin dans ce
cas. Il ouvre YouTube dans Chrome (un onglet de plus) ; aucune vidéo n'est lancée, pour ne pas faire de bruit : la
vidéo est essayée sans la voix dans essai_site_nomme (doublures) et l'a été une fois pour de vrai le 2026-12-02.

Deux demandes, celles d'Alex dans le journal du 2026-12-02 à 0 h :
1. « Est-ce que tu peux ouvrir YouTube sur Chrome ? » → YouTube s'ouvre dans Chrome, prouvé par VoiceAction ; Ana
   l'annonce (« Je m'en occupe »), puis dit ce qu'elle a fait ; le cerveau n'a pas eu à choisir d'outil ;
2. « C'est quoi YouTube ? » → une question sans ordre : rien ne s'ouvre.
"""
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

PHRASES = ["Est-ce que tu peux ouvrir YouTube sur Chrome ?", "C'est quoi YouTube ?"]
VOICEACTION, CHROME = "io.github.af2l.voiceaction", "com.google.Chrome"


def ouverte(ident):
    r = subprocess.run(["osascript", "-e", f'application id "{ident}" is running'], capture_output=True, text=True)
    return r.stdout.strip() == "true"


def par_demande(evenements):
    demandes = []
    for e in evenements:
        if e["type"] == "demande":
            demandes.append([])
        elif demandes:
            demandes[-1].append(e)
    return demandes


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    avant = {VOICEACTION: ouverte(VOICEACTION), CHROME: ouverte(CHROME)}
    entrees = []
    for i, phrase in enumerate(PHRASES, 1):
        f = commun.TRAVAIL / f"site-voix-{i}.wav"
        commun.fabriquer_phrase(phrase, f, mots=tuple(m for m in ("YouTube", "Chrome") if m in phrase))
        entrees.append(f)
    sortie, resultat = commun.TRAVAIL / "reponse-site-voix.wav", commun.TRAVAIL / "resultat-site-voix.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)
    debut = time.time()
    try:
        r, erreur = commun.lancer_lia(entrees, sortie, resultat)
    finally:
        time.sleep(1)
        for ident, deja in avant.items():
            if not deja:
                subprocess.run(["osascript", "-e", f'tell application id "{ident}" to quit'], capture_output=True)
    if r is None:
        return commun.ecrire_resultat("essai_site_voix", [("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    demandes = par_demande(r["evenements"])
    if len(demandes) != 2:
        return commun.ecrire_resultat("essai_site_voix", [("les deux demandes ont été comprises", False)],
                                      f"Demandes comprises : {[t['entendu'] for t in r['tours']]}")
    d1, d2 = demandes
    t1 = r["tours"][0]
    c1 = [e for e in d1 if e["type"] == "voiceaction_consigne"]
    dit1 = commun.simplifier(" ".join(t1.get("dit_a_voix_haute", [])))
    controles = [
        ("1. YouTube est ouvert dans Chrome, prouvé par VoiceAction (façon « site »)",
         bool(c1) and c1[-1].get("facon") == "site" and c1[-1].get("etat") == "completed" and c1[-1].get("app") == "chrome"),
        ("1. le cerveau n'a pas eu à choisir d'outil", not any(e["type"] == "outil_propose" for e in d1)),
        ("1. Ana l'annonce (« Je m'en occupe »), puis dit ce qu'elle a fait",
         "occupe" in dit1 and "youtube" in commun.simplifier(str(t1.get("reponse", "")))),
        ("2. « C'est quoi YouTube ? » : rien ne s'ouvre",
         not any(e["type"] in ("voiceaction_consigne", "app_ouverte") for e in d2)),
    ]
    details = (f"Durée : {time.time() - debut:.0f} s\nDemandes comprises : {[t['entendu'] for t in r['tours']]}\n"
               f"Délais : {[e.get('secondes') for e in c1]} s\nCe qu'Ana a dit : {[t.get('reponse') for t in r['tours']]}\n"
               f"Ouvertes avant l'essai : {[i for i, d in avant.items() if d]}\n"
               "Pas essayé ici : lancer une vidéo à la voix (bruit), Firefox, un site sans recherche.")
    return commun.ecrire_resultat("essai_site_voix", controles, details)


if __name__ == "__main__":
    sys.exit(main())

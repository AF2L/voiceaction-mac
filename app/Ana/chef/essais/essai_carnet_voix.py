#!/usr/bin/env python3
"""Essai : le carnet de leçons de Lia, à la voix, de bout en bout (chef/carnet.py), avec le vrai Spotify.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_carnet_voix.py

Le carnet est celui des essais (jamais celui d'Alex), vide au départ. Le Mac doit être déverrouillé. Volume mis
à 10, puis pause et volume d'origine remis. Six phrases à la voix :
1. « Retiens que ma musique du matin, c'est Daft Punk. » → Lia dit ce qu'elle a compris et demande ; rien n'est retenu ;
2. « Oui. » → la leçon est retenue ;
3. « Mets ma musique du matin. » → Daft Punk joue, prouvé dans Spotify, grâce à la leçon ;
4. « Qu'est-ce que tu as retenu ? » → Lia dit la leçon ;
5. « Oublie ma musique du matin. » → la leçon est oubliée ;
6. « Mets ma musique du matin. » → la leçon ne sert plus (c'est ce qui prouve que le 3 venait bien d'elle).
"""
import json
import os
import subprocess
import sys
import time
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

NOM = "essai_carnet_voix"
SPOTIFY = "com.spotify.client"
PHRASES = ["Retiens que ma musique du matin, c'est Daft Punk.", "Oui.", "Mets ma musique du matin.",
           "Qu'est-ce que tu as retenu ?", "Oublie ma musique du matin.", "Mets ma musique du matin."]
MOTS = [("retiens", "matin", "Daft", "Punk"), ("oui",), ("mets", "matin"), ("retenu",), ("oublie", "matin"),
        ("mets", "matin")]


def osa(script):
    r = subprocess.run(["osascript", "-e", f'tell application id "{SPOTIFY}" to {script}'], capture_output=True,
                       text=True, timeout=15)
    return r.stdout.strip()


def simple(t):
    t = unicodedata.normalize("NFD", str(t).lower())
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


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
    carnet = Path(os.environ["LIA_CARNET"])
    carnet.unlink(missing_ok=True)
    entrees = []
    for i, phrase in enumerate(PHRASES, 1):
        f = commun.TRAVAIL / f"carnet-voix-{i}.wav"
        commun.fabriquer_phrase(phrase, f, prises=10, mots=MOTS[i - 1])
        entrees.append(f)
    sortie, resultat = commun.TRAVAIL / f"reponse-{NOM}.wav", commun.TRAVAIL / f"resultat-{NOM}.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)
    volume = osa("get sound volume") or "50"
    osa("pause")
    osa("set sound volume to 10")
    debut = time.time()
    try:
        r, erreur = commun.lancer_lia(entrees, sortie, resultat)
    finally:
        osa("pause")
        osa(f"set sound volume to {volume}")
        if int(osa("get sound volume") or 0) < int(volume):  # Spotify arrondit en dessous
            osa(f"set sound volume to {int(volume) + 1}")
    if r is None:
        return commun.ecrire_resultat(NOM, [("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    demandes = par_demande(r["evenements"])
    t = r["tours"]
    if len(demandes) != len(PHRASES):
        return commun.ecrire_resultat(NOM, [("les six demandes ont été comprises", False)],
                                      f"Demandes comprises : {[x['entendu'] for x in t]}")
    rep = [simple(x.get("reponse", "")) for x in t]

    def a(i, sorte, **champs):
        return any(e["type"] == sorte and all(e.get(k) == v for k, v in champs.items()) for e in demandes[i])

    joue = [e for e in demandes[2] if e["type"] == "musique" and e.get("prouve")]
    reste = json.loads(carnet.read_text(encoding="utf-8")).get("lecons", {}) if carnet.exists() else {}
    controles = [
        ("1. « Retiens que… » : Lia dit ce qu'elle a compris (Daft Punk) et demande",
         "daft punk" in rep[0] and "retiens" in rep[0] and a(0, "lecon_proposee")),
        ("1. rien n'est retenu avant le oui", not a(0, "lecon_retenue")),
        ("2. « Oui. » : la leçon est retenue", a(1, "lecon_retenue") and "retenu" in rep[1]),
        ("3. « Mets ma musique du matin » : Daft Punk joue, prouvé dans Spotify",
         bool(joue) and "daft punk" in simple(joue[-1].get("artiste", ""))),
        ("3. c'est la leçon qui a servi", a(2, "lecon_servie", reussi=True)),
        ("4. « Qu'est-ce que tu as retenu ? » : Lia dit la leçon", "matin" in rep[3] and "daft punk" in rep[3]),
        ("5. « Oublie ma musique du matin » : la leçon est oubliée", a(4, "lecon_oubliee") and "oubli" in rep[4]),
        ("6. la même phrase ne se sert plus de la leçon", not a(5, "lecon_servie")),
        ("le carnet d'essai est vide à la fin", not reste),
    ]
    details = (f"Durée : {time.time() - debut:.0f} s\nDemandes comprises : {[x['entendu'] for x in t]}\n"
               f"Ce que Lia a dit : {[x.get('reponse') for x in t]}\n"
               f"Musique au 3 : {[(e.get('lance'), e.get('morceau')) for e in joue]}")
    return commun.ecrire_resultat(NOM, controles, details)


if __name__ == "__main__":
    sys.exit(main())

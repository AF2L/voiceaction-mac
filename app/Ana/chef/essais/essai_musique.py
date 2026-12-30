#!/usr/bin/env python3
"""Essai : Lia commande Spotify à la voix (chef/musique.py), et Spotify confirme chaque geste.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_musique.py
Joue de la musique, volume bas (10), quelques secondes. Avant : une playlist publique de Spotify est chargée puis
mise en pause. Après : la musique est en pause et le volume d'origine est remis.

À la voix, sept demandes à la suite :
1. « Mets de la musique. » → Spotify joue ;
2. « Passe au morceau suivant. » → le morceau change ;
3. « Qu'est-ce qui joue ? » → Lia dit le titre ou l'artiste du morceau en cours ;
4. « Baisse le volume. » → le volume baisse ;
5. « Mets la musique en pause. » → Spotify est en pause ;
6. « Reprends la musique. » → Spotify rejoue ;
7. « Mets du Måneskin sur Spotify. » → Måneskin joue, prouvé dans Spotify (recherche dans l'app, sans clé).
"""
import subprocess
import sys
import time
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

SPOTIFY = "com.spotify.client"
PLAYLIST = "spotify:playlist:37i9dQZF1DXcBWIGoYBM5M"  # « Today's Top Hits », publique
PHRASES = ["Mets de la musique.", "Passe au morceau suivant.", "Qu'est-ce qui joue ?", "Baisse le volume.",
           "Mets la musique en pause.", "Reprends la musique.", "Mets du Måneskin sur Spotify."]
# « Mets de la musique » : Lia avait dit « Je lance la musique pour toi ! » sans rien lancer (2026-11-29).
# « Joue Måneskin. » seul a été entendu « Jum'Aneskin » : le cerveau a lancé un minuteur (essai du 2026-11-29).
# « Joue Måneskin sur Spotify. » aussi, à 19 h 33 : Spotify ne propose alors pas Måneskin (son premier résultat est
# « Jump »), et Deezer non plus. C'est l'écoute de la voix d'essai : la phrase 7 dit donc « Mets du Måneskin ».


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
    volume_origine = osa("get sound volume") or "50"
    osa("set sound volume to 10")
    osa(f'play track "{PLAYLIST}"')
    time.sleep(3)
    osa("pause")
    time.sleep(1.5)
    entrees = []
    for i, phrase in enumerate(PHRASES, 1):
        f = commun.TRAVAIL / f"musique-{i}.wav"
        # « Mainstein » ou « Jum'Aneskin » pour Måneskin : la voix d'essai doit faire entendre le nom (2026-11-29).
        commun.fabriquer_phrase(phrase, f, prises=10, mots=("Måneskin",) if "Måneskin" in phrase else ())
        entrees.append(f)
    sortie, resultat = commun.TRAVAIL / "reponse-musique.wav", commun.TRAVAIL / "resultat-musique.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)
    debut = time.time()
    try:
        r, erreur = commun.lancer_lia(entrees, sortie, resultat)
        etat_final = osa("get player state as string")
    finally:
        osa("pause")
        osa(f"set sound volume to {volume_origine}")
        if int(osa("get sound volume") or 0) < int(volume_origine):  # Spotify arrondit en dessous
            osa(f"set sound volume to {int(volume_origine) + 1}")
    if r is None:
        return commun.ecrire_resultat("essai_musique", [("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    demandes = par_demande(r["evenements"])
    if len(demandes) != len(PHRASES):
        return commun.ecrire_resultat("essai_musique", [("les sept demandes ont été comprises", False)],
                                      f"Demandes comprises : {[t['entendu'] for t in r['tours']]}")

    def musique(d):
        return [e for e in d if e["type"] == "musique"]

    m = [musique(d) for d in demandes]
    t = r["tours"]
    morceau_avant = next((e.get("morceau") for e in m[0]), None)
    morceau_apres = next((e.get("morceau") for e in m[1]), None)
    # Le morceau en cours au moment de la question : lu par l'outil dans cette demande, ou le dernier connu (Lia
    # peut répondre d'après le morceau qu'elle vient d'annoncer, vu le 2026-11-29).
    connus = [e for x in m[:3] for e in x if e.get("morceau")]
    morceau_quoi = connus[-1]["morceau"] if connus else ""
    rep_quoi = simple(t[2].get("reponse", ""))
    mots = [w for w in simple(morceau_quoi).replace("—", " ").split() if len(w) >= 4]
    volumes = [int(e["volume"]) for x in m[:3] for e in x if str(e.get("volume", "")).isdigit()]
    volume_avant = volumes[-1] if volumes else None  # le dernier volume connu avant « baisse le volume »
    volume_apres = next((int(e["volume"]) for e in m[3] if str(e.get("volume", "")).isdigit()), None)
    controles = [
        ("1. « Mets de la musique » : Spotify joue", any(e.get("etat") == "playing" for e in m[0])),
        ("2. « Passe au morceau suivant » : le morceau a changé",
         bool(morceau_avant) and bool(morceau_apres) and morceau_avant != morceau_apres),
        ("3. « Qu'est-ce qui joue ? » : Lia dit le titre ou l'artiste en cours", bool(mots) and any(w in rep_quoi for w in mots)),
        ("4. « Baisse le volume » : le volume a baissé",
         volume_avant is not None and volume_apres is not None and volume_apres < volume_avant),
        ("5. « Mets la musique en pause » : Spotify est en pause", any(e.get("etat") == "paused" for e in m[4])),
        ("6. « Reprends la musique » : Spotify rejoue", any(e.get("etat") == "playing" for e in m[5])),
        # Depuis le 2026-11-29 à 19 h, Lia cherche dans l'app Spotify elle-même (pas de clé : refusée par Alex).
        ("7. « Mets du Måneskin sur Spotify » : Måneskin joue, prouvé dans Spotify",
         any(e.get("prouve") and "maneskin" in simple(e.get("artiste", "")) for e in m[6])),
    ]
    details = (f"Durée : {time.time() - debut:.0f} s\nDemandes comprises : {[x['entendu'] for x in t]}\n"
               f"Ce que Lia a dit : {[x.get('reponse') for x in t]}\n"
               f"Morceaux : avant {morceau_avant!r}, après « suivant » {morceau_apres!r} ; volume {volume_avant} → {volume_apres}\n"
               f"État final de Spotify : {etat_final} ; volume remis à {volume_origine}\n"
               "Chanson précise et artiste ressemblant : essai_musique_recherche.py.")
    return commun.ecrire_resultat("essai_musique", controles, details)


if __name__ == "__main__":
    sys.exit(main())
